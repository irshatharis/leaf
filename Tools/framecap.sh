#!/bin/zsh
# Records the screen while a command runs and keeps only the frames that changed, as numbered PNGs plus a contact
# sheet, so a flash or flicker during launch or a note opening can be seen frame by frame. It records the whole
# screen, so bring the window being checked to the front first; the recording itself is deleted.
# Usage: Tools/framecap.sh <out dir> <seconds> <command...>
set -eu
out=$1 secs=$2; shift 2
rm -rf "$out"; mkdir -p "$out"
screencapture -v -V "$secs" -x "$out/screen.mov" &
rec=$!
sleep 0.6
"$@"
wait $rec
ffmpeg -loglevel error -i "$out/screen.mov" -vf "mpdecimate=hi=200:lo=100:frac=0.01,scale=960:-2" -fps_mode vfr "$out/f%03d.png"
n=$(ls "$out"/f*.png | wc -l | tr -d ' ')
ffmpeg -loglevel error -pattern_type glob -i "$out/f*.png" -vf "scale=480:-2,tile=4x$(( (n + 3) / 4 )):padding=4" -frames:v 1 "$out/sheet.png"
ffprobe -loglevel error -select_streams v -show_entries frame=pts_time -of csv=p=0 \
  -f lavfi "movie=$out/screen.mov,mpdecimate=hi=200:lo=100:frac=0.01" > "$out/times.txt" 2>/dev/null || true
rm -f "$out/screen.mov"
echo "$n distinct frames in $out (sheet.png, times.txt)"
