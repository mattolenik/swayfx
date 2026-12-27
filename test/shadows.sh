#!/bin/sh
# Off-screen check that the shadow commands reach open windows: test/shadows.sh
# Runs the built sway headless on a red background with 16 px gaps, a floating window on each of
# two workspaces, and reads a pixel 6 px left of each window: pure red means no shadow.
# Needs alacritty, jq, grim and swaybg.
set -eu
here="$(cd "$(dirname "$0")/.." && pwd)"
sway_bin="${SWAY:-$here/build/sway/sway}"
[ -x "$sway_bin" ] || { echo "no sway at $sway_bin" >&2; exit 2; }
# Never fall through to the session this is run from.
unset WAYLAND_DISPLAY SWAYSOCK DISPLAY

dir="$(mktemp -d "/run/user/$(id -u)/shadows.XXXXXX")"
pids=""
trap 'for p in $pids; do kill "$p" 2>/dev/null || true; done' EXIT
mkdir -p "$dir/run" && chmod 700 "$dir/run"
cat >"$dir/config" <<CFG
xwayland disable
output HEADLESS-1 mode 1600x900 pos 0 0
output * bg #ff0000 solid_color
default_border none
gaps inner 16
for_window [app_id="Alacritty"] floating enable
shadows disable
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

# open WORKSPACE TITLE
open() {
  swaymsg "workspace $1" >/dev/null
  alacritty --title "$2" -e sleep 600 >/dev/null 2>&1 &
  pids="$pids $!"
  sleep 1
}
# The pixel 6 px left of a window, half way down, as "R G B"
left_of() {
  swaymsg "[title=\"^$1\$\"] focus" >/dev/null
  sleep 0.3
  set -- $(swaymsg -t get_tree | jq -r --arg n "$1" '.. | select(.pid? != null and .name == $n) | "\(.rect.x) \(.rect.y) \(.rect.height)"')
  grim -g "$(($1 - 6)),$(($2 + $3 / 2)) 1x1" -t ppm - | tail -c 3 | od -An -tu1 | tr -s ' ' | sed 's/^ //'
}
shadow() { [ "$(left_of "$1")" = "255 0 0" ] && echo no || echo yes; }
failed=0
# expect WHEN TITLE yes|no ...
expect() {
  when="$1"
  shift
  while [ $# -gt 0 ]; do
    got="$(shadow "$1")"
    [ "$got" = "$2" ] || { echo "  $when: $1 has a shadow: $got, not $2"; failed=1; }
    shift 2
  done
}

open 1 AAAA
open 2 BBBB
expect "at the start" AAAA no BBBB no

# Without criteria, while a window has focus: every open window, and new ones.
swaymsg '[title="^AAAA$"] focus' >/dev/null
swaymsg shadows enable >/dev/null
open 3 NNNN
expect "after shadows enable" AAAA yes BBBB yes NNNN yes

# The offset shows at once: moved 12 px right, the shadow is weaker on the left.
before="$(left_of BBBB)"
swaymsg '[title="^AAAA$"] focus' >/dev/null
swaymsg shadow_offset 12 12 >/dev/null
after="$(left_of BBBB)"
[ "$after" != "$before" ] || { echo "  after shadow_offset 12 12: the pixel left of BBBB is still $before"; failed=1; }
swaymsg shadow_offset 0 0 >/dev/null

# With criteria: that window only.
swaymsg '[title="^AAAA$"] shadows disable' >/dev/null
open 4 MMMM
expect "after [title=AAAA] shadows disable" AAAA no BBBB yes NNNN yes MMMM yes

# Tiled windows have none, gaps or not; one that floats again has it back.
swaymsg '[title="^BBBB$"] floating disable' >/dev/null
expect "tiled" BBBB no NNNN yes
swaymsg '[title="^BBBB$"] floating enable' >/dev/null
expect "floating again" BBBB yes

# A reload puts every window back to the config's value.
swaymsg reload >/dev/null
sleep 1
expect "after reload" AAAA no BBBB no NNNN no MMMM no

if [ $failed = 0 ]; then echo "PASS shadows"; rm -rf "$dir"; else echo "FAIL shadows"; echo "log kept in $dir" >&2; fi
exit $failed
