#!/bin/sh
# Off-screen checks for the live tiling drag: test/live-drag.sh [live|corner|close|nowait ...]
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
drag() {
  CLICK_HOLD_MS=1500 "$click" drag "$@" &
  drag_pid=$!
  [ -z "${SHOT_DIR:-}" ] || { sleep 0.9 && grim "$SHOT_DIR/$s.png"; } &
}
no() { echo "  $*"; ok=1; }

sc_live() {
  before="$(rect AAAA)"
  drag 1000 5000 10 700
  sleep 1
  held="$(rect AAAA)"
  wait "$drag_pid"
  sleep 0.3
  [ "$held" != "$before" ] || no "rect AAAA is unchanged while the button is down ($held)"
  [ "$(rect AAAA)" = "$held" ] || no "rect AAAA changed on release: $held, then $(rect AAAA)"
}

# Inside the dragged window's own top-left corner, where its two edge bands overlap.
sc_corner() {
  before="$(rect AAAA)"
  drag 60 5 10 10
  sleep 1
  ! grep -q 'live move' "$dir/log" || no "the layout changed with the pointer over the dragged window"
  [ "$(rect AAAA)" = "$before" ] || no "rect AAAA changed: $before, then $(rect AAAA)"
  wait "$drag_pid"
  swaymsg -t get_version >/dev/null || no "sway is gone"
}

sc_close() {
  drag 1000 5000 10 700
  sleep 0.8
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
  sleep 1
  [ "$(order)" = "BBBB AAAA" ] || no "windows are '$(order)' while the button is down"
  case "$(rect BBBB)" in *" 5120 "*) ;; *) no "rect BBBB is $(rect BBBB), not 5120 wide" ;; esac
  ! grep -q 'timed out' "$dir/log" || no "a layout change waited for the frozen window: $(grep -m1 'timed out' "$dir/log")"
  kill -CONT "$b"
  wait "$drag_pid"
}

failed=0
for s in ${*:-live corner close nowait}; do
  case "$s" in live | corner | close | nowait) ;; *) echo "unknown scenario $s" >&2; exit 2 ;; esac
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
