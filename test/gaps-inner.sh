#!/bin/sh
# Off-screen check of `gaps inner_horizontal` and `gaps inner_vertical`: test/gaps-inner.sh
# Runs the built sway headless on a blue background with four terminals in two columns of two rows
# and no borders, and compares the space between them, across and down, as sway reports it and as
# it is drawn. The config asks for 16 px across and 6 px down.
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

dir="$(mktemp -d "/run/user/$(id -u)/gaps-inner.XXXXXX")"
pids=""
trap 'for p in $pids; do kill "$p" 2>/dev/null || true; done' EXIT
mkdir -p "$dir/run" && chmod 700 "$dir/run"
: >"$dir/alacritty.toml"
# The click helper's coordinates are for 5120x1440.
cat >"$dir/config" <<CFG
xwayland disable
output HEADLESS-1 mode 5120x1440 pos 0 0
output * bg #0000ff solid_color
default_border none
gaps inner 16
gaps inner_vertical 6
workspace 9 gaps inner_vertical 3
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
sm() { swaymsg -- "$@" >/dev/null || no "refused: $*"; sleep 0.4; }
refused() { ! swaymsg -- "$@" >/dev/null 2>&1 || no "not refused: $*"; }
# open TITLE: a terminal, tiled into the focused container
open() {
  alacritty --config-file "$dir/alacritty.toml" --title "$1" -e sleep 600 >/dev/null 2>&1 &
  pids="$pids $!"
  sleep 1
}
# at TITLE: that window's left, top, right and bottom in $L $T $R $B
at() {
  set -- $(swaymsg -t get_tree | jq -r --arg n "$1" '.. | select(.pid? != null and .name == $n)
    | .rect | "\(.x) \(.y) \(.x + .width) \(.y + .height)"')
  L=$1 T=$2 R=$3 B=$4
}
is() { [ "$2" = "$3" ] || no "$1 is $2, not $3"; }
# blue X Y WxH: how many pixels of the background there
blue() {
  grim -g "$1,$2 $3" -t ppm - | tail -c $((${3%x*} * ${3#*x} * 3)) | od -An -v -tu1 -w3 | awk '$3 > 200' | wc -l
}
# grid WHAT ACROSS DOWN [LEFT/RIGHT TOP/BOTTOM]: the space between the columns and between the
# rows, and at the screen's edges, the same unless given
grid() {
  ex=${4:-$2} ey=${5:-$3}
  at AAAA; ar=$R ab=$B; is "$1: left edge" $L $ex; is "$1: top edge, left column" $T $ey
  at BBBB; bb=$B
  is "$1: between the columns, top row" $((L - ar)) $2
  is "$1: right edge, top row" $((5120 - R)) $ex; is "$1: top edge, right column" $T $ey
  at CCCC; cr=$R
  is "$1: between the rows, left column" $((T - ab)) $3
  is "$1: left edge, bottom row" $L $ex; is "$1: bottom edge" $((1440 - B)) $ey
  at DDDD
  is "$1: between the columns, bottom row" $((L - cr)) $2
  is "$1: between the rows, right column" $((T - bb)) $3
  is "$1: right edge, bottom row" $((5120 - R)) $ex
  is "$1: bottom edge, right column" $((1440 - B)) $ey
  is "$1: drawn between the columns" "$(blue $((ar - 20)) 300 60x1)" $2
  is "$1: drawn between the rows" "$(blue 1000 $((ab - 20)) 1x60)" $3
}

# AAAA | BBBB over CCCC | DDDD
open AAAA
open BBBB
sm '[title=AAAA] focus, splitv'
open CCCC
sm '[title=BBBB] focus, splitv'
open DDDD
grid "from the config" 16 6

sm gaps inner all set 16
grid "inner 16" 16 16
sm gaps inner_vertical all set 6
grid "inner_vertical 6" 16 6
sm gaps inner_horizontal all set 10
grid "inner_horizontal 10" 10 6
sm gaps inner_vertical all plus 4
grid "inner_vertical plus 4" 10 10
sm gaps inner_vertical current minus 20
grid "inner_vertical minus 20" 10 0
sm gaps inner_vertical all set 4
sm gaps inner all set 10
grid "inner 10 after a vertical 4" 10 10

# An outer gap takes away its own direction's inner gap, and no more.
sm gaps inner_horizontal all set 16
sm gaps inner_vertical all set 6
sm gaps outer all set -16
grid "outer -16" 16 6 0 0
sm gaps outer all set 0

sm reload
sleep 0.6
grid "after a reload" 16 6

# drag X1 Y1 X2 Y2: left press, ten moves, a short hold, release
drag() {
  CLICK_HOLD_MS=300 "$click" drag "$1" "$3" "$2" "$4"
  sleep 0.4
}
# size WHAT AAAA's-WIDTH AAAA's-HEIGHT
size() {
  at AAAA
  is "$1: AAAA's width" $((R - L)) $2
  is "$1: AAAA's height" $((B - T)) $3
}
# The row gap is y 717..722, the column gap x 2552..2567.
size "before the drags" 2536 711
drag 1000 720 1000 760
size "a drag between the rows" 2536 751
at BBBB
is "a drag between the left rows: BBBB's height" $((B - T)) 711
# The other direction's gap joins within its own width: 16 px across, and 6 px down.
drag 2542 760 2582 760
size "a drag 10 px beside the column gap" 2576 751
drag 2600 745 2560 765
size "a drag 12 px above the row gap" 2536 751

# A workspace with a vertical part of its own, and the horizontal one of the rest
sm workspace 9
open EEEE
sm splitv
open FFFF
at EEEE; eb=$B
is "workspace 9: left edge" $L 16
is "workspace 9: top edge" $T 3
at FFFF
is "workspace 9: between the rows" $((T - eb)) 3
is "workspace 9: bottom edge" $((1440 - B)) 3

refused gaps inner_diagonal 3
refused gaps inner_vertical
refused gaps inner_vertical x
refused gaps inner_diagonal all set 3
refused workspace 8 gaps inner_diagonal 3

if [ $failed = 0 ]; then echo PASS; rm -rf "$dir"; else echo "FAIL, log in $dir" >&2; fi
exit $failed
