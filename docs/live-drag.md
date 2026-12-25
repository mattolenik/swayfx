# Live tiling drag

What this fork changes in swayfx: dragging a tiled window rearranges the layout while the
button is still down, and a slow window never holds the drag up. Everything else, the config
and the IPC included, is upstream swayfx.

The base is upstream `master` at `15f4b26d` (0.6.2 plus two commits).

## How the drag behaves

Start it as before: the floating modifier and the move button on a tiled window, or the left
button on a title bar.

1. **Move the pointer over another window.** A shadow shows where the dragged window will
   drop. It is sway's drop indicator, in the colour of `client.focused`'s indicator at half
   strength.
2. **Rest there for 400 ms** (`tiling_drag_delay`)**.** The move is made, the shadow goes, and the windows take their new
   places. Resting means staying within `tiling_drag_threshold` (9 px by default) of where the
   pointer stopped. Moving the shadow to another zone starts the wait again.
3. **Carry on.** The button is still down, so the window can be moved again, as often as
   wanted. Releasing the button ends the drag.
   Released while the shadow shows, before the wait is over, the window is dropped there at once:
   a quick drag and drop needs no wait.

There is no cancel. To undo a move, drag the window back.

### Zones

Each window under the pointer has three zones, measured as fractions of that window's own
width and height.

| Zone | Where | What resting there does |
|---|---|---|
| Outer band | the outer 10% | Drops the window at that edge of the whole row or column the target is in |
| Side | from there to 30% | Drops the window beside the target, on that side |
| Centre | the middle 40% each way | Swaps the two windows |

In a corner, the edge that counts is the one closer as a fraction of the window, not in pixels.

### The dragged window itself

The pointer over the dragged window is never a target, its edges included. A move made from
there would be made again on every motion.

### Tabs and stacks

- The title under the pointer is the target, so dragging a tab along the tab bar reorders the
  tabs. The dragged container's own title is no target.
- The band just under a tab bar, or at the left and right edge of a stack, takes the dragged
  window out of the tabs or stack it is in. This is the one case where the dragged window's own
  area is a target.
- A title bar makes tabs only where one is drawn: `border normal`, or a tabbed or stacked
  parent. With pixel borders, crossing a window's top border does not tab it.

### Slow windows

While a tiling drag is in progress, a layout change is shown at once and does not wait for
windows to redraw, as with `sway -D noatomic`. A window that has not redrawn yet shows its
last contents in its new box: stretched if the box grew, cut off at the right and bottom if it
shrank. A frozen window stays like that until it wakes and holds nothing else up.

Outside a drag, the 200 ms wait for windows is unchanged.

With `animation_duration_ms` above 0, the boxes glide to their new places.

## Tuning

`tiling_drag_delay <milliseconds>` sets how long the pointer must rest before the move is made.
The default is 400. It works in the config and over IPC (`swaymsg tiling_drag_delay 600`), where
it applies from the next rest on; a reload puts back the config's value. It must be 1 or more.

The zones are constants at the top of `sway/input/seatop_move_tiling.c`:

| Constant | Value | Meaning |
|---|---|---|
| `DROP_LAYOUT_BORDER` | 0.1 | The outer band, as a fraction of the window |
| `DROP_SIDE` | 0.3 | The side zone, as a fraction of the window |

## What changed in the source

| File | Change |
|---|---|
| `sway/input/seatop_move_tiling.c` | The drag: targets from pending boxes, the rest timer, moves applied from the motion handler, the shadow, the zones |
| `sway/desktop/transaction.c` | One condition: no waiting while `server.live_tiling_drags` is above zero |
| `include/sway/server.h` | The field `live_tiling_drags` |
| `test/live-drag.sh` | The test below |

Targets are picked from the layout the windows are going to (`pending`), not from the scene,
whose boxes may be mid-animation. After each move the workspace is squashed, as the `move`
command does, so a drag over several targets leaves no nested splits behind.

## Test

`test/live-drag.sh [SCENARIO...]` runs the built sway headless, with a runtime directory of its
own, and drags real windows through a virtual pointer. It never touches the session it is run
from. With no argument it runs every scenario.

It needs `alacritty`, `jq`, and the click helper from rustop, built:

```sh
cargo build --release --example click --manifest-path ~/widgets/rustop/statusbar/Cargo.toml
```

`RUSTOP` names the rustop checkout if it is not `~/widgets/rustop`, and `SWAY` the binary if it
is not `build/sway/sway`. `ANIM_MS` sets `animation_duration_ms` (default 0). `SHOT_DIR`, if
set, gets one screenshot per scenario, taken while the button is down.

| Scenario | Checks |
|---|---|
| `live` | The window moves while the button is down, once, after a shadow 30% of the target's width |
| `corner` | Pointer events in the dragged window's own corner move nothing |
| `close` | Closing the target during the drag does not crash sway |
| `nowait` | With the other window frozen, the layout changes without a transaction timing out |
| `squash` | Dragging a redundant split container by its tab title does not crash sway |
| `tabout` | The band under a tab bar takes a window out of a tabbed workspace |
| `tabs` | Dragging a tab along the tab bar reorders the tabs |
| `zone` | The wait starts again when another zone is picked a few pixels away |
| `delay` | The default wait is 400 ms, and `tiling_drag_delay` changes it on a running sway |
| `quick` | Released on a target before the wait is over, the window drops there at once; released on itself, nothing moves |

`test/` is in `.gitignore`, so a new file there needs `git add -f`.

## Build, install, go back

```sh
meson setup build --prefix=/usr/local   # once
ninja -C build
sudo ninja -C build install
```

`/usr/local/bin` comes before `/usr/bin`, so this sway runs in place of a distribution package,
which can stay installed. To go back, `sudo ninja -C build uninstall` and log in again.

## Known limits

- After a move, coming back to within the rest threshold of that point can leave a shadow from
  elsewhere on screen until the delay has passed.
- Passing over a title bar and returning to a side already applied makes that same move once
  more.
- A shadow can linger for the length of the delay after its target closes under a resting pointer.
- Moving along the limit of an outer band can change the layout twice before it settles.
- Layout changes do not wait from a plain title-bar press, before the drag threshold is reached.
- A seat removed by a config reload in the middle of a drag is not handled, and leaves waiting
  switched off until sway restarts. Running out of memory at the start of a drag is not handled
  either.
- Floating windows over the tiled area are not targets.
- The dragged window takes a neighbour's size on every move, so its own split ratio is lost.
- Not tried: stacked layouts and Xwayland windows by test, a second output by test or by hand.
