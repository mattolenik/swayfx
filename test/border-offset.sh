#!/bin/sh
# Off-screen check of `border_offset`: test/border-offset.sh
# Runs the built sway headless on a blue background with two black terminals side by side, 16 px
# apart, and a 4 px green inset border, and reads the pixels on both sides of the focused window's
# edges.
# Needs alacritty, jq, grim, and from rustop, built: the click helper
# (statusbar/examples/click.rs).
set -eu
here="$(cd "$(dirname "$0")/.." && pwd)"
sway_bin="${SWAY:-$here/build/sway/sway}"
click="${RUSTOP:-$HOME/widgets/rustop}/target/release/examples/click"
[ -x "$sway_bin" ] || { echo "no sway at $sway_bin" >&2; exit 2; }
[ -x "$click" ] || { echo "no click helper at $click" >&2; exit 2; }
# Never fall through to the session this is run from.
unset WAYLAND_DISPLAY SWAYSOCK DISPLAY

dir="$(mktemp -d "/run/user/$(id -u)/border-offset.XXXXXX")"
pids=""
trap 'for p in $pids; do kill "$p" 2>/dev/null || true; done' EXIT
mkdir -p "$dir/run" && chmod 700 "$dir/run"
: >"$dir/alacritty.toml"
# The click helper's coordinates are for 5120x1440.
cat >"$dir/config" <<CFG
xwayland disable
output HEADLESS-1 mode 5120x1440 pos 0 0
output * bg #0000ff solid_color
default_border pixel 4
default_floating_border pixel 4
border_inset enable
gaps inner 16
client.focused #00ff00 #00ff00 #00ff00 #00ff00 #00ff00
client.focused_inactive #ff0000 #ff0000 #ff0000 #ff0000 #ff0000
client.unfocused #ff0000 #ff0000 #ff0000 #ff0000 #ff0000
exec sh -c 'printf "export XDG_RUNTIME_DIR=%s WAYLAND_DISPLAY=%s SWAYSOCK=%s\\n" "\$XDG_RUNTIME_DIR" "\$WAYLAND_DISPLAY" "\$SWAYSOCK" >$dir/env.tmp && mv $dir/env.tmp $dir/env'
CFG
start() {
  rm -f "$dir/env"
  XDG_RUNTIME_DIR="$dir/run" WLR_BACKENDS=headless WLR_HEADLESS_OUTPUTS=1 WLR_LIBINPUT_NO_DEVICES=1 \
    "$sway_bin" -c "$dir/config" >"$dir/log" 2>&1 &
  pids="$pids $!"
  i=0
  until [ -f "$dir/env" ]; do
    i=$((i + 1))
    [ $i -lt 100 ] || { echo "sway did not start, see $dir/log" >&2; exit 2; }
    sleep 0.05
  done
  . "$dir/env"
}
start

failed=0
no() { echo "  $*"; failed=1; }
# swaymsg would take -3 for an option of its own
sm() { swaymsg -- "$@" >/dev/null || no "refused: $*"; sleep 0.4; }
refused() { ! swaymsg -- "$@" >/dev/null 2>&1 || no "not refused: $*"; }
# px X Y: the pixel there, in $r $g $b
px() {
  set -- $(grim -g "$1,$2 1x1" -t ppm - | tail -c 3 | od -An -tu1)
  r=$1 g=$2 b=$3
}
# green WHAT X Y N: how green the pixel is, within 8, over black
green() {
  px "$2" "$3"
  d=$((g - $4))
  [ "${d#-}" -le 8 ] && [ "$r" -le 8 ] && [ "$b" -le 8 ] || no "$1 ($2,$3) is $r $g $b, not 0 $4 0"
}
dark() { px "$2" "$3"; [ "$g" -le 8 ] || no "$1 ($2,$3) is $r $g $b, not without green"; }
blue() {
  px "$2" "$3"
  [ "$b" -ge 247 ] && [ "$g" -le 8 ] && [ "$r" -le 8 ] || no "$1 ($2,$3) is $r $g $b, not the background"
}
# over WHAT X Y N: the shape, N of 255 opaque, over the background
over() {
  px "$2" "$3"
  d=$((g - $4)) e=$((b - 255 + $4))
  [ "${d#-}" -le 8 ] && [ "${e#-}" -le 8 ] && [ "$r" -le 8 ] \
    || no "$1 ($2,$3) is $r $g $b, not 0 $4 $((255 - $4))"
}
# at TITLE: that window's place in $X $Y $W $H, the middle of its width in $M, of its height in $V
at() {
  set -- $(swaymsg -t get_tree | jq -r --arg n "$1" '.. | select(.pid? != null and .name == $n) | .rect | "\(.x) \(.y) \(.width) \(.height)"')
  X=$1 Y=$2 W=$3 H=$4 M=$(($1 + $3 / 2)) V=$(($2 + $4 / 2))
}
focused() { swaymsg -t get_tree | jq -r '.. | select(.pid? != null and .focused) | .name'; }

term() { alacritty --config-file "$dir/alacritty.toml" -o 'colors.primary.background="#000000"' --title "$@" >/dev/null 2>&1 & pids="$pids $!"; sleep 1; }
# Both without a cursor, which is in the corner. AAAA writes down the mouse reports it gets.
term AAAA -e sh -c "stty raw -echo; printf '\033[?25l\033[?1000h\033[?1006h'; cat >$dir/mouse"
term BBBB -e sh -c "printf '\033[?25l'; sleep 600"

at AAAA
other=$M
at BBBB # has the focus
green "before: the ring" $((X + 1)) $V 255

sm border_offset 0 -3
green "up: the first row" $M $((Y - 1)) 255
green "up: the third row" $M $((Y - 3)) 255
blue "up: the fourth row" $M $((Y - 4))
green "up: the window's first row" $M $Y 0
green "up: no ring" $((X + 1)) $V 0
blue "up: nothing at the left" $((X - 1)) $V
blue "up: nothing at the right" $((X + W)) $V
blue "up: nothing below" $M $((Y + H))
blue "up: nothing on the other window" "$other" $((Y - 1))
sm border_offset 0 3
green "down: the first row" $M $((Y + H)) 255
green "down: the third row" $M $((Y + H + 2)) 255
blue "down: the fourth row" $M $((Y + H + 3))
blue "down: nothing above" $M $((Y - 1))
sm border_offset -3 0
green "left" $((X - 1)) $V 255
blue "left: nothing at the right" $((X + W)) $V
sm border_offset 3 3
green "right and down: right" $((X + W)) $V 255
green "right and down: below" $M $((Y + H)) 255

sm border_offset inset 0 -3
green "inset up: the first row" $M $Y 255
green "inset up: the third row" $M $((Y + 2)) 255
green "inset up: the fourth row" $M $((Y + 3)) 0
blue "inset up: nothing above" $M $((Y - 1))
green "inset up: no ring" $((X + 1)) $V 0
green "inset up: nothing at the bottom" $M $((Y + H - 1)) 0
sm border_offset inset 0 3
green "inset down: the last row" $M $((Y + H - 1)) 255
green "inset down: the fourth row" $M $((Y + H - 4)) 0
blue "inset down: nothing below" $M $((Y + H))
sm border_offset inset -3 0
green "inset left" $X $V 255
green "inset left: the fourth column" $((X + 3)) $V 0
sm border_offset inset 3 3
green "inset right and down: right" $((X + W - 1)) $V 255
green "inset right and down: below" $M $((Y + H - 1)) 255

# Rounded: it follows the corner, and no background shows between it and the window.
sm '[all] corner_radius 24'
sm border_offset 0 -3
blue "rounded: outside the shape" $((X + 3)) $((Y + 3))
green "rounded: the shape in the corner" $((X + 7)) $((Y + 5)) 255
# The window's own edge is in X + 8: the shape shows through what is left of that pixel.
px $((X + 8)) $((Y + 5))
[ "$g" -ge 90 ] || no "rounded: the shape at the window's curve is $r $g $b, not green"
for i in 8 9 10 11 12 13 14; do
  px $((X + i)) $((Y + 5))
  [ "$b" -le 60 ] || no "rounded: background in the seam ($((X + i)),$((Y + 5))): $r $g $b"
done
blue "rounded: nothing at the side" $((X - 1)) $((Y + 40))
sm border_offset inset 0 -3
blue "rounded, inset: outside the window" $((X + 3)) $((Y + 3))
green "rounded, inset: the top" $M $Y 255
sm '[all] corner_radius 0'

# In place of the line, and then the line and the ring again
sm border_offset 0 -3
sm border_line top linear 0 1 1 1
green "with border_line: the shape" $M $((Y - 1)) 255
green "with border_line: no line" $M $((Y + 1)) 0
sm border_offset none
green "none: the line" $M $((Y + 1)) 255
blue "none: no shape" $M $((Y - 1))
sm border_line none
green "none: the ring" $((X + 1)) $V 255

# Over the window's own shadow
sm border_offset 0 -3
sm shadows enable
green "over the shadow" $M $((Y - 1)) 255
sm shadows disable

sm client.focused '#00ff00' '#00ff00' '#00ff00' '#00ff00' '#00ff0080'
px $M $((Y - 1))
[ "$g" -ge 120 ] && [ "$g" -le 136 ] || no "half see-through: $r $g $b, not half green"
sm client.focused '#00ff00' '#00ff00' '#00ff00' '#00ff00' '#00ff00'
green "opaque again" $M $((Y - 1)) 255

sm '[title=AAAA] focus'
blue "BBBB no longer focused" $M $((Y - 1))
at AAAA
green "AAAA focused" $M $((Y - 1)) 255
: >"$dir/mouse"
"$click" $M $((Y - 2))
sleep 0.3
[ ! -s "$dir/mouse" ] || no "a click on the shape reached the window"
# Through it to the gap: at the top that is the workspace, as without the shape; between two
# windows it is a divider, which leaves the focus alone.
[ -z "$(focused)" ] || no "a click on the shape at the top went to '$(focused)', not the workspace"
sm '[title=AAAA] focus'
sm border_offset 3 0
green "in the gap between the windows" $((X + W + 1)) $V 255
"$click" $((X + W + 1)) $V
sleep 0.3
[ ! -s "$dir/mouse" ] || no "a click on the shape between the windows reached the window"
[ "$(focused)" = AAAA ] || no "a click on the shape between the windows moved the focus to '$(focused)'"
sm border_offset inset 0 -3
"$click" $M $((Y + 1))
sleep 0.3
[ -s "$dir/mouse" ] || no "a click on the inset shape did not reach the window under it"
sm border_offset 0 -3

# The window under the pointer keeps its line. The drag leaves the pointer on BBBB.
at BBBB
other=$M
at AAAA
sm border_line_hover top linear 0 1 1 1
"$click" drag $M "$other" 700 700
sleep 0.4
green "border_line_hover: the other window's line" "$other" $((Y + 1)) 255
green "border_line_hover: the focused window's shape" $M $((Y - 1)) 255
sm border_line_hover none

# border_offset_hover: the shape on the window under the pointer too, BBBB, as opaque as it says.
blue "hover: none without the command" "$other" $((Y - 1))
sm border_offset_hover 0.5
over "hover: the first row" "$other" $((Y - 1)) 128
over "hover: the third row" "$other" $((Y - 3)) 128
blue "hover: the fourth row" "$other" $((Y - 4))
green "hover: the focused window's first row" $M $((Y - 1)) 255
green "hover: the focused window's third row" $M $((Y - 3)) 255
sm border_offset_hover 1
green "hover 1" "$other" $((Y - 1)) 255
sm border_offset_hover 0
blue "hover 0" "$other" $((Y - 1))
green "hover 0: the focused window's" $M $((Y - 1)) 255
sm border_offset_hover 0.5
sm '[title=BBBB] border none'
over "hover: border none" "$other" $((Y - 1)) 128
sm '[title=BBBB] border pixel 4'
sm border_offset inset 0 -3
green "hover, inset: the first row" "$other" $Y 128
green "hover, inset: the fourth row" "$other" $((Y + 3)) 0
green "hover, inset: the focused window's" $M $Y 255
sm border_offset 0 -3
sm client.focused '#00ff00' '#00ff00' '#00ff00' '#00ff00' '#00ff0080'
over "hover: of a half see-through colour" "$other" $((Y - 1)) 64
over "hover: the focused window's, half see-through" $M $((Y - 1)) 128
sm client.focused '#00ff00' '#00ff00' '#00ff00' '#00ff00' '#00ff00'
sm border_offset none
blue "hover without border_offset" "$other" $((Y - 1))
green "hover without border_offset: nothing in the window" "$other" $((Y + 1)) 0
blue "hover without border_offset: the focused window" $M $((Y - 1))
sm border_offset 0 -3

# The focus comes to the window under the pointer, and goes
sm focus right
green "hover: focused from the keyboard" "$other" $((Y - 1)) 255
blue "hover: none on the window the focus left" $M $((Y - 1))
sm focus left
over "hover: half again, the focus gone" "$other" $((Y - 1)) 128
green "hover: the focus is back" $M $((Y - 1)) 255
"$click" "$other" 700
sleep 0.4
[ "$(focused)" = BBBB ] || no "a click on the hovered window left the focus on '$(focused)'"
green "hover: clicked" "$other" $((Y - 1)) 255
blue "hover: clicked, none on the window left" $M $((Y - 1))
sm '[title=AAAA] focus'
over "hover: before the gap" "$other" $((Y - 1)) 128
"$click" drag $M $((X + W + 8)) 700 700
sleep 0.4
[ "$(focused)" = AAAA ] || no "the drag into the gap moved the focus to '$(focused)'"
blue "hover: the pointer in the gap" "$other" $((Y - 1))
green "hover: the pointer in the gap, the focused window" $M $((Y - 1)) 255

# The window under the pointer goes fullscreen, and closes
"$click" drag $M "$other" 700 700
sleep 0.4
over "hover: before fullscreen" "$other" $((Y - 1)) 128
sm '[title=BBBB] fullscreen enable'
for y in 0 1 2 $((Y - 1)); do
  dark "hover: fullscreen" "$other" $y
  dark "hover: fullscreen, over the other window" $M $y
done
sm '[title=BBBB] fullscreen disable'
sm '[title=AAAA] focus'
over "hover: after fullscreen" "$other" $((Y - 1)) 128
# Floating, so that what it might leave behind would show over AAAA
sm '[title=BBBB] floating enable'
sm '[title=BBBB] resize set 800 600'
sm "[title=BBBB] move absolute position $((other - 400)) 300"
sm '[title=AAAA] focus'
green "hover: floating" "$other" 299 128
sm '[title=BBBB] kill'
dark "hover: killed" "$other" 299
at AAAA
green "hover: killed, the other window" $M $((Y - 1)) 255
blue "hover: killed, the other window's fourth row" $M $((Y - 4))
term BBBB -e sh -c "printf '\033[?25l'; sleep 600"
sm '[title=AAAA] focus'
at AAAA
"$click" drag $M "$other" 700 700
sleep 0.4
over "hover: a new window" "$other" $((Y - 1)) 128
sm border_offset_hover none
blue "hover: none" "$other" $((Y - 1))
green "hover: none, the focused window's" $M $((Y - 1)) 255

sm hide_edge_borders both
green "hide_edge_borders" $M $((Y - 1)) 255
sm hide_edge_borders none
for border in 'pixel 0' none; do
  sm "[title=AAAA] border $border"
  green "border $border" $M $((Y - 1)) 255
  green "border $border: the third row" $M $((Y - 3)) 255
  blue "border $border: the fourth row" $M $((Y - 4))
done
sm '[title=AAAA] border normal'
dark "border normal" $M $((Y - 1))
sm '[title=AAAA] border pixel 4'
# With sway's ordinary border, it is the shape of the window and that border together.
sm border_inset disable
green "border_inset disable" $M $((Y - 1)) 255
green "border_inset disable: the third row" $M $((Y - 3)) 255
blue "border_inset disable: the fourth row" $M $((Y - 4))
sm '[all] corner_radius 24'
blue "border_inset disable, rounded: outside the shape" $((X + 5)) $((Y + 5))
for i in 9 10 11 12 13 14 15; do
  px $((X + i)) $((Y + 5))
  [ "$b" -le 60 ] || no "border_inset disable, rounded: background in the seam ($((X + i)),$((Y + 5))): $r $g $b"
done
sm '[all] corner_radius 0'
sm border_offset none
blue "border_inset disable, none: no shape" $M $((Y - 1))
green "border_inset disable, none: the border at the top" $M $((Y + 1)) 255
green "border_inset disable, none: the border at the left" $((X + 1)) $V 255
sm border_offset 0 -3
sm border_inset enable
sm '[title=AAAA] fullscreen enable'
dark "fullscreen" $M $((Y - 1))
dark "fullscreen: the top row" 2560 0
sm '[title=AAAA] fullscreen disable'
green "after all of them" $M $((Y - 1)) 255
# A title bar shows the focus itself. At the bottom, away from it:
for kind in '' 'inset '; do
  sm "border_offset ${kind}0 3"
  sm layout tabbed
  at AAAA
  dark "tabbed, ${kind:-outside }0 3: below" $M $((Y + H + 1))
  dark "tabbed, ${kind:-outside }0 3: the last row" $M $((Y + H - 1))
  sm layout splith
done
at AAAA
sm border_offset 0 -3

sm '[title=AAAA] opacity 0.5'
# half see-through black over the blue background
through() {
  dark "$@"
  [ "$b" -ge 120 ] && [ "$b" -le 136 ] || no "$1 ($2,$3) is $r $g $b, not half the background"
}
through "see-through: the middle" $M $((Y + 200))
through "see-through: the left column" $X $((Y + 200))
through "see-through: the first row" $M $Y
sm '[title=AAAA] opacity 1'
sm gaps inner all set 0
swaymsg -t get_version >/dev/null 2>&1 || no "sway is gone without a gap"
at AAAA
dark "no gap" $M 1
sm gaps inner all set 16
at AAAA
for kind in '' 'inset '; do
  sm "border_offset ${kind}0 0"
  blue "${kind}0 0: nothing above" $M $((Y - 1))
  green "${kind}0 0: no ring" $((X + 1)) $V 0
  green "${kind}0 0: nothing in the window" $M $((Y + 1)) 0
done
sm border_offset 0 -3
sm '[title=AAAA] floating enable'
sm '[title=AAAA] resize set 800 600'
sm '[title=AAAA] move absolute position 300 300'
green "floating" 700 299 255
dark "floating: nothing where it was" $M $((Y - 1))
sm '[title=AAAA] floating disable'
sm '[title=AAAA] focus'
at AAAA

refused border_offset
refused border_offset 1
refused border_offset 1 x
refused border_offset 1.5 0
refused border_offset 0 65
refused border_offset -65 0
refused border_offset inset
refused border_offset inset 1
refused border_offset outset 0 3
refused border_offset 1 2 3
refused border_offset none 1
refused border_offset_hover
refused border_offset_hover x
refused border_offset_hover 1.5
refused border_offset_hover -0.1
refused border_offset_hover 0.5 1
refused border_offset_hover none 1
green "still the shape, after what was refused" $M $((Y - 1)) 255

# The config has none, so a reload takes it away; one that has it shows it from the start.
sm border_offset_hover 0.5
at BBBB
other=$M
at AAAA
"$click" drag $M "$other" 700 700
sleep 0.4
over "before the reload: the hovered window" "$other" $((Y - 1)) 128
sm reload
green "reload: the ring" $((X + 1)) $V 255
blue "reload: no shape" $M $((Y - 1))
sm border_offset 0 -3
green "reload, border_offset again" $M $((Y - 1)) 255
blue "reload: no border_offset_hover" "$other" $((Y - 1))
swaymsg exit >/dev/null 2>&1 || true
echo 'border_offset 0 -3' >>"$dir/config"
start
term CCCC -e sh -c "printf '\033[?25l'; sleep 600"
at CCCC
green "from the config" $M $((Y - 1)) 255
green "from the config: no ring" $((X + 1)) $V 0

if [ $failed = 0 ]; then echo PASS; rm -rf "$dir"; else echo "FAIL, log in $dir" >&2; fi
exit $failed
