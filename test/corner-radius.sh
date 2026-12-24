#!/bin/sh
# Off-screen check that corner_radius reaches open windows: test/corner-radius.sh
# Runs the built sway headless on a red background, with a tiled window on each of two
# workspaces and a floating one on a third, each alone on its workspace so that the background
# is what shows behind its corners, and reads pixels in the windows' top-left corners.
# Needs alacritty, jq, grim and swaybg.
set -eu
here="$(cd "$(dirname "$0")/.." && pwd)"
sway_bin="${SWAY:-$here/build/sway/sway}"
[ -x "$sway_bin" ] || { echo "no sway at $sway_bin" >&2; exit 2; }
# Never fall through to the session this is run from.
unset WAYLAND_DISPLAY SWAYSOCK DISPLAY

dir="$(mktemp -d "/run/user/$(id -u)/corner-radius.XXXXXX")"
pids=""
trap 'for p in $pids; do kill "$p" 2>/dev/null || true; done' EXIT
mkdir -p "$dir/run" && chmod 700 "$dir/run"
cat >"$dir/config" <<EOF
xwayland disable
output HEADLESS-1 mode 1600x900 pos 0 0
output * bg #ff0000 solid_color
default_border none
default_floating_border none
corner_radius 0
for_window [app_id="FFFF"] floating enable
exec sh -c 'printf "export XDG_RUNTIME_DIR=%s WAYLAND_DISPLAY=%s SWAYSOCK=%s\\n" "\$XDG_RUNTIME_DIR" "\$WAYLAND_DISPLAY" "\$SWAYSOCK" >$dir/env.tmp && mv $dir/env.tmp $dir/env'
EOF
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

# open WORKSPACE APP_ID
open() {
  swaymsg "workspace $1" >/dev/null
  alacritty --class "$2" -e sleep 600 >/dev/null 2>&1 &
  pids="$pids $!"
  sleep 1
}
# The radius of a window as its corner shows it: 0 (square), small (about 4) or large (14 up).
# The red background shows through a rounded corner: at the corner pixel itself for any radius
# from 4, and 4 px in only for a large one.
red() {
  set -- $(grim -g "$1,$2 1x1" -t ppm - | tail -c 3 | od -An -tu1)
  [ "$1" -gt 200 ] && [ "$2" -lt 60 ] && [ "$3" -lt 60 ]
}
radius() {
  swaymsg "[app_id=\"$1\"] focus" >/dev/null
  sleep 0.3
  set -- $(swaymsg -t get_tree | jq -r --arg a "$1" '.. | select(.app_id? == $a) | "\(.rect.x) \(.rect.y)"')
  if red $(($1 + 4)) $(($2 + 4)); then
    echo large
  elif red "$1" "$2"; then
    echo small
  else
    echo 0
  fi
}
failed=0
# expect WHEN APP_ID RADIUS ...
expect() {
  when="$1"
  shift
  while [ $# -gt 0 ]; do
    got="$(radius "$1")"
    [ "$got" = "$2" ] || { echo "  $when: $1 has radius $got, not $2"; failed=1; }
    shift 2
  done
}

open 1 AAAA
open 2 BBBB
open 3 FFFF
expect "at the start" AAAA 0 BBBB 0 FFFF 0

# Without criteria, while a window has focus: every open window, and new ones.
swaymsg '[app_id="AAAA"] focus' >/dev/null
swaymsg corner_radius 20 >/dev/null
open 4 NNNN
expect "after corner_radius 20" AAAA large BBBB large FFFF large NNNN large

# With criteria: that window only.
swaymsg '[app_id="AAAA"] corner_radius 4' >/dev/null
open 5 MMMM
expect "after [app_id=AAAA] corner_radius 4" AAAA small BBBB large FFFF large NNNN large MMMM large

# A reload puts every window back to the config's value.
swaymsg reload >/dev/null
sleep 1
expect "after reload" AAAA 0 BBBB 0 FFFF 0 NNNN 0 MMMM 0

if [ $failed = 0 ]; then echo "PASS corner-radius"; rm -rf "$dir"; else echo "FAIL corner-radius"; echo "log kept in $dir" >&2; fi
exit $failed
