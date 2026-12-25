#include <limits.h>
#include <wlr/types/wlr_cursor.h>
#include <wlr/util/edges.h>
#include "log.h"
#include "sway/desktop/transaction.h"
#include "sway/input/cursor.h"
#include "sway/input/seat.h"
#include "sway/ipc-server.h"
#include "sway/output.h"
#include "sway/server.h"
#include "sway/tree/arrange.h"
#include "sway/tree/node.h"
#include "sway/tree/view.h"
#include "sway/tree/workspace.h"

// The dropzones of a window, as fractions of its width or height, counted from
// its edge. The outer one drops at the edge of a layout container around the
// window, up to the second one drops beside the window, the rest swaps.
#define DROP_LAYOUT_BORDER 0.1
#define DROP_SIDE 0.3

// Thickness of indicator when dropping onto a titlebar.  This should be a
// multiple of 2.
#define DROP_SPLIT_INDICATOR 10

struct seatop_move_tiling_event {
	struct sway_container *con;
	struct sway_node *target_node;
	enum wlr_edges target_edge;
	double ref_lx, ref_ly; // cursor's x/y at start of op
	bool threshold_reached;
	bool split_target;
	bool insert_after_target;
	// The last move made during this drag. applied_node is only compared.
	bool applied;
	struct sway_node *applied_node;
	enum wlr_edges applied_edge;
	bool applied_split;
	bool applied_after;
	double applied_lx, applied_ly; // cursor's x/y when it was made
	// Fires when the cursor has rested near rest_lx/ly for tiling_drag_delay,
	// so that a side or the centre of a window can be picked before the
	// layout changes
	struct wl_event_source *rest_timer;
	bool resting;
	double rest_lx, rest_ly;
	// The shadow over where the dragged container would go, shown while the
	// cursor is on a target the move has not been made to yet
	struct wlr_box drop_box;
	bool previewing;
	struct wlr_scene_rect *indicator_rect;
	struct wlr_scene_blur *indicator_blur;
};

static const struct sway_seatop_impl seatop_impl;

static void handle_end(struct sway_seat *seat) {
	struct seatop_move_tiling_event *e = seat->seatop_data;
	wl_event_source_remove(e->rest_timer);
	wlr_scene_node_destroy(&e->indicator_rect->node);
	wlr_scene_node_destroy(&e->indicator_blur->node);
	server.live_tiling_drags--;
}

// The cursor's distance from (lx, ly) exceeds tiling_drag_threshold.
static bool beyond_threshold(struct sway_seat *seat, double lx, double ly) {
	double cx = seat->cursor->cursor->x;
	double cy = seat->cursor->cursor->y;

	// Even if the operation goes across multiple outputs of varying scales,
	// just use the scale for the output that the cursor is currently on for
	// simplicity.
	struct wlr_output *wlr_output = wlr_output_layout_output_at(
			root->output_layout, cx, cy);
	double output_scale = wlr_output ? wlr_output->scale : 1;
	double threshold = config->tiling_drag_threshold * output_scale;
	return (cx - lx) * (cx - lx) + (cy - ly) * (cy - ly) > threshold * threshold;
}

static void handle_motion_prethreshold(struct sway_seat *seat) {
	struct seatop_move_tiling_event *e = seat->seatop_data;
	// If the threshold has been exceeded, start the actual drag
	if (beyond_threshold(seat, e->ref_lx, e->ref_ly)) {
		e->threshold_reached = true;
		cursor_set_image(seat->cursor, "grab", NULL);
	}
}

// Shrink the box to its DROP_SIDE zone at the edge, or to what is left of it
// in the middle
static void resize_box(struct wlr_box *box, enum wlr_edges edge) {
	int thick_x = box->width * DROP_SIDE;
	int thick_y = box->height * DROP_SIDE;
	switch (edge) {
	case WLR_EDGE_TOP:
		box->height = thick_y;
		break;
	case WLR_EDGE_LEFT:
		box->width = thick_x;
		break;
	case WLR_EDGE_RIGHT:
		box->x = box->x + box->width - thick_x;
		box->width = thick_x;
		break;
	case WLR_EDGE_BOTTOM:
		box->y = box->y + box->height - thick_y;
		box->height = thick_y;
		break;
	case WLR_EDGE_NONE:
		box->x += thick_x;
		box->y += thick_y;
		box->width -= thick_x * 2;
		box->height -= thick_y * 2;
		break;
	}
}

// Returns whether a shadow is now shown in another place than before.
static bool show_preview(struct seatop_move_tiling_event *e, bool show) {
	struct wlr_box *box = &e->drop_box;
	wlr_scene_node_set_enabled(&e->indicator_rect->node, show);
	wlr_scene_node_set_enabled(&e->indicator_blur->node, show);
	if (!show || (e->previewing && e->indicator_rect->node.x == box->x &&
			e->indicator_rect->node.y == box->y &&
			e->indicator_rect->width == box->width &&
			e->indicator_rect->height == box->height)) {
		e->previewing = show;
		return false;
	}
	e->previewing = true;
	sway_log(SWAY_DEBUG, "drop preview %d,%d %dx%d",
			box->x, box->y, box->width, box->height);

	wlr_scene_node_set_position(&e->indicator_rect->node, box->x, box->y);
	wlr_scene_rect_set_size(e->indicator_rect, box->width, box->height);

	wlr_scene_node_set_position(&e->indicator_blur->node, box->x, box->y);
	wlr_scene_blur_set_size(e->indicator_blur, box->width, box->height);

	int corner_radius = MIN(e->con->corner_radius,
			MIN(box->width / 2, box->height / 2));
	wlr_scene_rect_set_corner_radii(e->indicator_rect,
			corner_radii_all(corner_radius));
	wlr_scene_blur_set_corner_radii(e->indicator_blur,
			corner_radii_all(corner_radius));
	return true;
}

static void split_border(double pos, int offset, int len, int n_children,
		int avoid, int *out_pos, bool *out_after) {
	int region = 2 * n_children * (pos - offset) / len;
	// If the cursor is over the right side of a left-adjacent titlebar, or the
	// left side of a right-adjacent titlebar, it's position when dropped will
	// be the same.  To avoid this, shift the region for adjacent containers.
	if (avoid >= 0) {
		if (region == 2 * avoid - 1 || region == 2 * avoid) {
			region--;
		} else if (region == 2 * avoid + 1 || region == 2 * avoid + 2) {
			region++;
		}
	}

	int child_index = (region + 1) / 2;
	*out_after = region % 2;
	// When dropping at the beginning or end of a container, show the drop
	// region within the container boundary, otherwise show it on top of the
	// border between two titlebars.
	if (child_index == 0) {
		*out_pos = offset;
	} else if (child_index == n_children) {
		*out_pos = offset + len - DROP_SPLIT_INDICATOR;
	} else {
		*out_pos = offset + child_index * len / n_children -
			DROP_SPLIT_INDICATOR / 2;
	}
}

static bool split_titlebar(struct sway_node *node, struct sway_container *avoid,
		struct wlr_cursor *cursor, struct wlr_box *title_box, bool *after) {
	struct sway_container *con = node->sway_container;
	struct sway_node *parent = &con->pending.parent->node;
	int title_height = container_titlebar_height();
	struct wlr_box box;
	int n_children, avoid_index;
	enum sway_container_layout layout =
		parent ? node_get_layout(parent) : L_NONE;
	if (layout == L_TABBED || layout == L_STACKED) {
		node_get_box(parent, &box);
		n_children = node_get_children(parent)->length;
		avoid_index = list_find(node_get_children(parent), avoid);
	} else {
		node_get_box(node, &box);
		n_children = 1;
		avoid_index = -1;
	}
	if (layout == L_STACKED && cursor->y < box.y + title_height * n_children) {
		// Drop into stacked titlebars.
		title_box->width = box.width;
		title_box->height = DROP_SPLIT_INDICATOR;
		title_box->x = box.x;
		split_border(cursor->y, box.y, title_height * n_children,
			n_children, avoid_index, &title_box->y, after);
		return true;
	} else if (layout != L_STACKED && cursor->y < box.y + title_height) {
		// Drop into side-by-side titlebars.
		title_box->width = DROP_SPLIT_INDICATOR;
		title_box->height = title_height;
		title_box->y = box.y;
		split_border(cursor->x, box.x, box.width, n_children,
			avoid_index, &title_box->x, after);
		return true;
	}
	return false;
}

// The tiled container at the point in the pending layout: the tab whose title
// is under it (which may be a split container), or else the visible view.
// NULL if there is none. The scene is not asked: its boxes may be
// mid-animation.
static struct sway_container *container_at_pending(struct sway_seat *seat,
		struct sway_node *parent, double lx, double ly) {
	list_t *children = node_get_children(parent);
	enum sway_container_layout layout = node_get_layout(parent);
	struct sway_node *active = NULL;
	if (layout == L_TABBED || layout == L_STACKED) {
		struct wlr_box box;
		node_get_box(parent, &box);
		int title_height = container_titlebar_height();
		int index = -1;
		if (layout == L_TABBED && ly < box.y + title_height && box.width > 0) {
			index = (lx - box.x) * children->length / box.width;
		} else if (layout == L_STACKED && title_height > 0) {
			index = (ly - box.y) / title_height;
		}
		if (index >= 0 && index < children->length) {
			return children->items[index];
		}
		active = seat_get_active_tiling_child(seat, parent);
	}
	for (int i = 0; i < children->length; i++) {
		struct sway_container *child = children->items[i];
		struct wlr_box box;
		node_get_box(&child->node, &box);
		// Only the shown tab of a tabbed or stacked container can be hit
		if (active ? &child->node != active :
				!wlr_box_contains_point(&box, lx, ly)) {
			continue;
		}
		return child->view ? child :
			container_at_pending(seat, &child->node, lx, ly);
	}
	return NULL;
}

static bool has_title_bar(struct sway_container *con) {
	enum sway_container_layout layout = container_parent_layout(con);
	return con->pending.border == B_NORMAL ||
		layout == L_TABBED || layout == L_STACKED;
}

static void handle_motion_postthreshold(struct sway_seat *seat) {
	struct seatop_move_tiling_event *e = seat->seatop_data;
	e->split_target = false;
	e->target_node = NULL;
	e->target_edge = WLR_EDGE_NONE;
	struct sway_cursor *cursor = seat->cursor;

	struct wlr_output *wlr_output = wlr_output_layout_output_at(
			root->output_layout, cursor->cursor->x, cursor->cursor->y);
	struct sway_output *output =
		wlr_output ? output_from_wlr_output(wlr_output) : NULL;
	struct sway_workspace *ws =
		output ? output_get_active_workspace(output) : NULL;
	if (!ws || ws->fullscreen || root->fullscreen_global) {
		return;
	}
	struct wlr_box ws_box;
	workspace_get_box(ws, &ws_box);
	if (!wlr_box_contains_point(&ws_box,
				cursor->cursor->x, cursor->cursor->y)) {
		// Eg. hovered over a layer surface such as swaybar
		return;
	}

	struct sway_container *con = container_at_pending(seat, &ws->node,
			cursor->cursor->x, cursor->cursor->y);
	if (!con) {
		if (ws->tiling->length == 0) {
			// Empty workspace
			e->target_node = &ws->node;
			e->drop_box = ws_box;
		}
		return;
	}

	struct sway_node *node = &con->node;
	// The dragged container is not a target, its edges included: the move is
	// made while the button is down, and from there it would be made again
	// on every motion. The one exception is the way out of tabs, below.
	bool own = con == e->con || container_has_ancestor(con, e->con);

	// Check if the cursor is over a titlebar
	if (!con->view || (has_title_bar(con) &&
				cursor->cursor->y < con->pending.content_y)) {
		// Not the dragged container's own titlebar, which would also read
		// as the top edge of its tabs
		if (own) {
			return;
		}
		struct wlr_box title_box;
		if (split_titlebar(node, e->con, cursor->cursor,
					&title_box, &e->insert_after_target)) {
			e->target_node = node;
			e->split_target = true;
			e->drop_box = title_box;
			return;
		}
		if (!con->view) {
			return;
		}
	}

	// Traverse the ancestors, trying to find a layout container perpendicular
	// to the edge. Eg. close to the top or bottom of a horiz layout.
	int band_x = con->pending.content_width * DROP_LAYOUT_BORDER;
	int band_y = con->pending.content_height * DROP_LAYOUT_BORDER;
	int thresh_top = con->pending.content_y + band_y;
	int thresh_bottom = con->pending.content_y +
		con->pending.content_height - band_y;
	int thresh_left = con->pending.content_x + band_x;
	int thresh_right = con->pending.content_x +
		con->pending.content_width - band_x;
	if (own) {
		// Only the edge of a tabbed or stacked container the dragged one is
		// in: it takes the dragged one out, and so cannot be made twice.
		con = e->con;
	}
	while (con) {
		enum wlr_edges edge = WLR_EDGE_NONE;
		enum sway_container_layout layout = container_parent_layout(con);
		if (own && layout != L_TABBED && layout != L_STACKED) {
			con = con->pending.parent;
			continue;
		}
		struct wlr_box box;
		node_get_box(node_get_parent(&con->node), &box);
		if (layout == L_HORIZ || layout == L_TABBED) {
			if (cursor->cursor->y < thresh_top) {
				edge = WLR_EDGE_TOP;
				if (thresh_top < box.y) thresh_top = box.y;
				box.height = thresh_top - box.y;
			} else if (cursor->cursor->y > thresh_bottom) {
				edge = WLR_EDGE_BOTTOM;
				if (thresh_bottom > box.y + box.height) thresh_bottom = box.y + box.height;
				box.height = box.y + box.height - thresh_bottom;
				box.y = thresh_bottom;
			}
		} else if (layout == L_VERT || layout == L_STACKED) {
			if (cursor->cursor->x < thresh_left) {
				edge = WLR_EDGE_LEFT;
				if (thresh_left < box.x) thresh_left = box.x;
				box.width = thresh_left - box.x;
			} else if (cursor->cursor->x > thresh_right) {
				edge = WLR_EDGE_RIGHT;
				if (thresh_right > box.x + box.width) thresh_right = box.x + box.width;
				box.width = box.x + box.width - thresh_right;
				box.x = thresh_right;
			}
		}
		if (edge) {
			e->target_node = node_get_parent(&con->node);
			if (e->target_node && (e->target_node == &e->con->node ||
					node_has_ancestor(e->target_node, &e->con->node))) {
				e->target_node = node_get_parent(&e->con->node);
			}
			e->target_edge = edge;
			e->drop_box = box;
			return;
		}
		con = con->pending.parent;
	}
	if (own) {
		return;
	}

	// Use the hovered view
	con = node->sway_container;
	if (!con->view->surface || con->pending.width <= 0 ||
			con->pending.height <= 0) {
		return;
	}

	// Find the closest edge, each distance as a fraction of the window's
	// width or height, so that the zones keep the window's proportions
	double fx = (cursor->cursor->x - con->pending.x) / con->pending.width;
	double fy = (cursor->cursor->y - con->pending.y) / con->pending.height;
	double closest = DROP_SIDE;
	if (fy < closest) {
		closest = fy;
		e->target_edge = WLR_EDGE_TOP;
	}
	if (fx < closest) {
		closest = fx;
		e->target_edge = WLR_EDGE_LEFT;
	}
	if (1 - fx < closest) {
		closest = 1 - fx;
		e->target_edge = WLR_EDGE_RIGHT;
	}
	if (1 - fy < closest) {
		e->target_edge = WLR_EDGE_BOTTOM;
	}

	e->target_node = node;
	e->drop_box = (struct wlr_box){
		.x = con->pending.content_x,
		.y = con->pending.content_y,
		.width = con->pending.content_width,
		.height = con->pending.content_height,
	};
	resize_box(&e->drop_box, e->target_edge);
}

static bool is_parallel(enum sway_container_layout layout,
		enum wlr_edges edge) {
	bool layout_is_horiz = layout == L_HORIZ || layout == L_TABBED;
	bool edge_is_horiz = edge == WLR_EDGE_LEFT || edge == WLR_EDGE_RIGHT;
	return layout_is_horiz == edge_is_horiz;
}

// Move the dragged container to the current target.
static void apply_move(struct sway_seat *seat) {
	struct seatop_move_tiling_event *e = seat->seatop_data;
	sway_log(SWAY_DEBUG, "live move");

	e->applied = true;
	e->applied_node = e->target_node;
	e->applied_edge = e->target_edge;
	e->applied_split = e->split_target;
	e->applied_after = e->insert_after_target;
	e->applied_lx = seat->cursor->cursor->x;
	e->applied_ly = seat->cursor->cursor->y;

	struct sway_container *con = e->con;
	struct sway_container *old_parent = con->pending.parent;
	struct sway_workspace *old_ws = con->pending.workspace;
	struct sway_node *target_node = e->target_node;
	struct sway_workspace *new_ws = target_node->type == N_WORKSPACE ?
		target_node->sway_workspace : target_node->sway_container->pending.workspace;
	enum wlr_edges edge = e->target_edge;
	int after = edge != WLR_EDGE_TOP && edge != WLR_EDGE_LEFT;
	bool swap = edge == WLR_EDGE_NONE && target_node->type == N_CONTAINER &&
		!e->split_target;

	if (!swap) {
		container_detach(con);
	}

	// Moving container into empty workspace
	if (target_node->type == N_WORKSPACE && edge == WLR_EDGE_NONE) {
		con = workspace_add_tiling(new_ws, con);
	} else if (e->split_target) {
		struct sway_container *target = target_node->sway_container;
		enum sway_container_layout layout = container_parent_layout(target);
		if (layout != L_TABBED && layout != L_STACKED) {
			container_split(target, L_TABBED);
		}
		container_add_sibling(target, con, e->insert_after_target);
		ipc_event_window(con, "move");
	} else if (target_node->type == N_CONTAINER) {
		// Moving container before/after another
		struct sway_container *target = target_node->sway_container;
		if (swap) {
			container_swap(target_node->sway_container, con);
		} else {
			enum sway_container_layout layout = container_parent_layout(target);
			if (edge && !is_parallel(layout, edge)) {
				enum sway_container_layout new_layout = edge == WLR_EDGE_TOP ||
					edge == WLR_EDGE_BOTTOM ? L_VERT : L_HORIZ;
				container_split(target, new_layout);
			}
			container_add_sibling(target, con, after);
			ipc_event_window(con, "move");
		}
	} else {
		// Target is a workspace which requires splitting
		enum sway_container_layout new_layout = edge == WLR_EDGE_TOP ||
			edge == WLR_EDGE_BOTTOM ? L_VERT : L_HORIZ;
		workspace_split(new_ws, new_layout);
		workspace_insert_tiling(new_ws, con, after ? new_ws->tiling->length : 0);
	}

	if (old_parent) {
		container_reap_empty(old_parent);
	}
	// As the move command does, so that a drag over several targets does not
	// leave nested splits behind. The target may be freed by this.
	workspace_squash(old_ws);
	if (new_ws != old_ws) {
		workspace_squash(new_ws);
	}
	// The squash may have dissolved the dragged container, which ended the
	// drag and freed e.
	if (seat->seatop_impl != &seatop_impl) {
		arrange_workspace(old_ws);
		if (new_ws != old_ws) {
			arrange_workspace(new_ws);
		}
		transaction_commit_dirty();
		return;
	}
	e->target_node = NULL;

	// This is a bit dirty, but we'll set the dimensions to that of a sibling.
	// I don't think there's any other way to make it consistent without
	// changing how we auto-size containers.
	list_t *siblings = container_get_siblings(con);
	if (siblings->length > 1) {
		int index = list_find(siblings, con);
		struct sway_container *sibling = index == 0 ?
			siblings->items[1] : siblings->items[index - 1];
		con->pending.width = sibling->pending.width;
		con->pending.height = sibling->pending.height;
		con->width_fraction = sibling->width_fraction;
		con->height_fraction = sibling->height_fraction;
	}

	arrange_workspace(old_ws);
	if (new_ws != old_ws) {
		arrange_workspace(new_ws);
	}

	transaction_commit_dirty();
}

// Find the target under the cursor. False if there is none, or it is the one
// the last move was made to.
static bool find_new_target(struct sway_seat *seat) {
	struct seatop_move_tiling_event *e = seat->seatop_data;
	handle_motion_postthreshold(seat);
	return e->target_node && !(e->applied &&
			e->target_node == e->applied_node &&
			e->target_edge == e->applied_edge &&
			e->split_target == e->applied_split &&
			e->insert_after_target == e->applied_after);
}

static void handle_pointer_motion(struct sway_seat *seat, uint32_t time_msec) {
	struct seatop_move_tiling_event *e = seat->seatop_data;
	if (!e->threshold_reached) {
		handle_motion_prethreshold(seat);
		return;
	}
	// Let the layout settle under the cursor after a move
	if (e->applied && !beyond_threshold(seat, e->applied_lx, e->applied_ly)) {
		return;
	}
	bool found = find_new_target(seat);
	// The wait starts again when the shadow moves, even if the cursor
	// hardly did: another zone was picked
	bool moved = show_preview(e, found);
	if (!found) {
		e->resting = false;
		wl_event_source_timer_update(e->rest_timer, 0);
	} else if (!e->resting || moved ||
			beyond_threshold(seat, e->rest_lx, e->rest_ly)) {
		e->resting = true;
		e->rest_lx = seat->cursor->cursor->x;
		e->rest_ly = seat->cursor->cursor->y;
		wl_event_source_timer_update(e->rest_timer, config->tiling_drag_delay);
	}
}

static int handle_rest(void *data) {
	struct sway_seat *seat = data;
	struct seatop_move_tiling_event *e = seat->seatop_data;
	e->resting = false;
	// The target is found again: the layout may have changed meanwhile
	bool found = find_new_target(seat);
	show_preview(e, false);
	if (found) {
		apply_move(seat);
	}
	return 0;
}

// The moves were made during the drag; releasing ends it. Released on a
// target before the delay is over, the container is dropped there at once.
static void finalize_move(struct sway_seat *seat) {
	struct seatop_move_tiling_event *e = seat->seatop_data;
	if (e->resting && find_new_target(seat)) {
		apply_move(seat);
		// which may have ended the drag itself
		if (seat->seatop_impl != &seatop_impl) {
			return;
		}
	}
	seatop_begin_default(seat);
}

static void handle_button(struct sway_seat *seat, uint32_t time_msec,
		struct wlr_input_device *device, uint32_t button,
		enum wl_pointer_button_state state) {
	if (seat->cursor->pressed_button_count == 0) {
		finalize_move(seat);
	}
}

static void handle_tablet_tool_tip(struct sway_seat *seat,
		struct sway_tablet_tool *tool, uint32_t time_msec,
		enum wlr_tablet_tool_tip_state state) {
	if (state == WLR_TABLET_TOOL_TIP_UP) {
		finalize_move(seat);
	}
}

static void handle_unref(struct sway_seat *seat, struct sway_container *con) {
	struct seatop_move_tiling_event *e = seat->seatop_data;
	if (e->target_node == &con->node) { // Drop target
		e->target_node = NULL;
	}
	if (e->applied_node == &con->node) {
		e->applied_node = NULL;
	}
	if (e->con == con) { // The container being moved
		seatop_begin_default(seat);
	}
}

static const struct sway_seatop_impl seatop_impl = {
	.button = handle_button,
	.pointer_motion = handle_pointer_motion,
	.tablet_tool_tip = handle_tablet_tool_tip,
	.unref = handle_unref,
	.end = handle_end,
};

void seatop_begin_move_tiling_threshold(struct sway_seat *seat,
		struct sway_container *con) {
	seatop_end(seat);

	struct seatop_move_tiling_event *e =
		calloc(1, sizeof(struct seatop_move_tiling_event));
	if (!e) {
		return;
	}
	e->rest_timer = wl_event_loop_add_timer(server.wl_event_loop,
			handle_rest, seat);
	if (!e->rest_timer) {
		free(e);
		return;
	}

	const float *indicator = config->border_colors.focused.indicator;
	float color[4] = {
		indicator[0] * .5,
		indicator[1] * .5,
		indicator[2] * .5,
		indicator[3] * .5,
	};
	e->indicator_blur = wlr_scene_blur_create(seat->scene_tree, 0, 0);
	e->indicator_rect = e->indicator_blur ?
		wlr_scene_rect_create(seat->scene_tree, 0, 0, color) : NULL;
	if (!e->indicator_rect) {
		if (e->indicator_blur) {
			wlr_scene_node_destroy(&e->indicator_blur->node);
		}
		wl_event_source_remove(e->rest_timer);
		free(e);
		return;
	}
	wlr_scene_node_set_enabled(&e->indicator_rect->node, false);
	wlr_scene_node_set_enabled(&e->indicator_blur->node, false);

	e->con = con;
	e->ref_lx = seat->cursor->cursor->x;
	e->ref_ly = seat->cursor->cursor->y;

	seat->seatop_impl = &seatop_impl;
	seat->seatop_data = e;
	server.live_tiling_drags++;

	container_raise_floating(con);
	transaction_commit_dirty();
	wlr_seat_pointer_notify_clear_focus(seat->wlr_seat);
}

void seatop_begin_move_tiling(struct sway_seat *seat,
		struct sway_container *con) {
	seatop_begin_move_tiling_threshold(seat, con);
	struct seatop_move_tiling_event *e = seat->seatop_data;
	if (e) {
		e->threshold_reached = true;
		cursor_set_image(seat->cursor, "grab", NULL);
	}
}
