# Which look settings apply at once over IPC

Checked on this fork by sending each command with `swaymsg` to a headless sway with a window
focused and windows open on two workspaces.

| Command | Reaches open windows at once |
|---|---|
| `gaps inner\|outer\|top\|... all set N` | Yes, every workspace. |
| `gaps inner N` (no `all set`) | No, by design: it is the default for workspaces made later. |
| `hide_edge_borders ...` | Yes. |
| `smart_corner_radius enable\|disable` | Yes. |
| `corner_radius N` | Yes, with the change in [corner-radius.md](corner-radius.md), once that branch is merged in. |
| `shadow_color`, `shadow_blur_radius` | Yes. |
| `shadows enable\|disable` | Yes, fixed here. Upstream it changed only the focused window. |
| `shadow_offset X Y` | Yes, fixed here. Upstream it showed only after something else redrew. |
| `blur enable\|disable` | Yes, fixed here: the same fault as `shadows`. |
| `default_border ...` | No, by design: it is the border for windows opened later. |
| `border pixel N` | The focused window only, by design. `[all] border pixel N` reaches every open window. |

## The fix to shadows and blur

`shadows` and `blur` took "a window is in context" to mean "set this window only". Over IPC the
focused window is always in context, so `swaymsg shadows enable` changed one window and left
the rest. They now set one window only when criteria or `for_window` chose it
(`config->handler_context.node_overridden`), and every window otherwise. A per-window value
lasts until the next command without criteria, or the next reload.

This changes one thing a config could rely on: a binding such as `bindsym $mod+s shadows
disable` used to act on the focused window and now acts on all. Write `[con_id=__focused__]
shadows disable` for the old meaning.

`shadow_offset` set the value and never re-arranged; it now does.

## Shadows are for floating windows

Tiled windows have no shadow here. Upstream gives them one when the workspace has gaps at the
screen's edges, where it falls on the window beside it.

## Test

`test/shadows.sh` runs the built sway headless on a red background and reads a pixel beside a
floating window on each of two workspaces: after `shadows enable`, for a window opened
afterwards, after `shadow_offset`, after `[title=AAAA] shadows disable`, for a tiled window, and after `reload`.
It needs `alacritty`, `jq`, `grim` and `swaybg`.
