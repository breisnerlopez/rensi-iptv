#!/bin/bash
# clips.sh <carpeta>   Clips cortos para el humo, en el orden de make_qa_clips.sh
# (el panel los reparte por nombre: 1001 → c1, 1002 → c2, 1003 → c3, 9005 → c5).
# A 480p y 90 s: el emulador decodifica por software y aquí no se mide fluidez.
set -euo pipefail
d=${1:?uso: clips.sh <carpeta>}; mkdir -p "$d"
haz() { # haz <nombre> <cuadros/s> <opciones de vídeo…>
  local n=$1 f=$2; shift 2
  [ -s "$d/$n" ] && return
  ffmpeg -y -nostdin -loglevel error -f lavfi -i "testsrc2=size=854x480:rate=$f:duration=90" \
    -f lavfi -i "sine=frequency=440:duration=90:sample_rate=48000" \
    "$@" -pix_fmt yuv420p -g "$f" -c:a aac -ac 2 "$d/$n"
}
h264="-c:v libx264 -preset ultrafast -crf 28"
h265="-c:v libx265 -preset ultrafast -crf 30 -x265-params log-level=error"
# shellcheck disable=SC2086  # las opciones van sin comillas a propósito
{
  haz c1-h264.mp4 24 $h264 -movflags +faststart
  haz c2-h264.mp4 24 $h264 -movflags +faststart
  haz c3-hevc.mkv 24 $h265
  haz c4-hevc.mkv 24 $h265
  haz c5-h264.ts 25 $h264
}
ls -l "$d"
