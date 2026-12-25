#!/bin/sh
# Off-screen checks for draggable dividers: test/dividers.sh [pair|shadow|column|vertex|tee|outer|locked|stale|hint|plus|tjoin|nohint ...]
# Each scenario runs the built sway headless on a 5120x1440 output with no borders and, set at
# runtime, 16 px inner gaps (sway puts the inner gap at the workspace's edges too, so the
# windows span 16..5104 by 16..1424), and drags in the gaps with the left button through a
# virtual pointer. Needs alacritty, jq, grim, swaylock, and rustop's click helper (statusbar/examples/click.rs, built).
set -eu
here="$(cd "$(dirname "$0")/.." && pwd)"
sway_bin="${SWAY:-$here/build/sway/sway}"
click="${RUSTOP:-$HOME/widgets/rustop}/statusbar/target/release/examples/click"
[ -x "$sway_bin" ] || { echo "no sway at $sway_bin" >&2; exit 2; }
[ -x "$click" ] || { echo "no click helper at $click" >&2; exit 2; }
# Never fall through to the session this is run from.
unset WAYLAND_DISPLAY SWAYSOCK DISPLAY

dir="$(mktemp -d "/run/user/$(id -u)/dividers.XXXXXX")"
pids=""
stop() {
  for p in $pids; do kill "$p" 2>/dev/null || true; done
  pids=""
}
trap stop EXIT

# open TITLE: a terminal, tiled into the focused container
open() {
  alacritty --title "$1" -e sleep 600 >/dev/null 2>&1 &
  pids="$pids $!"
  sleep 1
}
start() {
  rm -rf "$dir/run" "$dir/env"
  mkdir -p "$dir/run" && chmod 700 "$dir/run"
  cat >"$dir/config" <<EOF
xwayland disable
output HEADLESS-1 mode 5120x1440 pos 0 0
swaybg_command -
default_border none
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
  open AAAA
  open BBBB
  # Not in the config: the gaps must work when set on a running session.
  swaymsg gaps inner all set 16 >/dev/null
}
sm() { swaymsg "$@" >/dev/null; }
# x, y, width or height of a window, by title
get() {
  swaymsg -t get_tree | jq -r --arg n "$1" --arg f "$2" '.. | select(.pid? != null and .name == $n) | .rect[$f]'
}
focused() { swaymsg -t get_tree | jq -r '.. | select(.pid? != null and .focused) | .name'; }
# drag X1 Y1 X2 Y2: left press, ten moves, a short hold, release
drag() {
  CLICK_HOLD_MS=300 "$click" drag "$1" "$3" "$2" "$4"
  sleep 0.4
}
no() { echo "  $*"; ok=1; }
# is WHAT GOT WANT: equal within 2 px
is() {
  [ $(($2 - $3)) -ge -2 ] && [ $(($2 - $3)) -le 2 ] || no "$1 is $2, not $3"
}

# AAAA | BBBB, each 2536 wide. The gap is x 2552..2567.
sc_pair() {
  was="$(focused)"
  drag 2560 700 2860 700
  is "AAAA's width" "$(get AAAA width)" 2836
  is "BBBB's width" "$(get BBBB width)" 2236
  [ "$(focused)" = "$was" ] || no "focus went from $was to $(focused)"
}

# The same with shadows on: a window's shadow lies over the gap, and the gap still drags.
sc_shadow() {
  sm shadows enable
  sm corner_radius 8
  sleep 0.3
  sc_pair
}

# AAAA | BBBB over CCCC. One divider between the columns, over the whole height; the gap
# between BBBB and CCCC (y 712..727, each 696 high) belongs to the right column only.
sc_column() {
  sm '[title="^BBBB$"] focus, splitv'
  open CCCC
  drag 2560 1000 2260 1000
  is "AAAA's width" "$(get AAAA width)" 2236
  is "BBBB's width" "$(get BBBB width)" 2836
  is "CCCC's width" "$(get CCCC width)" 2836
  drag 3800 720 3800 920
  is "BBBB's height" "$(get BBBB height)" 896
  is "CCCC's height" "$(get CCCC height)" 496
  is "AAAA's width after the row drag" "$(get AAAA width)" 2236
  is "AAAA's height" "$(get AAAA height)" 1408
}

quadrants() {
  sm '[title="^AAAA$"] focus, splitv'
  open CCCC
  sm '[title="^BBBB$"] focus, splitv'
  open DDDD
}

# AAAA | BBBB over CCCC | DDDD, split evenly. The centre is a vertex: it moves both ways, and
# the two row dividers stay in line.
sc_vertex() {
  quadrants
  drag 2560 720 2760 820
  is "AAAA's width" "$(get AAAA width)" 2736
  is "CCCC's width" "$(get CCCC width)" 2736
  is "AAAA's height" "$(get AAAA height)" 796
  is "BBBB's height" "$(get BBBB height)" 796
  is "DDDD's top" "$(get DDDD y)" "$(get CCCC y)"
}

# The same, with the right column's row divider moved away first: the left column's meets the
# column divider in a T, and a drag there leaves the right column's alone.
sc_tee() {
  quadrants
  drag 3800 720 3800 920
  is "BBBB's height before" "$(get BBBB height)" 896
  drag 2560 720 2460 620
  is "AAAA's width" "$(get AAAA width)" 2436
  is "AAAA's height" "$(get AAAA height)" 596
  is "BBBB's height" "$(get BBBB height)" 896
}

# The outer gap and a tab bar are not dividers.
sc_outer() {
  sm gaps outer all set 20
  sleep 0.3
  aw="$(get AAAA width)" ah="$(get AAAA height)"
  drag 8 700 308 700
  is "AAAA's width after a drag in the outer gap" "$(get AAAA width)" "$aw"
  sm '[title="^AAAA$"] focus, layout tabbed'
  sleep 0.3
  aw="$(get AAAA width)" ah="$(get AAAA height)"
  drag 1000 30 1004 32
  is "AAAA's width after a press on the tab bar" "$(get AAAA width)" "$aw"
  is "AAAA's height after a press on the tab bar" "$(get AAAA height)" "$ah"
  swaymsg -t get_version >/dev/null || no "sway is gone"
}

# A lock screen whose locker has died shows no surface: a press there must not reach the gaps.
sc_locked() {
  swaylock -c 000000 >/dev/null 2>&1 &
  locker=$!
  sleep 1
  kill -9 $locker
  wait $locker 2>/dev/null || true
  sleep 0.3
  drag 2560 700 2860 700
  is "AAAA's width after a drag on the lock screen" "$(get AAAA width)" 2536
}

# AAAA | BBBB | CCCC. BBBB leaves for another workspace while the gap beside it is held: the
# drag is over, and a later move of the pointer resizes nothing.
sc_stale() {
  open CCCC
  gx=$(($(get AAAA x) + $(get AAAA width) + 8))
  CLICK_HOLD_MS=1500 "$click" drag "$gx" $((gx + 100)) 700 &
  held=$!
  sleep 0.7
  sm '[title="^BBBB$"] move container to workspace 2'
  sleep 0.3
  aw="$(get AAAA width)"
  # a second pointer: its motion reaches the drag, its right button does not end it
  "$click" $((gx + 160)) 700 right
  sleep 0.3
  is "AAAA's width after BBBB left in the middle of the drag" "$(get AAAA width)" "$aw"
  wait $held
  swaymsg -t get_version >/dev/null || no "sway is gone"
}

# The colour of one pixel, as "R G B"
px() { grim -g "$1,$2 1x1" -t ppm - | tail -c 3 | od -An -tu1 | tr -s ' ' | sed 's/^ //'; }
# lit WHAT X Y WAS: the pixel is a lighter grey than it was
lit() {
  now="$(px "$2" "$3")"
  set -- "$1" $now ${4%% *}
  [ "$2" = "$3" ] && [ "$3" = "$4" ] && [ "$2" -gt $(($5 + 30)) ] || no "$1 is $2 $3 $4, not a grey lighter than $5"
}

# AAAA | BBBB: the gap is x 2552..2567, y 16..1423. With the pointer on it a white line fades
# in down its middle: 20% of the gap wide (3 px, x 2558..2560), 70% of its length (y 227..1212).
sc_hint() {
  mid="$(px 2560 720)" side="$(px 2557 720)" end="$(px 2560 150)"
  "$click" 2560 720
  sleep 0.5
  lit "the middle of the gap under the pointer" 2560 720 "$mid"
  [ "$(px 2557 720)" = "$side" ] || no "beside the line is $(px 2557 720): the line is wider than 20% of the gap"
  [ "$(px 2560 150)" = "$end" ] || no "y 150 in the gap is $(px 2560 150): the line is longer than 70% of the gap"
  "$click" 1000 720
  sleep 0.5
  [ "$(px 2560 720)" = "$mid" ] || no "the line is still there with the pointer on a window: $(px 2560 720)"
  is "AAAA's width" "$(get AAAA width)" 2536
}

# Four windows: at the vertex (2560, 720) the hint is a +. Each leg is 200 px long: y 518..920
# in the column gap, x 2358..2760 along the row gaps.
sc_plus() {
  quadrants
  dark="$(px 2560 720)"
  "$click" 2560 720
  sleep 0.5
  lit "the leg up the column gap" 2560 600 "$dark"
  lit "the leg down the column gap" 2560 850 "$dark"
  lit "the leg into the left column's row gap" 2450 719 "$dark"
  lit "the leg into the right column's row gap" 2650 719 "$dark"
  [ "$(px 2559 719)" = "$(px 2560 600)" ] || no "the centre is $(px 2559 719), a leg is $(px 2560 600): the legs overlap"
  [ "$(px 2560 450)" = "$dark" ] || no "y 450 in the column gap is $(px 2560 450): that leg is longer than 200 px"
  [ "$(px 2200 719)" = "$dark" ] || no "x 2200 in the row gap is $(px 2200 719): that leg is longer than 200 px"
  # Up the column gap, off the vertex, it is one divider again: a line 70% of it, y 227..1212.
  "$click" 2560 300
  sleep 0.5
  lit "the column gap at y 1180, with the pointer off the vertex" 2560 1180 "$dark"
  [ "$(px 2450 719)" = "$dark" ] || no "the row gap is still marked with the pointer off the vertex: $(px 2450 719)"
}

# AAAA | BBBB over CCCC: only the right column has a row gap. Where it meets the column gap the
# hint is a T: legs up, down and to the right, none to the left.
sc_tjoin() {
  sm '[title="^BBBB$"] focus, splitv'
  open CCCC
  dark="$(px 2560 720)"
  "$click" 2560 720
  sleep 0.5
  lit "the leg up the column gap" 2560 600 "$dark"
  lit "the leg down the column gap" 2560 850 "$dark"
  lit "the leg into the right column's row gap" 2650 719 "$dark"
  [ "$(px 2565 719)" != "$dark" ] || no "the right leg does not reach the column gap's line"
  [ "$(px 2555 719)" = "$dark" ] || no "left of the column gap's line is $(px 2555 719): a +, not a T"
}

# divider_hint disable: no line under the pointer, and the gap still drags. enable: it is back.
sc_nohint() {
  dark="$(px 2560 720)"
  swaymsg divider_hint disable >/dev/null 2>&1 || no "divider_hint disable was refused"
  "$click" 2560 720
  sleep 0.5
  [ "$(px 2560 720)" = "$dark" ] || no "the line shows with divider_hint disabled: $(px 2560 720)"
  drag 2560 700 2860 700
  is "AAAA's width after a drag with the hint off" "$(get AAAA width)" 2836
  sm divider_hint enable
  "$click" 2860 720
  sleep 0.5
  lit "the gap under the pointer, with the hint enabled again" 2860 720 "$dark"
}

failed=0
for s in ${*:-pair shadow column vertex tee outer locked stale hint plus tjoin nohint}; do
  case "$s" in pair | shadow | column | vertex | tee | outer | locked | stale | hint | plus | tjoin | nohint) ;; *) echo "unknown scenario $s" >&2; exit 2 ;; esac
  start
  ok=0
  "sc_$s"
  stop
  if [ $ok = 0 ]; then
    echo "PASS $s"
  else
    echo "FAIL $s"
    cp "$dir/log" "$dir/log.$s"
    failed=1
  fi
done
if [ $failed = 0 ]; then rm -rf "$dir"; else echo "logs kept in $dir" >&2; fi
exit $failed
