# Inset borders

`border_inset enable|disable` (default `disable`), in the config or over IPC. It reaches every open
window at once.

With it enabled a border is drawn inward, over the edges of the window's contents, and only on the
focused window. It has the thickness that `border pixel N` or `default_border` gives, the
`child_border` colour of `client.focused` (alpha works), and follows `corner_radius`.

## What differs from a normal border

- **No space.** The contents fill the whole container, so nothing resizes when the focus moves.
  `container_get_border_space()` is 0 then, and everything that lays out, resizes or hit-tests
  windows asks it instead of reading `border_thickness`.
- **No other colours.** `client.unfocused`, `client.focused_inactive`, `client.urgent` and the split
  indicator colour are not used for it. Title bars still use theirs.
- **Clicks pass through** to the window. So the border cannot be dragged to resize; gaps can (see
  [dividers](dividers.md)).
- **A launcher or a bar's menu that takes the keyboard takes the border away** until it closes.
  This goes for normal borders too, which then have the `client.focused_inactive` colours; upstream
  the window kept the focused ones.
- [`border_sides`](border-sides.md) and `hide_edge_borders` leave the ring open at the sides they
  take away, and round the corner it thins to nothing there. In a tabbed or stacked container, and
  with `border normal`, it is open at the top, where the title bar is. At a corner that
  `border_sides` leaves without a border the ring leaves a faint trace, as the smoothed edges of
  the ring and its hole do not cancel; the ordinary border does not.

[`border_line`](border-line.md) draws a line along one edge in place of the ring, fading along
its length.

It is one scene rect per window with its middle clipped out, above the view and the dimming, below
popups.

## Test

`test/border-inset.sh` runs the built sway headless and reads pixels at the windows' edges: which
window has the border and how thick it is, rounded corners, tabbed, `border normal`, floating and
fullscreen windows, a click through the border, a launcher taking the focus and giving it back, and the way back to normal borders.
