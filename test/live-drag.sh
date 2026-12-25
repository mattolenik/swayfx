#!/bin/sh
# Off-screen checks for the live tiling drag: test/live-drag.sh [live|corner|close|nowait|squash|tabout|tabs|zone|delay|quick ...]
# Each scenario runs the built sway headless with two terminals side by side, AAAA left and
# BBBB right, and drags AAAA by its title bar through a virtual pointer.
# Needs alacritty, jq, and rustop's click helper (statusbar/examples/click.rs, built).
# ANIM_MS sets animation_duration_ms (default 0); SHOT_DIR, if set, gets a grim screenshot per
# scenario, taken while the button is down.
set -eu
here="$(cd "$(dirname "$0")/.." && pwd)"
sway_bin="${SWAY:-$here/build/sway/sway}"
click="${RUSTOP:-$HOME/widgets/rustop}/statusbar/target/release/examples/click"
[ -x "$sway_bin" ] || { echo "no sway at $sway_bin" >&2; exit 2; }
[ -x "$click" ] || { echo "no click helper at $click" >&2; exit 2; }
# Never fall through to the session this is run from.
unset WAYLAND_DISPLAY SWAYSOCK DISPLAY

dir="$(mktemp -d "/run/user/$(id -u)/live-drag.XXXXXX")"
pids=""
stop() {
  for p in $pids; do kill "$p" 2>/dev/null || true; done
  pids=""
}
trap stop EXIT

start() {
  rm -rf "$dir/run" "$dir/env"
  mkdir -p "$dir/run" && chmod 700 "$dir/run"
  cat >"$dir/config" <<EOF
xwayland disable
output HEADLESS-1 mode 5120x1440 pos 0 0
swaybg_command -
default_border normal
animation_duration_ms ${ANIM_MS:-0}
$([ "$s" = delay ] || echo "tiling_drag_delay 200")
exec sh -c 'printf "export XDG_RUNTIME_DIR=%s WAYLAND_DISPLAY=%s SWAYSOCK=%s\\n" "\$XDG_RUNTIME_DIR" "\$WAYLAND_DISPLAY" "\$SWAYSOCK" >$dir/env.tmp && mv $dir/env.tmp $dir/env'
EOF
  XDG_RUNTIME_DIR="$dir/run" WLR_BACKENDS=headless WLR_HEADLESS_OUTPUTS=1 WLR_LIBINPUT_NO_DEVICES=1 \
    "$sway_bin" -d -c "$dir/config" >"$dir/log" 2>&1 &
  pids="$!"
  i=0
  until [ -f "$dir/env" ]; do
    i=$((i + 1))
    [ $i -lt 100 ] || { echo "sway did not start, see $dir/log" >&2; exit 2; }
    sleep 0.05
  done
  . "$dir/env"
  alacritty --title AAAA -e sleep 600 >/dev/null 2>&1 &
  a=$!
  sleep 1
  alacritty --title BBBB -e sleep 600 >/dev/null 2>&1 &
  b=$!
  pids="$pids $a $b"
  sleep 1.5
  [ "$(order)" = "AAAA BBBB" ] || { echo "setup: windows are '$(order)'" >&2; exit 2; }
}

order() { swaymsg -t get_tree | jq -r '[.. | select(.pid? != null) | .name] | join(" ")'; }
rect() {
  swaymsg -t get_tree | jq -r --arg n "$1" \
    '.. | select(.pid? != null and .name == $n) | .rect | "\(.x) \(.y) \(.width) \(.height)"'
}
# The helper waits 300 ms, moves in ten steps over 200 ms, then holds the button for 1.5 s.
# A move is made 200 ms after the pointer comes to rest on a target.
drag() {
  CLICK_HOLD_MS=1500 "$click" drag "$@" &
  drag_pid=$!
  [ -z "${SHOT_DIR:-}" ] || { sleep 0.9 && grim "$SHOT_DIR/$s.png"; } &
}
no() { echo "  $*"; ok=1; }

sc_live() {
  before="$(rect AAAA)"
  drag 1000 5000 10 700
  sleep 1.2
  held="$(rect AAAA)"
  wait "$drag_pid"
  sleep 0.3
  [ "$held" != "$before" ] || no "rect AAAA is unchanged while the button is down ($held)"
  [ "$(rect AAAA)" = "$held" ] || no "rect AAAA changed on release: $held, then $(rect AAAA)"
  # While the pointer rests, before the move, a shadow shows where the window will drop.
  grep -B99999 -m1 'live move' "$dir/log" | grep -q 'drop preview' || no "no drop preview was shown before the move"
  # It rested near BBBB's right edge: the shadow is 30% of BBBB's width, about 766 px.
  shadow_w="$(grep -B99999 -m1 'live move' "$dir/log" | sed -n 's/.*drop preview [0-9]*,[0-9]* \([0-9]*\)x.*/\1/p' | tail -1)"
  [ "${shadow_w:-0}" -ge 700 ] && [ "${shadow_w:-0}" -le 800 ] || no "the drop preview is ${shadow_w:-?} px wide, not 30% of the window's width"
  # The pointer crossed two of BBBB's zones on the way; only where it rested counts.
  [ "$(grep -c 'live move' "$dir/log")" = 1 ] || no "$(grep -c 'live move' "$dir/log") moves were made, not 1: the pointer only rested once"
}

# Inside the dragged window's own top-left corner, where its two edge bands overlap.
sc_corner() {
  before="$(rect AAAA)"
  drag 60 5 10 10
  sleep 1.2
  ! grep -q 'live move' "$dir/log" || no "the layout changed with the pointer over the dragged window"
  [ "$(rect AAAA)" = "$before" ] || no "rect AAAA changed: $before, then $(rect AAAA)"
  wait "$drag_pid"
  swaymsg -t get_version >/dev/null || no "sway is gone"
}

sc_close() {
  drag 1000 5000 10 700
  sleep 1
  kill "$b"
  sleep 0.2
  swaymsg -t get_version >/dev/null || no "sway is gone after the target closed"
  wait "$drag_pid"
  sleep 0.3
  [ "$(order)" = "AAAA" ] || no "windows are '$(order)'"
}

# BBBB is frozen and the drag ends in its bottom edge band, which puts AAAA under the whole
# row and so doubles BBBB's width: a layout change that must not wait for BBBB to redraw.
sc_nowait() {
  kill -STOP "$b"
  drag 2500 2620 10 1430
  sleep 1.2
  [ "$(order)" = "BBBB AAAA" ] || no "windows are '$(order)' while the button is down"
  case "$(rect BBBB)" in *" 5120 "*) ;; *) no "rect BBBB is $(rect BBBB), not 5120 wide" ;; esac
  ! grep -q 'timed out' "$dir/log" || no "a layout change waited for the frozen window: $(grep -m1 'timed out' "$dir/log")"
  kill -CONT "$b"
  wait "$drag_pid"
}

term() {
  alacritty --title "$1" -e sleep 600 >/dev/null 2>&1 &
  last=$!
  pids="$pids $last"
  sleep 1
}

# The left column becomes tabs [AAAA, H[V[DDDD, EEEE]]]: a split container that the squash
# dissolves once it is moved. Dragged by its tab title, that ends the drag from inside the move.
sc_squash() {
  swaymsg '[title="^AAAA$"] focus, split h, layout tabbed' >/dev/null
  term CCCC
  c=$last
  swaymsg '[title="^CCCC$"] focus, split h' >/dev/null
  term DDDD
  swaymsg '[title="^DDDD$"] focus, split v' >/dev/null
  term EEEE
  kill "$c"
  sleep 0.5
  drag 1900 3800 10 1430
  sleep 1.2
  swaymsg -t get_version >/dev/null || no "sway is gone"
  wait "$drag_pid" || no "the pointer lost its sway"
  [ "$(order | wc -w)" = 4 ] || no "windows are '$(order)'"
}

# A tabbed workspace: the band under the tab bar is the way out of the tabs.
sc_tabout() {
  swaymsg '[title="^AAAA$"] focus, layout tabbed' >/dev/null
  sleep 0.3
  drag 1000 1000 10 50
  sleep 1.2
  a_rect="$(rect AAAA)" b_rect="$(rect BBBB)"
  wait "$drag_pid"
  set -- $a_rect $b_rect
  [ "$4" -lt 1000 ] && [ "$6" -gt "$2" ] || no "AAAA was not pulled out above the tabs: AAAA $a_rect, BBBB $b_rect"
}

# Dragging a tab along the tab bar reorders the tabs.
sc_tabs() {
  swaymsg '[title="^AAAA$"] focus, layout tabbed' >/dev/null
  sleep 0.3
  drag 1000 4000 10 10
  sleep 1.2
  [ "$(order)" = "BBBB AAAA" ] || no "tabs are '$(order)' while the button is down"
  wait "$drag_pid"
  [ "$(order)" = "BBBB AAAA" ] || no "tabs are '$(order)' after release"
}

# A short diagonal from AAAA's title bar: it reaches BBBB's title bar at the seventh step, stays
# on it for two more, and on the last step, 7 px from the seventh and so still at rest, crosses
# into BBBB's top band. The 200 ms count from that change of zone, not from the seventh step.
sc_zone() {
  drag 2553 2564 10 27
  sleep 1.2
  ms() { sed -n 's/^\([0-9]*\):\([0-9]*\):\([0-9]*\)\.\([0-9]*\) .*/\1 \2 \3 \4/p' | awk '{ print (($1 * 60 + $2) * 60 + $3) * 1000 + $4 }'; }
  [ "$(grep -c 'drop preview' "$dir/log")" = 2 ] || no "$(grep -c 'drop preview' "$dir/log") drop previews, not the title bar's and then the band's"
  shown="$(grep 'drop preview' "$dir/log" | tail -1 | ms)"
  moved="$(grep -m1 'live move' "$dir/log" | ms)"
  [ -n "$moved" ] && [ $((moved - shown)) -ge 180 ] || no "the move came $((${moved:-0} - ${shown:-0})) ms after the zone changed, not 200"
  wait "$drag_pid"
}

# How long the pointer rested before the latest move: from the last drop preview before it.
rested() {
  sed -n 's/^\([0-9]*\):\([0-9]*\):\([0-9]*\)\.\([0-9]*\) .*\(drop preview\|live move\).*/\1 \2 \3 \4 \5/p' "$dir/log" |
    awk '{ t = (($1 * 60 + $2) * 60 + $3) * 1000 + $4 } $5 == "drop" { shown = t } $5 == "live" { d = t - shown } END { print d + 0 }'
}

# This scenario's config sets no delay: the pointer must rest 400 ms. tiling_drag_delay changes
# that on a running sway, for the next drag.
sc_delay() {
  drag 1000 5000 10 700
  sleep 1.4
  got="$(rested)"
  [ "$got" -ge 380 ] && [ "$got" -le 520 ] || no "the move came after $got ms of rest, not the default 400"
  wait "$drag_pid"
  sleep 0.3
  [ "$(order)" = "BBBB AAAA" ] || no "windows are '$(order)' after the first drag"
  swaymsg tiling_drag_delay 700 >/dev/null 2>&1 || no "tiling_drag_delay 700 was refused"
  ! swaymsg tiling_drag_delay soon >/dev/null 2>&1 || no "tiling_drag_delay soon was accepted"
  ! swaymsg tiling_drag_delay 0 >/dev/null 2>&1 || no "tiling_drag_delay 0 was accepted"
  drag 3500 100 10 700
  sleep 0.9
  [ "$(grep -c 'live move' "$dir/log")" = 1 ] || no "the second move was made within 400 ms of rest"
  sleep 0.8
  got="$(rested)"
  [ "$(grep -c 'live move' "$dir/log")" = 2 ] && [ "$got" -ge 680 ] && [ "$got" -le 820 ] || no "the second move came after $got ms of rest, not 700"
  wait "$drag_pid"
}

# Released 20 ms after the pointer reaches BBBB's right side, long before the delay is over:
# the window is dropped there at once.
sc_quick() {
  CLICK_HOLD_MS=0 "$click" drag 1000 5000 10 700
  sleep 0.5
  [ "$(order)" = "BBBB AAAA" ] || no "windows are '$(order)' after a quick drop on BBBB's right side"
  [ "$(grep -c 'live move' "$dir/log")" = 1 ] || no "$(grep -c 'live move' "$dir/log") moves were made, not 1"
  # And a release with no target under the pointer, back on the window's own middle, moves nothing.
  CLICK_HOLD_MS=0 "$click" drag 3500 3800 10 700
  sleep 0.5
  [ "$(order)" = "BBBB AAAA" ] || no "windows are '$(order)' after a release on the dragged window itself"
  [ "$(grep -c 'live move' "$dir/log")" = 1 ] || no "a release on the dragged window itself made a move"
}

failed=0
for s in ${*:-live corner close nowait squash tabout tabs zone delay quick}; do
  case "$s" in live | corner | close | nowait | squash | tabout | tabs | zone | delay | quick) ;; *) echo "unknown scenario $s" >&2; exit 2 ;; esac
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
