#!/bin/sh
# Off-screen check of `border_line`: test/border-line.sh
# Runs the built sway headless with two black terminals side by side, each 2560 wide, and a 4 px
# green inset border, and reads how green the pixels along the focused window's edges are: 255
# times the line's opacity there.
# Needs alacritty, jq, grim, and from rustop, built: the click helper
# (statusbar/examples/click.rs).
set -eu
here="$(cd "$(dirname "$0")/.." && pwd)"
sway_bin="${SWAY:-$here/build/sway/sway}"
click="${RUSTOP:-$HOME/widgets/rustop}/statusbar/target/release/examples/click"
[ -x "$sway_bin" ] || { echo "no sway at $sway_bin" >&2; exit 2; }
[ -x "$click" ] || { echo "no click helper at $click" >&2; exit 2; }
# Never fall through to the session this is run from.
unset WAYLAND_DISPLAY SWAYSOCK DISPLAY

dir="$(mktemp -d "/run/user/$(id -u)/border-line.XXXXXX")"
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
client.focused #00ff00 #00ff00 #00ff00 #00ff00 #00ff00
client.focused_inactive #ff0000 #ff0000 #ff0000 #ff0000 #ff0000
client.unfocused #ff0000 #ff0000 #ff0000 #ff0000 #ff0000
exec sh -c 'printf "export XDG_RUNTIME_DIR=%s WAYLAND_DISPLAY=%s SWAYSOCK=%s\\n" "\$XDG_RUNTIME_DIR" "\$WAYLAND_DISPLAY" "\$SWAYSOCK" >$dir/env.tmp && mv $dir/env.tmp $dir/env'
CFG
XDG_RUNTIME_DIR="$dir/run" WLR_BACKENDS=headless WLR_HEADLESS_OUTPUTS=1 WLR_LIBINPUT_NO_DEVICES=1 \
  "$sway_bin" -c "$dir/config" >"$dir/log" 2>&1 &
pids="$!"
i=0
until [ -f "$dir/env" ]; do
  i=$((i + 1))
  [ $i -lt 100 ] || { echo "sway did not start, see $dir/log" >&2; exit 2; }
  sleep 0.05
done
. "$dir/env"

failed=0
no() { echo "  $*"; failed=1; }
sm() { swaymsg "$@" >/dev/null || no "refused: $*"; sleep 0.4; }
refused() { ! swaymsg "$@" >/dev/null 2>&1 || no "not refused: $*"; }
# px X Y: the pixel there, in $r $g $b
px() {
  set -- $(grim -g "$1,$2 1x1" -t ppm - | tail -c 3 | od -An -tu1)
  r=$1 g=$2 b=$3
}
# green WHAT X Y N: how green the pixel is, within 8; nothing else is in it
green() {
  px "$2" "$3"
  d=$((g - $4))
  [ "${d#-}" -le 8 ] && [ "$r" -le 8 ] && [ "$b" -le 8 ] || no "$1 ($2,$3) is $r $g $b, not 0 $4 0"
}

term() { alacritty --config-file "$dir/alacritty.toml" -o 'colors.primary.background="#000000"' --title "$@" >/dev/null 2>&1 & }
# AAAA writes down the mouse reports it gets.
term AAAA -e sh -c "stty raw -echo; printf '\033[?1000h\033[?1006h'; cat >$dir/mouse"
pids="$pids $!"
sleep 1
term BBBB -e sleep 600
pids="$pids $!"
sleep 1

# BBBB has the focus, from x 2560 on: position p of its top edge is at 2560 + 2560 p.
green "the ring, before: left" 2561 700 255
# Straight between the points: half way up at 0.3.
sm border_line top linear 0.1 0 0.5 1 0.9 0
green "linear: before the first point" 2688 1 0
green "linear: 0.2" 3072 1 64
green "linear: 0.3" 3328 1 128
green "linear: the middle" 3840 1 255
green "linear: 0.7" 4352 1 128
green "linear: after the last point" 4992 1 0
green "no ring: left" 2561 700 0
green "no ring: right" 5118 700 0
green "no ring: bottom" 3840 1438 0
green "the other window has no line" 1280 1 0
green "4 px: the fourth row" 3840 3 255
green "4 px: the fifth row" 3840 4 0
# 3t² − 2t³: 0.156 at a quarter of the way
sm border_line top smooth 0.1 0 0.5 1 0.9 0
green "smooth: 0.2" 3072 1 40
green "smooth: 0.3" 3328 1 128
green "smooth: the middle" 3840 1 255
# Half a normal curve, 3σ wide: 0.069 at a quarter of the way, 0.317 at half
sm border_line top gaussian 0.1 0 0.5 1 0.9 0
green "gaussian: 0.2" 3072 1 18
green "gaussian: 0.3" 3328 1 81
green "gaussian: the middle" 3840 1 255
green "gaussian: 0.7" 4352 1 81
# A flat top
sm border_line top gaussian 0.1 0 0.4 1 0.6 1 0.9 0
green "flat top: 0.05" 2688 1 0
green "flat top: 0.25" 3200 1 81
green "flat top: 0.45" 3712 1 255
green "flat top: 0.55" 3968 1 255
green "flat top: 0.75" 4480 1 81

sm '[title=AAAA] focus'
green "AAAA focused" 1280 1 255
green "BBBB no longer focused" 3840 1 0
: >"$dir/mouse"
"$click" 1280 1
sleep 0.3
[ -s "$dir/mouse" ] || no "a click on the line did not reach the window under it"

# It is the only mark of the focus: the screen's edge does not take it away.
sm hide_edge_borders both
green "hide_edge_borders" 1280 1 255
sm hide_edge_borders none
sm '[title=AAAA] border pixel 2'
green "2 px: second row" 1280 1 255
green "2 px: third row" 1280 2 0
sm '[title=AAAA] border pixel 0'
green "0 px" 1280 0 0
sm '[title=AAAA] border none'
green "border none" 1280 0 0
sm '[title=AAAA] border pixel 4'
sm '[title=AAAA] fullscreen enable'
green "fullscreen" 1280 1 0
sm '[title=AAAA] fullscreen disable'

# Stretched smoothly, whatever the output's scale_filter: on a ramp of a level every 2 px, 40 px
# in a row hold some 20 shades of green, not the 4 or 5 of the buffer's pixels shown as blocks.
sm border_line top linear 0.4 0 0.6 1
shades="$(grim -g "1200,1 40x1" -t ppm - | tail -c 120 | od -An -v -tu1 -w3 | awk '{print $2}' | sort -u | wc -l)"
[ "$shades" -ge 12 ] || no "the ramp has $shades shades in 40 px: the line is drawn in blocks"

# The other edges; left and right run from the top down. AAAA is 2560 by 1440 at 0,0.
sm border_line bottom linear 0 0 1 1
green "bottom: 0.25" 640 1438 64
green "bottom: 0.75" 1920 1438 191
green "bottom: nothing at the top" 1280 1 0
sm border_line left linear 0 0 1 1
green "left: 0.25" 1 360 64
green "left: 0.75" 1 1080 191
green "left: the fifth column" 4 1080 0
sm border_line right linear 0 0 1 1
green "right: 0.25" 2558 360 64
green "right: 0.75" 2558 1080 191

# The colour is client.focused's, alpha and all.
sm client.focused '#00ff00' '#00ff00' '#00ff00' '#00ff00' '#00ff0080'
sm border_line top linear 0 1 1 1
green "half see-through" 1280 1 128
sm client.focused '#00ff00' '#00ff00' '#00ff00' '#00ff00' '#00ff00'
green "opaque again" 1280 1 255

# Rounded: the line runs between the corners, not over them. The window is at 16,16.
sm gaps inner all set 16
sm '[all] corner_radius 24'
px 17 17
[ "$b" -ge 247 ] && [ "$g" -le 8 ] || no "rounded: the corner (17,17) is $r $g $b, not the background"
green "rounded: in the window, before the line" 36 17 0
green "rounded: the line's start" 42 17 255
sm '[all] corner_radius 0'
sm gaps inner all set 0

# border_line_hover: a line of its own on the window under the pointer, unless that has the focus.
# AAAA has it, with a line that is opaque all along, and the pointer is on AAAA.
sm border_line_hover top linear 0.25 0 0.5 0.5 0.75 0
green "hover: not on the window the pointer is not on" 3840 1 0
# The helper has no bare move: a drag from AAAA that is let go over BBBB leaves the pointer there.
"$click" drag 1280 3840 700 700
sleep 0.4
green "hover: the middle, half see-through" 3840 1 128
green "hover: 0.375" 3520 1 64
green "hover: before its first point" 3072 1 0
green "hover: the focused window keeps its own line" 256 1 255
"$click" 3840 700
sleep 0.4
green "hover: clicked, the focus's line instead" 3072 1 255
green "hover: none where the pointer was" 1280 1 0
"$click" drag 3840 1280 700 700
sleep 0.4
green "hover: back on AAAA" 1280 1 128
sm border_line_hover none
green "hover: none" 1280 1 0
refused border_line_hover top wavy 0 1
sm '[title=AAAA] focus'

refused border_line
refused border_line top
refused border_line top linear
refused border_line top wavy 0 1
refused border_line diagonal linear 0 1
refused border_line top linear 0 1 0.5
refused border_line top linear 0.5 1 0.2 0
refused border_line top linear 0 2
refused border_line top linear -0.1 1
refused border_line top linear 0 x
refused border_line none 1
green "still the line, after what was refused" 1280 1 255

# In the config, and a reload takes what the config has.
sm reload
green "reload, no line in the config: the ring" 1 700 255
echo 'border_line left linear 0 1 1 1' >>"$dir/config"
sm reload
green "from the config: left" 1 700 255
green "from the config: no ring at the right" 2558 700 0

sm border_line none
green "none: the ring, left" 1 700 255
green "none: the ring, top" 1280 1 255
# Without inset borders there is no line: sway's own borders, outside the contents.
sm border_line top linear 0 1 1 1
sm border_inset disable
got="$(swaymsg -t get_tree | jq -r '.. | select(.pid? != null and .name == "AAAA") | .window_rect.width')"
[ "$got" = 2552 ] || no "not inset: AAAA's contents are $got wide, not 2552"
green "not inset: the border, left" 1 700 255

# The window under the pointer closes: sway goes on, and the next move finds another.
sm border_inset enable
sm border_line_hover top linear 0 1 1 1
"$click" drag 1280 3840 700 700
sleep 0.4
green "hover, before it closes" 3840 1 255
sm '[title=BBBB] kill'
"$click" 2560 700
sleep 0.4
swaymsg -t get_version >/dev/null 2>&1 || no "sway is gone after the window under the pointer closed"
green "AAAA, alone and focused" 2560 1 255

if [ $failed = 0 ]; then echo PASS; rm -rf "$dir"; else echo "FAIL, log in $dir" >&2; fi
exit $failed
