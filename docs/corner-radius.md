# corner_radius reaches open windows

What this fork changes in the `corner_radius` command. The base is upstream `master` at
`15f4b26d` (0.6.2 plus two commits).

## Behaviour

| Command | Effect |
|---|---|
| `corner_radius N` | Every window, open or opened later, gets radius N. It is the same from the config and over IPC, whatever has focus. |
| `[criteria] corner_radius N`, or `for_window [criteria] corner_radius N` | Only the matching windows get radius N. The config's value and the other windows are left alone. |

A per-window radius lasts until the next `corner_radius` without criteria, or the next reload:
both set every window to one value.

The titlebar padding, which grows with the radius so that title bars look right, follows only
the value for all windows, not a per-window one.

## What was wrong upstream

`corner_radius N` reset the open windows only when the command ran with no window in context,
which is the case on a config load but not over IPC while a window has focus. `swaymsg
corner_radius 40` reported success and changed only windows opened afterwards. With criteria it
did the same, and also changed the value for new windows.

The change is in `sway/commands/corner_radius.c`. It tells the two cases apart by
`config->handler_context.node_overridden`, which sway sets when the node was chosen by criteria
or `for_window` and not by focus.

## Test

`test/corner-radius.sh` runs the built sway headless on a red background, with a runtime
directory of its own, and reads pixels in the windows' corners: a tiled window on each of two
workspaces and a floating one, after `corner_radius 20`, after `[app_id="AAAA"] corner_radius 4`,
and after `reload`. It needs `alacritty`, `jq`, `grim` and `swaybg`. `SWAY` names the binary if
it is not `build/sway/sway`.
