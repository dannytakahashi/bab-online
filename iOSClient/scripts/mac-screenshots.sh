#!/bin/bash
# Mac App Store screenshots from the UI fixtures, with no cursor, keyboard or Screen Recording:
# each fixture launches the Debug Mac app in the background (`open -g -n`) at a 1280 x 800 window
# (`-uiWindowSize`, SIZE=<w>x<h> to change it; the window must fit the screen's visible frame with
# its toolbar, or macOS keeps the last size: 1440 x 900 does not fit a 14-inch MacBook Pro with the
# Dock showing), the app writes its own window (`-uiSnapshotTo`: frame.png, the toolbar and the
# table's scene; Debug/MacProbes+macOS.swift) and quits, and the window is set on a 2880 x 1800
# canvas, one of the App Store's Mac sizes (1280x800, 1440x900, 2560x1600, 2880x1800), in the
# table's dark green, and saved as JPEG: App Store Connect refuses a screenshot with an alpha
# channel, which the window's PNG has (its rounded corners). Each line prints the window's real
# pixel size: check it.
#
#   iOSClient/scripts/mac-screenshots.sh <Debug "BAB Online.app"> <outdir> [fixture...]
#
# Default fixtures: the iOS store set's screens (main room, draw, bidding, mid hand, spectator,
# game end, tournament). Set EXTRA="-uiFoo bar" for more launch arguments.
# A fixture never connects; -serverURL still points at a port nothing listens on, so a Debug
# build never reaches the owner's localhost:3000 (iOSClient/CLAUDE.md, the port rule).
# Screenshots are review material: keep them out of the repo.
set -u

app=${1:?usage: mac-screenshots.sh <Debug BAB Online.app> <outdir> [fixture...]}
out=${2:?outdir}
shift 2
fixtures=("$@")
[ ${#fixtures[@]} -gt 0 ] || fixtures=(main-room draw-in-progress bidding-mid between-tricks spectator-mid-hand game-end tournament-round)
canvas_w=2880; canvas_h=1800; pad=0B2A1F

[ -d "$app" ] || { echo "no app at $app"; exit 1; }
mkdir -p "$out"
i=0
for fx in "${fixtures[@]}"; do
  i=$((i + 1))
  dir=$(mktemp -d)
  # -W waits for the app to quit (the probe exits after its delay); -n a fresh instance each time
  open -g -n -W "$app" --args -uiFixture "$fx" -uiWindowSize "${SIZE:-1280x800}" -uiSnapshotTo "$dir" \
    -uiSnapshotDelay 4 -ApplePersistenceIgnoreState YES -serverURL http://localhost:38999 ${EXTRA:-}
  src="$dir/frame.png"
  [ -f "$src" ] || src="$dir/window.png"
  if [ ! -f "$src" ]; then echo "FAIL $fx: no snapshot"; rm -rf "$dir"; continue; fi
  f=$(printf '%s/%02d-%s.png' "$out" "$i" "$fx")
  cp "$src" "$f"
  w=$(sips -g pixelWidth "$f" | awk '/pixelWidth/ {print $2}')
  h=$(sips -g pixelHeight "$f" | awk '/pixelHeight/ {print $2}')
  # fit inside 90% of the canvas, keeping the aspect, then pad to the exact store size
  maxw=$((canvas_w * 9 / 10)); maxh=$((canvas_h * 9 / 10))
  if [ "$w" -gt "$maxw" ] || [ "$h" -gt "$maxh" ]; then
    if [ $((w * maxh)) -gt $((h * maxw)) ]; then sips --resampleWidth "$maxw" "$f" >/dev/null
    else sips --resampleHeight "$maxh" "$f" >/dev/null; fi
  fi
  # sips prints the pad colour's CGColor on stderr: show stderr only when the padding fails
  if ! sips -p "$canvas_h" "$canvas_w" --padColor "$pad" "$f" >/dev/null 2>"$dir/sips.err"; then
    echo "FAIL $fx: padding"; cat "$dir/sips.err"; rm -rf "$dir"; continue
  fi
  jpg="${f%.png}.jpg"
  if ! sips -s format jpeg -s formatOptions 95 "$f" --out "$jpg" >/dev/null; then
    echo "FAIL $fx: JPEG"; rm -rf "$dir"; continue
  fi
  rm -f "$f"
  echo "$(sips -g pixelWidth -g pixelHeight -g hasAlpha "$jpg" | awk '/pixel|hasAlpha/ {printf "%s ", $2}') $jpg (window ${w}x${h})"
  rm -rf "$dir"
done
