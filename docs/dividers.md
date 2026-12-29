# Draggable dividers

What this fork adds to the gaps between tiled windows. The base is upstream `master` at
`15f4b26d` (0.6.2 plus two commits).

## Behaviour

With inner gaps on, the gap between two neighbouring tiled windows is a divider. Press the left
button in it and drag: the boundary follows the pointer, one side grows and the other shrinks.
No modifier is needed, and the focus does not change.

| Where the press lands | What moves |
|---|---|
| A gap between two columns | That column boundary, over its whole height, whatever is stacked in the columns. |
| A gap between two rows inside a column | That row boundary only. The other columns are left alone. |
| Where a column gap and a row gap meet (a vertex or a T) | Both boundaries at once. Row gaps of two columns that are in line at a vertex stay in line. |
| An outer gap, a tab bar, a window, anything floating over the gap | Nothing new: sway does what it did before. |
| Anywhere, while the session is locked | Nothing, also on a lock screen whose locker has died. |

A drag ends at once if a command changes the tree under it, so that the two sides are no longer
neighbours in the same split: a window opening between them, one of them moving away, the
layout changing.

One thing is lost: a click in an inner gap used to focus the workspace, and now starts a drag.

The press must land in a gap. A gap of the other direction joins the drag when it comes within
its own gap's width of the pointer, so a vertex is easier to hit than the crossing itself. The
pointer shows `col-resize`, `row-resize`, or the four-headed `all-scroll` on a vertex.

While the pointer is on a divider, a faint white line fades in down the middle of the gap: 20%
of the gap wide and 70% of the divider long. Where dividers meet, each gets a line from that
point instead, 200 px long in each direction it runs: a T or a +. The lines follow the
dividers during a drag and fade out when the pointer leaves.

`divider_hint enable|disable` turns the lines on or off, in the config or over IPC; the gaps drag
either way. It is on by default.

There are no other commands or settings. The dividers are the inner gaps:
`swaymsg gaps inner all set 16` turns them on for every open workspace, `gaps inner all set 0`
turns them off. `gaps inner_horizontal` is the gap between columns alone, and `gaps inner_vertical`
the one between rows. A workspace without inner gaps, or one showing a fullscreen window, has none.

## Source

- `sway/input/seatop_resize_divider.c` (new): finds the dividers under the pointer from the
  pending layout and runs the drag as a seat operation, moving each boundary with
  `container_resize_tiled`, the function behind the `resize` command and the border drag.
- `sway/input/seatop_default.c`: a left press that lands on no surface and nothing floating
  tries a divider first.
- `sway/input/cursor.c`: the pointer image over a divider.

## Test

`test/dividers.sh [pair|column|vertex|tee|outer|locked|stale|hint|plus|tjoin|nohint ...]` runs the built sway headless, with
a runtime directory of its own, sets the gaps at runtime, drags with a virtual pointer and
compares window sizes. It needs `alacritty`, `jq`, `grim`, `swaylock`, and the click helper built from
`statusbar/examples/click.rs` in rustop (`RUSTOP` names the checkout if it is not
`~/widgets/rustop`). `SWAY` names the binary if it is not `build/sway/sway`.

## Known limits

- The pointer images over a divider have no test; they were looked at by hand.
- There is one hint for all seats: with two pointers on two dividers, only one is marked.
- The hit test uses the layout sway is moving to, not the frame on screen: during an animation
  a press where a gap is about to be starts a drag.
- During a drag-and-drop the pointer still shows the resize images over a gap.
- If a window leaves a split container on one side of the divider while it is dragged, that
  window can keep its "resizing" state until it is next resized.
- Not settled: whether a press on the shadow of a panel (a layer surface) lying over a gap
  starts a drag.
- At most eight dividers meet at one point. More do not occur in a layout a person makes.
- A gap narrower than a few pixels is hard to hit: the divider is exactly as wide as the gap.
