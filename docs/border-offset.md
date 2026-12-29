# The window's shape, moved, as its border

```
border_offset [inset] <x> <y>
border_offset none
border_offset_hover <opacity>
border_offset_hover none
```

In the config or over IPC, where it reaches every open window at once. The default of both
is `none`. From a shell, write `swaymsg -- border_offset 0 -3`: without the `--` swaymsg takes the
`-3` for an option.

The focused window has a copy of its own shape, rounded corners and all, behind it in the border's
colour, moved by `<x> <y>`. It needs no border: `border none` and `border pixel 0` have it too, and
[`border_inset`](border-inset.md) can be on or off. What shows is a crescent: full thickness along
a straight edge, thinning round the corners to nothing.

```
   ▁▂▃▄▄▄▄▄▄▄▄▄▄▄▄▄▄▃▂▁     border_offset 0 -3
  ╭────────────────────╮
  │       window       │
```

`<x>` and `<y>` are whole pixels from -64 to 64 and say where it shows: `0 -3` is 3 px above the
top edge, `0 3` below the bottom one, `-3 0` at the left, `3 3` at the right and the bottom. The
offset is the thickness; `0 0` shows nothing.

- **Outside**, the default, it is in the gap, over the window's own shadow. It takes no space in
  the layout, and is cut off by whatever covers the gap or by the screen's edge. A click on it
  goes to the gap. It is drawn where the gap would be, so with no gap on that side it lies over the
  neighbouring window if sway draws this one later, and shows there; under the neighbour, behind
  the bar or past the screen's edge it is not seen, and the window then has no mark of the focus. Inside a tabbed or stacked
  container, where sway leaves no gaps between the windows of a split, it is the same.
- **`inset`** draws the crescent on the same side but over the window's own edge. It needs no gap,
  and a click on it goes to the window.

With `border_inset disable` and a border that takes space, the shape outside is that of the window
and its border together; the one of `inset` is on the contents, inside the border.

## The window under the pointer

With `border_offset_hover <opacity>`, the window the pointer is over has the shape too when it does
not have the focus: the one a click would give the focus to. It is of the same kind, offset and
colour, and as opaque as `<opacity>` says, from 0 (nothing) to 1, multiplied with the colour's own
alpha. When the window gets the focus, it has the full one at once. Without a `border_offset` it
draws nothing. With `focus_follows_mouse yes` the window under the pointer has the focus, so it
never shows. One window has it at a time, whatever the number of seats.

```
border_offset 0 -3
border_offset_hover 0.5
```

## What it shares with the line, and what not

It replaces the ring and [`border_line`](border-line.md) while it is set. As for the line, the
colour is the `child_border` of `client.focused`, alpha and all, and `hide_edge_borders` and
`smart_borders` do not take it away. The ring and the line still need `border_inset` and a border of
1 px or more. `border_line_hover` still marks the window under the pointer, beside
`border_offset_hover` if both are set.

A window with a title bar (tabbed, stacked, `border normal`) has none, on any side, nor has a
fullscreen one.

## How it is drawn

As scene rects with a hole, like the ring: no buffer and no shader. Outside, a rect of the
window's size and corners lies under it, moved, with the window as its hole, so that nothing of it
shows through a see-through window. Inside, it is the ring's rect with another hole: the
contents moved the other way. Both holes reach past their rect, which scenefx allows.

A window never has the focus's shape and the hover's at once, so they are the same rect, whose
colour is as opaque as the one it is to show.

## Test

`test/border-offset.sh` runs the built sway headless with black terminals on blue and reads pixels
on both sides of the focused window's edges: each direction of both kinds, a rounded corner and its
seam, the line and the ring giving way and coming back, the colour's alpha, clicks, the line and the
shape under the pointer, `border none`, 0 px and `border_inset disable`, title bars, fullscreen, a see-through and a floating
window, commands that must be refused, a reload, and the shape set in the config.
