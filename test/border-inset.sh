#!/bin/sh
# Off-screen check of `border_inset`: test/border-inset.sh
# Runs the built sway headless with two terminals side by side and 4 px borders, green for the
# focused window and red for the rest, and reads pixels at the windows' edges.
# Needs alacritty, jq, grim, swaybg, and from rustop, built: the click helper
# (statusbar/examples/click.rs) and woodhouse.
set -eu
here="$(cd "$(dirname "$0")/.." && pwd)"
sway_bin="${SWAY:-$here/build/sway/sway}"
click="${RUSTOP:-$HOME/widgets/rustop}/statusbar/target/release/examples/click"
[ -x "$sway_bin" ] || { echo "no sway at $sway_bin" >&2; exit 2; }
woodhouse="${RUSTOP:-$HOME/widgets/rustop}/woodhouse/target/release/woodhouse"
[ -x "$woodhouse" ] || { echo "no woodhouse at $woodhouse" >&2; exit 2; }
[ -x "$click" ] || { echo "no click helper at $click" >&2; exit 2; }
# Never fall through to the session this is run from.
unset WAYLAND_DISPLAY SWAYSOCK DISPLAY

dir="$(mktemp -d "/run/user/$(id -u)/border-inset.XXXXXX")"
pids=""
trap 'for p in $pids; do kill "$p" 2>/dev/null || true; done' EXIT
mkdir -p "$dir/run" && chmod 700 "$dir/run"
# The click helper's coordinates are for 5120x1440.
cat >"$dir/config" <<CFG
xwayland disable
output HEADLESS-1 mode 5120x1440 pos 0 0
output * bg #0000ff solid_color
default_border pixel 4
default_floating_border pixel 4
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
# at WHAT X Y green|red|blue|window
at() {
  case "$(grim -g "$2,$3 1x1" -t ppm - | tail -c 3 | od -An -tu1 | tr -s ' ')" in
  " 0 255 0") got=green ;; " 255 0 0") got=red ;; " 0 0 255") got=blue ;; *) got=window ;;
  esac
  [ "$got" = "$4" ] || no "$1 ($2,$3) is $got, not $4"
}
# The width of a window's contents
content() { swaymsg -t get_tree | jq -r --arg n "$1" '.. | select(.pid? != null and .name == $n) | .window_rect.width'; }
wide() { got="$(content "$2")"; [ "$got" = "$3" ] || no "$1: $2's contents are $got wide, not $3"; }

# AAAA writes down the mouse reports it gets.
alacritty --title AAAA -e sh -c "stty raw -echo; printf '\033[?1000h\033[?1006h'; cat >$dir/mouse" >/dev/null 2>&1 &
pids="$pids $!"
sleep 1
alacritty --title BBBB -e sleep 600 >/dev/null 2>&1 &
pids="$pids $!"
sleep 1

# As sway has it: both windows have a border, outside their contents.
outside() {
  wide "$1" AAAA 2552
  at "$1: AAAA's border" 2 700 red
  at "$1: BBBB's border" 2562 700 green
}
outside "by default"

sm border_inset enable
wide inset AAAA 2560
wide inset BBBB 2560
at "inset: no border on AAAA" 1 700 window
at "inset: BBBB's left" 2561 700 green
at "inset: BBBB's fourth pixel" 2563 700 green
at "inset: BBBB's fifth pixel" 2564 700 window
at "inset: BBBB's right" 5118 700 green
at "inset: BBBB's top" 3800 1 green
at "inset: BBBB's bottom" 3800 1438 green

sm '[title=AAAA] focus'
at "AAAA focused" 1 700 green
at "BBBB no longer focused" 2561 700 window
: >"$dir/mouse"
"$click" 1 700
sleep 0.3
[ -s "$dir/mouse" ] || no "a click on the border did not reach the window under it"

sm '[title=AAAA] border pixel 2'
at "2 px: second pixel" 1 700 green
at "2 px: third pixel" 2 700 window
sm '[title=AAAA] border none'
at "border none" 1 700 window
sm '[title=AAAA] border pixel 4'

# Rounded, with the ring inside the window's own curve: the corner itself is the background.
# corner_radius reaches both windows with a criterion.
sm gaps inner all set 16
sm '[all] corner_radius 24'
at "rounded: the corner" 17 17 blue
at "rounded: on the curve" 25 25 green
at "rounded: inside the curve" 34 34 window
# No width: nothing at all, on the curve either.
none() {
  n="$(grim -g "16,16 40x40" -t ppm - | tail -c 4800 | od -An -v -tu1 -w3 | awk '$2 > $1 + 20 && $2 > $3 + 20' | wc -l)"
  [ "$n" = 0 ] || no "$1: $n green pixels at the corner"
}
sm '[title=AAAA] border pixel 0'
none "0 px"
sm border_inset disable
none "0 px, not inset"
sm border_inset enable
sm '[title=AAAA] border pixel 4'
sm '[all] corner_radius 0'
sm gaps inner all set 0

# A tabbed window has its title above, and the border on the other three sides.
sm '[title=AAAA] layout tabbed'
at "tabbed: left" 1 700 green
at "tabbed: bottom" 1200 1438 green
sm '[title=AAAA] layout splith'
sm '[title=AAAA] border normal'
at "border normal: left" 1 700 green
sm '[title=AAAA] border pixel 4'

sm '[title=AAAA] floating enable, resize set 800 600, move position 1000 400'
at "floating" 1001 700 green
at "floating, focus elsewhere: BBBB" 1 1300 window
sm '[title=AAAA] fullscreen enable'
at "fullscreen" 1 700 window
sm '[title=AAAA] fullscreen disable'
sm '[title=AAAA] floating disable'
sm '[title=AAAA] move left'

# A launcher or a bar's menu that takes the keyboard takes the focus, and gives it back.
sm '[title=BBBB] focus'
at "before a launcher" 2561 100 green
# woodhouse, in a home of its own: the real one holds its history.
mkdir -p "$dir/home"
env HOME="$dir/home" XDG_STATE_HOME="$dir/home/state" XDG_CONFIG_HOME="$dir/home/config" XDG_DATA_HOME="$dir/home/data" \
  XDG_CACHE_HOME="$dir/home/cache" "$woodhouse" daemon >/dev/null 2>&1 &
launcher="$!"
pids="$pids $launcher"
sleep 1
"$woodhouse" apps || no "woodhouse did not open"
sleep 1
# It dims the screen, border and all, so any green counts.
set -- $(grim -g "2561,100 1x1" -t ppm - | tail -c 3 | od -An -tu1)
[ "$2" -le $(($1 + 20)) ] || no "under a launcher: BBBB still has its border ($*)"
[ "$1" != 24 ] || no "woodhouse did not dim the screen, so it is not open"
kill "$launcher"
sleep 0.5
at "after a launcher" 2561 100 green

sm border_inset disable
outside "disabled again"

if [ $failed = 0 ]; then echo PASS; rm -rf "$dir"; else echo "FAIL, log in $dir" >&2; fi
exit $failed
