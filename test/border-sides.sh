#!/bin/sh
# Off-screen check of `border_sides` and `client.hovered`: test/border-sides.sh
# Runs the built sway headless on a blue background with two black terminals side by side, 16 px
# apart, 24 px corners and a 6 px border, green on the focused window and red on the other, and
# reads the pixels at the windows' edges and corners.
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

dir="$(mktemp -d "/run/user/$(id -u)/border-sides.XXXXXX")"
pids=""
trap 'for p in $pids; do kill "$p" 2>/dev/null || true; done' EXIT
mkdir -p "$dir/run" && chmod 700 "$dir/run"
: >"$dir/alacritty.toml"
# The click helper's coordinates are for 5120x1440.
cat >"$dir/config" <<CFG
xwayland disable
output HEADLESS-1 mode 5120x1440 pos 0 0
output * bg #0000ff solid_color
default_border pixel 6
default_floating_border pixel 6
corner_radius 24
gaps inner 16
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
sm() { swaymsg -- "$@" >/dev/null || no "refused: $*"; sleep 0.4; }
refused() { ! swaymsg -- "$@" >/dev/null 2>&1 || no "not refused: $*"; }
# px X Y: the pixel there, in $r $g $b
px() {
  set -- $(grim -g "$1,$2 1x1" -t ppm - | tail -c 3 | od -An -tu1)
  r=$1 g=$2 b=$3
}
# is WHAT X Y green|red|blue|black|half: that colour, within 8; half is green over the background
is() {
  px "$2" "$3"
  case "$4" in
    green) want="0 255 0" ;; red) want="255 0 0" ;; blue) want="0 0 255" ;;
    black) want="0 0 0" ;; half) want="0 128 127" ;;
  esac
  set -- "$1 ($2,$3) is $r $g $b, not $4" $want
  for d in $((r - $2)) $((g - $3)) $((b - $4)); do
    [ "${d#-}" -le 8 ] || { no "$1"; return 0; }
  done
}
# count X Y WxH: how many pixels there have any green
count() {
  grim -g "$1,$2 $3" -t ppm - | tail -c $((${3%x*} * ${3#*x} * 3)) | od -An -v -tu1 -w3 | awk '$2 > 8' | wc -l
}
bare() { n="$(count "$2" "$3" "$4")"; [ "$n" = 0 ] || no "$1: $n green pixels in $4 at $2,$3"; }
# at TITLE: that window's place in $X $Y $W $H, the middle of its width in $M, of its height in $V,
# and its contents within that in $R
at() {
  set -- $(swaymsg -t get_tree | jq -r --arg n "$1" '.. | select(.pid? != null and .name == $n)
    | (.rect | "\(.x) \(.y) \(.width) \(.height)"), (.window_rect | "\(.x) \(.y) \(.width) \(.height)")')
  X=$1 Y=$2 W=$3 H=$4 M=$(($1 + $3 / 2)) V=$(($2 + $4 / 2)) R="$5 $6 $7 $8"
}
contents() { [ "$R" = "$2" ] || no "$1: the contents are $R, not $2"; }
focused() { swaymsg -t get_tree | jq -r '.. | select(.pid? != null and .focused) | .name'; }

# The corners, as "left top", "right bottom" and so on; DX and DY count from that corner inwards.
# corner WHAT H V DX DY COLOUR
corner() {
  cx=$((X + $4)) cy=$((Y + $5))
  [ "$2" = left ] || cx=$((X + W - 1 - $4))
  [ "$3" = top ] || cy=$((Y + H - 1 - $5))
  is "$1, $3 $2 corner" $cx $cy "$6"
}
# Two sides with a border meet: the box's radius is 30, the contents' 24
ring() {
  corner "$1" $2 $3 3 3 blue
  corner "$1" $2 $3 10 10 green
  corner "$1" $2 $3 20 20 black
}
# Neither has one: the contents' own corner
plain() {
  corner "$1" $2 $3 3 3 blue
  corner "$1" $2 $3 10 10 black
  corner "$1" $2 $3 2 34 black
}
# Only the top or bottom (across) or only the left or right (down) has one, and it thins to nothing
# where the other side turns straight. thin WHAT H V across|down
thin() {
  corner "$1" $2 $3 3 3 blue
  corner "$1" $2 $3 8 8 green
  if [ $4 = across ]; then
    corner "$1" $2 $3 1 20 green
    x=$((X + 2)) y=$((Y + 31))
    [ $2 = left ] || x=$((X + W - 3))
    [ $3 = top ] || y=$((Y + H - 46))
    bare "$1, beside the $3 $2 corner" $x $y 1x15
    y=$((Y + 28)); [ $3 = top ] || y=$((Y + H - 29))
    bare "$1, the end of the $3 $2 corner" $x $y 1x1
  else
    corner "$1" $2 $3 20 1 green
    x=$((X + 31)) y=$((Y + 2))
    [ $2 = left ] || x=$((X + W - 46))
    [ $3 = top ] || y=$((Y + H - 3))
    bare "$1, beside the $3 $2 corner" $x $y 15x1
    x=$((X + 28)); [ $2 = left ] || x=$((X + W - 29))
    bare "$1, the end of the $3 $2 corner" $x $y 1x1
  fi
}
# side WHAT top|bottom|left|right COLOUR: a border of 6 px at the middle of that side
side() {
  case "$2" in
    top) set -- "$1" "$3" $M $Y $M $((Y + 5)) $M $((Y + 6)) $M $((Y - 1)) ;;
    bottom) set -- "$1" "$3" $M $((Y + H - 1)) $M $((Y + H - 6)) $M $((Y + H - 7)) $M $((Y + H)) ;;
    left) set -- "$1" "$3" $X $V $((X + 5)) $V $((X + 6)) $V $((X - 1)) $V ;;
    right) set -- "$1" "$3" $((X + W - 1)) $V $((X + W - 6)) $V $((X + W - 7)) $V $((X + W)) $V ;;
  esac
  is "$1: the outer pixel" $3 $4 $2
  is "$1: the sixth pixel" $5 $6 $2
  is "$1: the contents" $7 $8 black
  is "$1: outside" $9 ${10} blue
}
# off WHAT top|bottom|left|right: none there
off() {
  case "$2" in
    top) set -- "$1" $M $Y $M $((Y - 1)) ;;
    bottom) set -- "$1" $M $((Y + H - 1)) $M $((Y + H)) ;;
    left) set -- "$1" $X $V $((X - 1)) $V ;;
    right) set -- "$1" $((X + W - 1)) $V $((X + W)) $V ;;
  esac
  is "$1: no border" $2 $3 black
  is "$1: outside" $4 $5 blue
}
# The window at $X $Y with a border on top only
top_only() {
  contents "$1" "0 6 $W $((H - 6))"
  side "$1, top" top green
  for s in bottom left right; do off "$1, $s" $s; done
  thin "$1" left top across
  thin "$1" right top across
  plain "$1" left bottom
  plain "$1" right bottom
}

term() { alacritty --config-file "$dir/alacritty.toml" -o 'colors.primary.background="#000000"' --title "$@" >/dev/null 2>&1 & pids="$pids $!"; sleep 1; }
# Both without a cursor, which is in the corner. AAAA writes down the mouse reports it gets.
term AAAA -e sh -c "stty raw -echo; printf '\033[?25l\033[?1000h\033[?1006h'; cat >$dir/mouse"
term BBBB -e sh -c "printf '\033[?25l'; sleep 600"

all() {
  contents "$1" "6 6 $((W - 12)) $((H - 12))"
  for s in top bottom left right; do side "$1, $s" $s green; done
  for v in top bottom; do ring "$1" left $v; ring "$1" right $v; done
}
at BBBB # has the focus
all "by default"

sm border_sides top
at AAAA
contents "top, the other window" "0 6 $W $((H - 6))"
side "top, the other window" top red
off "top, the other window's left" left
at BBBB
top_only top

sm border_sides top left
at BBBB
contents "top left" "6 6 $((W - 6)) $((H - 6))"
is "top left: the left" $((X + 2)) $V green
side "top left, top" top green
off "top left, right" right
off "top left, bottom" bottom
ring "top left" left top
thin "top left" right top across
thin "top left" left bottom down
plain "top left" right bottom

for s in bottom left right; do
  sm border_sides $s
  at BBBB
  case $s in
    bottom) contents $s "0 0 $W $((H - 6))"; thin $s left bottom across; thin $s right bottom across ;;
    left) contents $s "6 0 $((W - 6)) $H"; thin $s left top down; thin $s left bottom down ;;
    right) contents $s "0 0 $((W - 6)) $H"; thin $s right top down; thin $s right bottom down ;;
  esac
  for o in top bottom left right; do
    if [ $o = $s ]; then side "$s" $o green; else off "$s, $o" $o; fi
  done
done
# Two that do not meet
sm border_sides left right
at BBBB
contents "left right" "6 0 $((W - 12)) $H"
for h in left right; do thin "left right" $h top down; thin "left right" $h bottom down; done

# The rects of the sides reach over the contents round the corners; clicks there are the window's
sm border_sides left
sm '[title=AAAA] focus'
at AAAA
for p in "$((X + 9)) $V" "$((X + 12)) $((Y + 12))"; do
  : >"$dir/mouse"
  "$click" $p
  sleep 0.3
  [ -s "$dir/mouse" ] || no "a click beside the border, at $p, did not reach the window"
done
sm '[title=BBBB] focus'

sm border_sides all
at BBBB
all all
sm border_sides none
at BBBB
contents none "0 0 $W $H"
bare "none, top" $X $Y ${W}x1
bare "none, bottom" $X $((Y + H - 1)) ${W}x1
bare "none, left" $X $Y 1x$H
bare "none, right" $((X + W - 1)) $Y 1x$H

# Floating, alone over the background
sm border_sides top
sm '[title=AAAA] move container to workspace 2'
sm '[title=BBBB] floating enable'
sm '[title=BBBB] resize set 800 600'
sm '[title=BBBB] move absolute position 1000 400'
at BBBB
[ "$W $H" = "800 600" ] || no "floating: $W x $H, not 800 x 600"
top_only floating
# Its contents keep their size, so the window grows by a border's room only on a side that has one
sm '[title=BBBB] border pixel 10'
at BBBB
[ "$W $H" = "800 604" ] || no "floating, 10 px: $W x $H, not 800 x 604"
contents "floating, 10 px" "0 10 800 594"
sm '[title=BBBB] border pixel 30'
for sides in all top 'left right'; do
  sm border_sides $sides
  sm '[title=BBBB] resize set 40 40'
  swaymsg -t get_version >/dev/null 2>&1 || no "sway is gone after a small window"
  at BBBB
  bare "small, $sides: above" $((X - 50)) $((Y - 50)) $((W + 100))x50
  bare "small, $sides: below" $((X - 50)) $((Y + H)) $((W + 100))x50
  bare "small, $sides: left" $((X - 50)) $Y 50x$H
  bare "small, $sides: right" $((X + W)) $Y 50x$H
done
sm border_sides top
sm '[title=BBBB] border pixel 6'
sm '[title=BBBB] resize set 800 600'

# A shadow lies against what is painted: under a see-through border it goes on, with no hole
sm shadows enable
sm shadow_color '#000000ff'
sm shadow_inactive_color '#000000ff'
sm exec "alacritty --config-file $dir/alacritty.toml --title CCCC -e sleep 600"
sleep 1
sm '[title=CCCC] floating enable'
sm '[title=CCCC] move absolute position 3000 400'
sm '[title=CCCC] focus'
# The pointer elsewhere, on the background
"$click" drag 100 200 200 200
sleep 0.3
sm '[title=CCCC] focus'
at BBBB
is "shadow: the unfocused window's border" $M $((Y + 2)) red
for class in unfocused focused_inactive; do
  sm client.$class '#ff0000' '#ff0000' '#ff0000' '#ff0000' '#00000000'
done
last=-1
for dy in 5 2 -2 -8; do
  px $M $((Y + dy))
  [ "$b" -ge "$last" ] && [ "$r" -le 8 ] && [ "$g" -le 8 ] \
    || no "shadow: $r $g $b at $dy from the top, and $last nearer the window"
  [ $dy != 5 ] || { [ "$b" -ge 60 ] && [ "$b" -le 200 ]; } || no "shadow: $r $g $b against the contents"
  last=$b
done
# Painted again, it is against the border: at once, as the class changes nothing but the colour
sm '[title=BBBB] focus'
side_shadow() { px $M $((Y - 1)); [ "$b" -ge 60 ] && [ "$b" -le 200 ] || no "$1: $r $g $b above the border"; }
is "shadow: focused" $M $Y green
is "shadow: focused, the sixth row" $M $((Y + 5)) green
side_shadow "shadow, focused"
sm '[title=CCCC] kill'
for class in unfocused focused_inactive; do
  sm client.$class '#ff0000' '#ff0000' '#ff0000' '#ff0000' '#ff0000'
done
sm shadows disable
sm '[title=BBBB] floating disable'
sm '[title=AAAA] move container to workspace 1'
sm workspace 1

# The inset ring, by the same rule
sm '[title=BBBB] focus'
sm border_inset enable
at BBBB
contents inset "0 0 $W $H"
side "inset, top" top green
for s in bottom left right; do off "inset, $s" $s; done
for h in left right; do
  corner inset $h top 3 3 blue
  corner inset $h top 8 8 green
  corner inset $h top 2 34 black
  plain inset $h bottom
done
sm border_sides all
for s in top bottom left right; do side "inset all, $s" $s green; done
for v in top bottom; do
  for h in left right; do
    corner "inset all" $h $v 3 3 blue
    corner "inset all" $h $v 10 10 green
    corner "inset all" $h $v 16 16 black
  done
done
sm border_inset disable
sm border_sides top

sm '[title=BBBB] border normal'
at BBBB
# Its rect begins below the title bar
is "border normal: the title bar" $((X + W - 40)) $((Y - 10)) green
for s in bottom left right; do off "border normal, $s" $s; done
plain "border normal" left bottom
plain "border normal" right bottom
sm '[title=BBBB] border pixel 6'

# client.hovered. The drag leaves the pointer on AAAA, and the focus on BBBB.
at AAAA
other=$M
at BBBB
"$click" drag $M $other 700 700
sleep 0.4
[ "$(focused)" = BBBB ] || no "the drag moved the focus to '$(focused)'"
is "hovered: not set" $other $((Y + 2)) red
sm client.hovered '#00ff00' '#00ff00' '#00ff00' '#00ff00' '#00ff0080'
is "hovered" $other $((Y + 2)) half
is "hovered: the focused window" $M $((Y + 2)) green
"$click" $other 700
sleep 0.4
[ "$(focused)" = AAAA ] || no "a click left the focus on '$(focused)'"
is "hovered: clicked" $other $((Y + 2)) green
is "hovered: clicked, the window left" $M $((Y + 2)) red
# The focus goes and the pointer stays, whichever of the two is at the left
sm '[title=BBBB] focus'
is "hovered: the focus gone" $other $((Y + 2)) half
is "hovered: the focus gone, the other window" $M $((Y + 2)) green
"$click" drag $other $M 700 700
sleep 0.4
sm '[title=BBBB] focus'
is "hovered: the pointer gone" $other $((Y + 2)) red
"$click" drag $M $other 700 700
sleep 0.4
is "hovered: the pointer back" $other $((Y + 2)) half
# It is the border's alone: in a tabbed container without the focus, the tab that shows keeps its
# own class
sm client.unfocused '#000000' '#000000' '#000000' '#000000' '#000000'
sm '[title=AAAA] split vertical'
sm '[title=AAAA] layout tabbed'
at AAAA
[ "$(focused)" = BBBB ] || no "the tabs moved the focus to '$(focused)'"
is "hovered: the title bar of the tab that shows" $((X + W - 40)) $((Y - 10)) red
sm '[title=AAAA] split none'
sm client.unfocused '#ff0000' '#ff0000' '#ff0000' '#ff0000' '#ff0000'
at BBBB
is "hovered: the tabs gone" $other $((Y + 2)) half

# A side hide_edge_borders takes away is as one that is off
sm gaps inner all set 0
sm hide_edge_borders vertical
sm border_sides top left
at AAAA
[ "$X" = 0 ] || at BBBB
left_one=AAAA; [ "$(swaymsg -t get_tree | jq -r '.. | select(.pid? != null and .rect.x == 0) | .name')" = AAAA ] || left_one=BBBB
sm "[title=$left_one] focus"
at $left_one
contents "hide_edge_borders vertical" "0 6 $W $((H - 6))"
thin "hide_edge_borders vertical" left top across
is "hide_edge_borders vertical: the left" 0 $V black
sm hide_edge_borders both
at $left_one
contents "hide_edge_borders both" "0 0 $W $H"
plain "hide_edge_borders both" left top
sm hide_edge_borders none
sm gaps inner all set 16
sm border_sides top

# The commands these two replace, which only the git history is to name in full
gone=border_off
refused ${gone}set 0 -3
refused ${gone}set_hover 0.5
refused border_sides
refused border_sides up
refused border_sides all top
refused border_sides none left
refused border_sides left all
refused client.hovered '#00ff00'
at BBBB
contents "after what was refused" "0 6 $W $((H - 6))"

# The config has neither, so a reload takes both away
sm '[title=BBBB] focus'
at BBBB
"$click" drag $M $other 700 700
sleep 0.4
is "before the reload" $other $((Y + 2)) half
sm reload
sleep 0.6
at BBBB
all reload
is "reload: the hovered window" $other $((Y + 2)) red

# The window under the pointer goes fullscreen, and closes, fading out
sm border_sides top
sm client.hovered '#00ff00' '#00ff00' '#00ff00' '#00ff00' '#00ff0080'
is "before fullscreen" $other $((Y + 2)) half
sm '[title=AAAA] fullscreen enable'
is "fullscreen" 2560 2 black
sm '[title=AAAA] fullscreen disable'
sm '[title=BBBB] focus'
is "after fullscreen" $other $((Y + 2)) half
sm animation_duration_ms 300
sm '[title=AAAA] kill'
sleep 0.6
swaymsg -t get_version >/dev/null 2>&1 || no "sway is gone with the hovered window"
at BBBB
is "closed: the other window" $M $((Y + 2)) green

if [ $failed = 0 ]; then echo PASS; rm -rf "$dir"; else echo "FAIL, log in $dir" >&2; fi
exit $failed
