# A line in place of the inset border

```
border_line <top|bottom|left|right> <linear|smooth|gaussian> <position> <opacity> [<position> <opacity>]...
border_line none
```

In the config or over IPC, where it reaches every open window at once. The default is `none`.

With [`border_inset enable`](border-inset.md), the focused window has a line along one edge in
place of the ring, and how opaque the line is changes along its length. Like the ring it takes no
space, lets clicks through, is as thick as `border pixel N` says, and has the `child_border` colour
of `client.focused`, whose alpha multiplies. Without `border_inset` it does nothing.

```
border_line top gaussian 0.1 0 0.4 1 0.6 1 0.9 0
```

is a line at the top that is opaque in the middle fifth and has faded to nothing a tenth of the
width from either side:

```
1 |        ______
  |      /        \
0 |_____/          \_____
   0  .1   .4  .6   .9  1
```

## The control points

Each is a position along the edge and the opacity there, both from 0 to 1. Positions run from the
left, or from the top for `left` and `right`, and must not descend; two at the same position make
a step. There are 32 at most. Before the first point and after the last the line has that point's
opacity.

Between two points the opacity follows

- `linear`: a straight ramp;
- `smooth`: the cubic 3t² − 2t³, level at both points;
- `gaussian`: half a normal curve, with its peak at the more opaque of the two points and cut off
  at 3σ at the other. Three points, `0.1 0 0.5 1 0.9 0`, give a whole bell.

## What differs from the ring

- **Rounded corners.** The line runs along the straight part of the edge, between the corners, and
  the positions are fractions of that part.
- **`hide_edge_borders` and `smart_borders` do not take it away**: it is the only mark of the
  focus.
- **A line at the top is not drawn where a title bar is**: in a tabbed or stacked container, and
  with `border normal`. The title bar shows the focus there.
- One line, on one edge.

It is one scene buffer per window beside the ring. All of them share a 256×1 buffer that holds the
curve in the border's colour (`sway/border_line.c`), made again when the curve or the colour
changes, and stretched to the edge's length with a linear filter, whatever the output's
`scale_filter` is. So nothing is drawn again on a resize, and another curve is a matter of
`border_line_alpha()`.

## Test

`test/border-line.sh` runs the built sway headless with black terminals and reads how green the
pixels along the focused window's edges are: each curve at several positions, no ring and no line
on the other window, the thickness, every edge and its direction, the colour's alpha, rounded
corners, a click through the line, `hide_edge_borders`, fullscreen, commands that must be refused,
and the way back to the ring.
