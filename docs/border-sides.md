# Borders on some sides, that follow the corners

```
border_sides all|none|<top|bottom|left|right>...
client.hovered <border> <background> <text> [<indicator> [<child_border>]]
```

In the config or over IPC, where both reach every open window at once.

## `border_sides`

The sides a window's border is on: one or more of the four, or `all` (the default) or `none`. It is
for the whole of sway, tiled and floating windows alike. A side that is off takes no space.
`hide_edge_borders` and `smart_borders` still take sides away after it. A title bar is not a side:
`border normal` keeps it.

A window's border and its contents are two rounded boxes, and the border is what lies between them:

- The contents have the corner radius at every corner.
- The window's box has, at each corner, that radius plus the border's thickness where both sides
  that meet there have a border, and the radius alone where one or neither has.

So two sides that meet make a ring's corner, a corner with no border beside it is the contents'
own, and a border on one side thins to nothing round its corners:

```
  ▁▂▃▄▄▄▄▄▄▄▄▄▄▄▄▄▄▃▂▁     border_sides top
 ╭────────────────────╮
 │       window       │
```

The ring of [`border_inset`](border-inset.md) follows the same rule, with its hole in place of the
contents and a radius that shrinks instead of growing.

## `client.hovered`

The colour of the border of the window under the pointer when it does not have the focus: the one a
click would give the focus to. Only the last of the five colours is used, `<child_border>`; the
title bar keeps the colours of the window's own class, `client.unfocused` or
`client.focused_inactive`, so a tab that shows can still be told from the others. Until it is set,
and after a reload of a config without it, the border has its own class's colour too. An urgent
window keeps that of `client.urgent`. With `focus_follows_mouse yes` it shows only when the focus
moved without the pointer, as with a key. One window has it at a time, whatever the number of seats.

## An edge on top of the focused window

```
default_border pixel 3
border_sides top
client.focused          #4c7899 #285577 #ffffff #2e9ef4 #33ccff
client.focused_inactive #333333 #5f676a #ffffff #484e50 #00000000
client.unfocused        #333333 #222222 #888888 #292d2e #00000000
client.hovered          #333333 #222222 #888888 #292d2e #33ccff80
```

Every window gives up the 3 px, painted or not, so nothing changes its size with the focus. This
replaces the fork's earlier command for the same look, which drew the window's shape a second time,
moved a few pixels, in the gap: that one is gone, and so is the gap it needed.

## How it is drawn

The border is four scene rects, one for each side, as in sway: the bottom and the right one can
have the indicator's colour. Each is a part of the window's box with the contents as its hole. The
top and the bottom have the corners at their ends, the left and the right those that are left over.

A window's shadow is cast from what is painted of it. On a side whose border is fully see-through
it lies against the contents, so there is no band without a shadow between the two. The one shadow
of a floating tabbed or stacked container does not follow this; it lies against the whole
container. The blur is under the contents only.

## Test

`test/border-sides.sh` runs the built sway headless with black terminals on blue and reads pixels:
each side alone, two that meet and two that do not, all and none, every kind of corner, the space
the contents get, a floating window and one smaller than its border, the shadow, the inset ring, a
title bar, `hide_edge_borders`, the window under the pointer, commands that must be refused, and a
reload.
