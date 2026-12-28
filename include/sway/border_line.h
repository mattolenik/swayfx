#ifndef _SWAY_BORDER_LINE_H
#define _SWAY_BORDER_LINE_H

#include <stdbool.h>
#include <wlr/types/wlr_buffer.h>

#define BORDER_LINE_MAX_POINTS 32

enum border_line_edge {
	BORDER_LINE_NONE, // the ring
	BORDER_LINE_TOP,
	BORDER_LINE_BOTTOM,
	BORDER_LINE_LEFT,
	BORDER_LINE_RIGHT,
};

enum border_line_curve {
	BORDER_LINE_LINEAR,
	BORDER_LINE_SMOOTH, // 3t² − 2t³
	BORDER_LINE_GAUSSIAN, // half a normal curve, its peak at the more opaque point
};

/**
 * border_line: the inset border as a line along one edge, as opaque along its
 * length as the control points say. Ints and floats only, so that it has no
 * padding: border_line_buffer() compares it bytewise.
 */
struct border_line {
	int edge; // enum border_line_edge
	int curve; // enum border_line_curve
	int count;
	float pos[BORDER_LINE_MAX_POINTS]; // 0 to 1 along the edge, not descending
	float alpha[BORDER_LINE_MAX_POINTS];
};

/**
 * The opacity at x, 0 to 1 along the edge.
 */
float border_line_alpha(const struct border_line *line, float x);

/**
 * The config's line, or its line for the window under the pointer, one pixel
 * high, in the focused window's border colour. Kept until either changes, so
 * every container shares it. NULL if out of memory.
 */
struct wlr_buffer *border_line_buffer(bool hover);

#endif
