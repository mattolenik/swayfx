#include <math.h>
#include <scenefx/types/wlr_scene.h>
#include <wlr/types/wlr_cursor.h>
#include <wlr/util/edges.h>
#include "sway/commands.h"
#include "sway/config.h"
#include "sway/desktop/transaction.h"
#include "sway/input/cursor.h"
#include "sway/input/seat.h"
#include "sway/output.h"
#include "sway/server.h"
#include "sway/tree/arrange.h"
#include "sway/tree/container.h"
#include "sway/tree/node.h"
#include "sway/tree/root.h"
#include "sway/tree/workspace.h"
#include "util.h"

// A divider is the gap between two neighbouring children of a split. It
// belongs to the split, not to a window: dragging it moves that boundary, so
// that one child grows and the other shrinks.
struct divider {
	struct sway_container *con; // the child before the gap
	struct sway_container *sib; // the child after it
	bool horiz;                 // the children are side by side
	bool exact;                 // the point is in the gap, not only near it
	double orig;                // con's width or height at the start of the op
};

// More dividers than this do not meet at one point
#define DIVIDERS_CAP 8

struct seatop_resize_divider_event {
	struct divider dividers[DIVIDERS_CAP];
	int count;
	double ref_lx, ref_ly; // cursor's x/y at start of op
};

// Add the dividers under parent whose gap, grown by reach on every side,
// contains the point. Pending boxes are used: the scene may be mid-animation.
static void collect_dividers(struct sway_seat *seat, struct sway_node *parent,
		double lx, double ly, struct inner_gaps reach, struct divider *out, int *count) {
	list_t *children = node_get_children(parent);
	enum sway_container_layout layout = node_get_layout(parent);
	if (layout == L_TABBED || layout == L_STACKED) {
		// There are no dividers between tabs, and only the shown one can
		// hold any
		struct sway_node *active = seat_get_active_tiling_child(seat, parent);
		if (active && active->type == N_CONTAINER &&
				!active->sway_container->view) {
			collect_dividers(seat, active, lx, ly, reach, out, count);
		}
		return;
	}
	if (layout != L_HORIZ && layout != L_VERT) {
		return;
	}

	struct wlr_box box;
	node_get_box(parent, &box);
	for (int i = 0; i < children->length; i++) {
		struct sway_container *child = children->items[i];
		if (!child->view) {
			collect_dividers(seat, &child->node, lx, ly, reach, out, count);
		}
		if (i + 1 == children->length || *count == DIVIDERS_CAP) {
			continue;
		}
		struct sway_container *next = children->items[i + 1];
		struct wlr_box gap = box;
		if (layout == L_HORIZ) {
			gap.x = child->pending.x + child->pending.width;
			gap.width = next->pending.x - gap.x;
		} else {
			gap.y = child->pending.y + child->pending.height;
			gap.height = next->pending.y - gap.y;
		}
		if (gap.width <= 0 || gap.height <= 0) {
			continue;
		}
		bool exact = wlr_box_contains_point(&gap, lx, ly);
		gap.x -= reach.horizontal;
		gap.y -= reach.vertical;
		gap.width += 2 * reach.horizontal;
		gap.height += 2 * reach.vertical;
		if (wlr_box_contains_point(&gap, lx, ly)) {
			out[(*count)++] = (struct divider){
				.con = child,
				.sib = next,
				.horiz = layout == L_HORIZ,
				.exact = exact,
			};
		}
	}
}

// The divider the cursor is on, and with it the dividers of the other
// direction that meet it within the width of a gap: where they do, they are
// dragged as one vertex. Returns how many, 0 if the cursor is on none.
static int dividers_at_cursor(struct sway_seat *seat, struct divider *out) {
	struct wlr_cursor *cursor = seat->cursor->cursor;
	struct wlr_output *wlr_output = wlr_output_layout_output_at(
			root->output_layout, cursor->x, cursor->y);
	struct sway_output *output =
		wlr_output ? output_from_wlr_output(wlr_output) : NULL;
	struct sway_workspace *ws =
		output ? output_get_active_workspace(output) : NULL;
	// A lock screen can be without a surface (its locker died): nothing
	// behind it may be reached
	if (!ws || ws->fullscreen || root->fullscreen_global ||
			(ws->gaps_inner.horizontal <= 0 && ws->gaps_inner.vertical <= 0) ||
			server.session_lock.lock) {
		return 0;
	}

	int count = 0;
	collect_dividers(seat, &ws->node, cursor->x, cursor->y, ws->gaps_inner,
			out, &count);
	int on = 0;
	while (on < count && !out[on].exact) {
		on++;
	}
	if (on == count) {
		// Not in a gap between containers: an outer gap, or a window
		return 0;
	}
	bool horiz = out[on].horiz;
	int kept = 0;
	for (int i = 0; i < count; i++) {
		if (out[i].exact || out[i].horiz != horiz) {
			out[kept++] = out[i];
		}
	}
	return kept;
}

static const char *dividers_image(struct divider *dividers, int count) {
	bool horiz = false, vert = false;
	for (int i = 0; i < count; i++) {
		horiz |= dividers[i].horiz;
		vert |= !dividers[i].horiz;
	}
	// "move" is a plain arrow in some themes; this one has four heads in all
	return horiz && vert ? "all-scroll" : horiz ? "col-resize" : "row-resize";
}

// The hint shows that the gap under the pointer can be dragged: a white line
// down the middle of a divider. Where dividers meet, each has a line from that
// point, which makes a T or a +. It fades.
#define HINT_ALPHA 0.25f
#define HINT_FADE_MS 150
#define HINT_STEP_MS 16
// A line's thickness, of the gap's width
#define HINT_LINE_WIDTH 0.2
// Its length: alone, of the divider's; each way from where dividers meet, in
// pixels
#define HINT_LINE_LENGTH 0.7
#define HINT_LEG_LENGTH 200

// shortcut: one hint for all seats, a hint per seat when two pointers are used
static struct {
	struct wlr_scene_tree *tree;
	struct wlr_scene_rect *lines[DIVIDERS_CAP];
	struct wl_event_source *timer;
	float alpha, target; // 0 hidden, 1 shown
} hint;

static int hint_step(void *data) {
	float step = (float)HINT_STEP_MS / HINT_FADE_MS;
	hint.alpha = hint.target > hint.alpha ?
		MIN(hint.target, hint.alpha + step) :
		MAX(hint.target, hint.alpha - step);
	float a = hint.alpha * HINT_ALPHA; // the colour is premultiplied
	for (int i = 0; i < DIVIDERS_CAP; i++) {
		wlr_scene_rect_set_color(hint.lines[i], (float[4]){a, a, a, a});
	}
	wlr_scene_node_set_enabled(&hint.tree->node, hint.alpha > 0);
	if (hint.alpha != hint.target) {
		wl_event_source_timer_update(hint.timer, HINT_STEP_MS);
	}
	return 0;
}

static bool hint_create(void) {
	// The seat layer is above the windows and takes no input
	hint.tree = wlr_scene_tree_create(root->layers.seat);
	hint.timer = wl_event_loop_add_timer(server.wl_event_loop, hint_step, NULL);
	bool failed = !hint.tree || !hint.timer;
	for (int i = 0; i < DIVIDERS_CAP && !failed; i++) {
		hint.lines[i] = wlr_scene_rect_create(hint.tree, 0, 0, (float[4]){0});
		failed = !hint.lines[i];
	}
	if (failed) {
		if (hint.tree) {
			wlr_scene_node_destroy(&hint.tree->node);
		}
		if (hint.timer) {
			wl_event_source_remove(hint.timer);
		}
		hint.tree = NULL;
		return false;
	}
	wlr_scene_node_set_enabled(&hint.tree->node, false);
	return true;
}

static struct wlr_box divider_gap(struct divider *d) {
	struct wlr_box gap = {
		.x = d->con->pending.x,
		.y = d->con->pending.y,
		.width = d->con->pending.width,
		.height = d->con->pending.height,
	};
	if (d->horiz) {
		gap.x += gap.width;
		gap.width = d->sib->pending.x - gap.x;
	} else {
		gap.y += gap.height;
		gap.height = d->sib->pending.y - gap.y;
	}
	return gap;
}

// Show the hint for these dividers, which meet at one point if they are of
// both directions; with none, hide it.
static void hint_show(struct divider *dividers, int count) {
	// Asked to hide before the config is loaded, when the first seat is made
	if (count && !config->divider_hint) {
		count = 0;
	}
	if (!hint.tree && (!count || !hint_create())) {
		return;
	}
	hint.target = count ? 1 : 0;

	// With none, the lines stay where they are while they fade
	struct divider *col = NULL, *row = NULL;
	for (int i = count - 1; i >= 0; i--) {
		if (dividers[i].horiz) {
			col = &dividers[i];
		} else {
			row = &dividers[i];
		}
	}
	for (int i = 0; count && i < DIVIDERS_CAP; i++) {
		wlr_scene_node_set_enabled(&hint.lines[i]->node, i < count);
		if (i >= count) {
			continue;
		}
		struct divider *d = &dividers[i];
		struct wlr_box box = divider_gap(d);
		int *across = d->horiz ? &box.x : &box.y;
		int *thick = d->horiz ? &box.width : &box.height;
		int *along = d->horiz ? &box.y : &box.x;
		int *length = d->horiz ? &box.height : &box.width;

		int line = MAX(1, lround(*thick * HINT_LINE_WIDTH));
		*across += (*thick - line) / 2;
		*thick = line;

		struct divider *meets = d->horiz ? row : col;
		if (!meets) {
			line = *length * HINT_LINE_LENGTH;
			*along += (*length - line) / 2;
			*length = line;
		} else {
			// From the line of the divider it meets, and not over it: where
			// lines overlap they would show twice as bright
			struct wlr_box other = divider_gap(meets);
			int gap = d->horiz ? other.height : other.width;
			line = MAX(1, lround(gap * HINT_LINE_WIDTH));
			int near = (d->horiz ? other.y : other.x) + (gap - line) / 2;
			int far = near + line;
			int leg = HINT_LEG_LENGTH;
			int start = *along, end = *along + *length;
			if (end <= near) { // it ends there
				start = MAX(start, near - leg);
				end = near;
			} else if (start >= far) { // it begins there
				end = MIN(end, far + leg);
				start = far;
			} else { // it goes through
				start = MAX(start, near - leg);
				end = MIN(end, far + leg);
			}
			*along = start;
			*length = end - start;
		}
		wlr_scene_node_set_position(&hint.lines[i]->node, box.x, box.y);
		wlr_scene_rect_set_size(hint.lines[i], box.width, box.height);
	}
	if (hint.alpha != hint.target) {
		wl_event_source_timer_update(hint.timer, HINT_STEP_MS);
	}
}

const char *seat_divider_hover(struct sway_seat *seat, bool on_gap) {
	struct divider found[DIVIDERS_CAP];
	int count = on_gap ? dividers_at_cursor(seat, found) : 0;
	hint_show(found, count);
	return count ? dividers_image(found, count) : NULL;
}

static void arrange_parent(struct sway_container *con) {
	if (con->pending.parent) {
		arrange_container(con->pending.parent);
	} else {
		arrange_workspace(con->pending.workspace);
	}
}

static void handle_button(struct sway_seat *seat, uint32_t time_msec,
		struct wlr_input_device *device, uint32_t button,
		enum wl_pointer_button_state state) {
	struct seatop_resize_divider_event *e = seat->seatop_data;
	if (seat->cursor->pressed_button_count == 0) {
		for (int i = 0; i < e->count; i++) {
			arrange_parent(e->dividers[i].con);
		}
		seatop_begin_default(seat);
		transaction_commit_dirty();
	}
}

// Whether con and sib are still neighbours in a split of the divider's
// direction. A command can change the tree under a drag.
static bool divider_intact(struct divider *d) {
	list_t *siblings = container_get_siblings(d->con);
	int i = siblings ? list_find(siblings, d->con) : -1;
	return i >= 0 && i + 1 < siblings->length &&
		siblings->items[i + 1] == d->sib &&
		container_parent_layout(d->con) == (d->horiz ? L_HORIZ : L_VERT);
}

static void handle_pointer_motion(struct sway_seat *seat, uint32_t time_msec) {
	struct seatop_resize_divider_event *e = seat->seatop_data;
	for (int i = 0; i < e->count; i++) {
		if (!divider_intact(&e->dividers[i])) {
			// container_resize_tiled would move some other boundary
			seatop_begin_default(seat);
			return;
		}
	}
	for (int i = 0; i < e->count; i++) {
		struct divider *d = &e->dividers[i];
		int moved = d->horiz ? seat->cursor->cursor->x - e->ref_lx :
			seat->cursor->cursor->y - e->ref_ly;
		int amount = d->orig + moved -
			(d->horiz ? d->con->pending.width : d->con->pending.height);
		if (amount != 0) {
			container_resize_tiled(d->con,
					d->horiz ? WLR_EDGE_RIGHT : WLR_EDGE_BOTTOM, amount);
		}
	}
	hint_show(e->dividers, e->count);
	transaction_commit_dirty();
}

static void handle_unref(struct sway_seat *seat, struct sway_container *con) {
	struct seatop_resize_divider_event *e = seat->seatop_data;
	for (int i = 0; i < e->count; i++) {
		if (e->dividers[i].con == con || e->dividers[i].sib == con) {
			seatop_begin_default(seat);
			return;
		}
	}
}

static void handle_end(struct sway_seat *seat) {
	struct seatop_resize_divider_event *e = seat->seatop_data;
	for (int i = 0; i < e->count; i++) {
		struct divider *d = &e->dividers[i];
		if (!d->con->node.destroying) {
			container_set_resizing(d->con, false);
		}
		if (!d->sib->node.destroying) {
			container_set_resizing(d->sib, false);
		}
	}
}

static const struct sway_seatop_impl seatop_impl = {
	.button = handle_button,
	.pointer_motion = handle_pointer_motion,
	.unref = handle_unref,
	.end = handle_end,
};

bool seatop_begin_resize_divider(struct sway_seat *seat) {
	struct seatop_resize_divider_event *e =
		calloc(1, sizeof(struct seatop_resize_divider_event));
	if (!e) {
		return false;
	}
	e->count = dividers_at_cursor(seat, e->dividers);
	if (!e->count) {
		free(e);
		return false;
	}
	seatop_end(seat);

	e->ref_lx = seat->cursor->cursor->x;
	e->ref_ly = seat->cursor->cursor->y;
	for (int i = 0; i < e->count; i++) {
		struct divider *d = &e->dividers[i];
		d->orig = d->horiz ? d->con->pending.width : d->con->pending.height;
		container_set_resizing(d->con, true);
		container_set_resizing(d->sib, true);
	}

	seat->seatop_impl = &seatop_impl;
	seat->seatop_data = e;

	cursor_set_image(seat->cursor, dividers_image(e->dividers, e->count), NULL);
	hint_show(e->dividers, e->count);
	transaction_commit_dirty();
	wlr_seat_pointer_notify_clear_focus(seat->wlr_seat);
	return true;
}
