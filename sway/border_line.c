#include <drm_fourcc.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>
#include <wlr/interfaces/wlr_buffer.h>
#include "sway/border_line.h"
#include "sway/config.h"

// Stretched along the edge with a linear filter: enough for any curve
#define TEXELS 256

// Half a normal curve from 0 at t = 0, which is 3σ from its peak, to 1 at t = 1
static float bell(float t) {
	const float k = 4.5f; // 3² / 2
	return (expf(-k * (1 - t) * (1 - t)) - expf(-k)) / (1 - expf(-k));
}

float border_line_alpha(const struct border_line *line, float x) {
	if (line->count == 0) {
		return 0;
	}
	for (int i = 0; i < line->count; i++) {
		if (x > line->pos[i]) {
			continue;
		}
		if (i == 0) {
			break;
		}
		// pos[i - 1] < x <= pos[i]
		float from = line->alpha[i - 1], to = line->alpha[i];
		float t = (x - line->pos[i - 1]) / (line->pos[i] - line->pos[i - 1]);
		switch (line->curve) {
		case BORDER_LINE_SMOOTH:
			t = t * t * (3 - 2 * t);
			break;
		case BORDER_LINE_GAUSSIAN:
			t = to >= from ? bell(t) : 1 - bell(1 - t);
			break;
		}
		return from + (to - from) * t;
	}
	return x > line->pos[0] ? line->alpha[line->count - 1] : line->alpha[0];
}

struct line_buffer {
	struct wlr_buffer base;
	uint32_t data[TEXELS];
};

static void line_buffer_destroy(struct wlr_buffer *wlr_buffer) {
	struct line_buffer *buffer = wl_container_of(wlr_buffer, buffer, base);
	wlr_buffer_finish(wlr_buffer);
	free(buffer);
}

static bool line_buffer_begin_data_ptr_access(struct wlr_buffer *wlr_buffer,
		uint32_t flags, void **data, uint32_t *format, size_t *stride) {
	struct line_buffer *buffer = wl_container_of(wlr_buffer, buffer, base);
	if (flags & WLR_BUFFER_DATA_PTR_ACCESS_WRITE) {
		return false;
	}
	*data = buffer->data;
	*stride = sizeof(buffer->data);
	*format = DRM_FORMAT_ARGB8888;
	return true;
}

static void line_buffer_end_data_ptr_access(struct wlr_buffer *wlr_buffer) {
	// Nothing to do
}

static const struct wlr_buffer_impl line_buffer_impl = {
	.destroy = line_buffer_destroy,
	.begin_data_ptr_access = line_buffer_begin_data_ptr_access,
	.end_data_ptr_access = line_buffer_end_data_ptr_access,
};

struct wlr_buffer *border_line_buffer(bool hover) {
	static struct line_cache {
		struct line_buffer *buffer;
		struct border_line line;
		float color[4];
	} caches[2];
	struct line_cache *cache = &caches[hover];

	const struct border_line *line = hover ?
		&config->border_line_hover : &config->border_line;
	const float *now = config->border_colors.focused.child_border;
	if (cache->buffer && memcmp(&cache->line, line, sizeof(*line)) == 0
			&& memcmp(cache->color, now, sizeof(cache->color)) == 0) {
		return &cache->buffer->base;
	}

	struct line_buffer *buffer = calloc(1, sizeof(*buffer));
	if (!buffer) {
		return NULL;
	}
	wlr_buffer_init(&buffer->base, &line_buffer_impl, TEXELS, 1);
	for (int i = 0; i < TEXELS; i++) {
		// Premultiplied
		float a = now[3] * border_line_alpha(line, (i + 0.5f) / TEXELS);
		buffer->data[i] = (uint32_t)lroundf(a * 255) << 24
			| (uint32_t)lroundf(now[0] * a * 255) << 16
			| (uint32_t)lroundf(now[1] * a * 255) << 8
			| (uint32_t)lroundf(now[2] * a * 255);
	}

	if (cache->buffer) {
		// The containers that still show it hold it until they are updated
		wlr_buffer_drop(&cache->buffer->base);
	}
	cache->buffer = buffer;
	cache->line = *line;
	memcpy(cache->color, now, sizeof(cache->color));
	return &buffer->base;
}
