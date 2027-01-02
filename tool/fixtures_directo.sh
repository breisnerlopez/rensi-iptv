#!/bin/bash
# Regenera los clips de la batería de regresión del directo
# (test/fixtures/directo_1080i.ts, directo_720p.ts y directo_1080p2997.ts). Son sintéticos (carta de
# ajuste de ffmpeg y un tono): nada de ningún proveedor. Solo hace falta si se
# quieren cambiar; los que hay en el repositorio son los que usan las pruebas.
#
#   FFMPEG=/ruta/a/ffmpeg tool/fixtures_directo.sh
set -euo pipefail
cd "$(dirname "$0")/.."
FF=${FFMPEG:-ffmpeg}
comun=(-t 12 -c:v libx264 -preset slow -crf 38 -g 25 -keyint_min 25
  -sc_threshold 0 -bf 0 -c:a aac -b:a 24k -ac 1 -f mpegts -pat_period 0.5)
# 1080 entrelazado de verdad: H.264 con frame_mbs_only_flag=0.
"$FF" -v error -y -f lavfi -i "testsrc=s=1920x1080:r=25,format=yuv420p" \
  -f lavfi -i "sine=f=440:r=22050" -flags +ilme+ildct -x264opts tff=1 \
  "${comun[@]}" test/fixtures/directo_1080i.ts
# 720p progresivo.
"$FF" -v error -y -f lavfi -i "testsrc=s=1280x720:r=25,format=yuv420p" \
  -f lavfi -i "sine=f=660:r=22050" "${comun[@]}" test/fixtures/directo_720p.ts
ls -l test/fixtures/directo_1080i.ts test/fixtures/directo_720p.ts
# 1080p progresivo a 29,97 (la señal que pierde imágenes directo al plano).
"$FF" -v error -y -f lavfi -i "testsrc=s=1920x1080:r=30000/1001,format=yuv420p" \
  -f lavfi -i "sine=f=550:r=22050" -t 12.012 -c:v libx264 -preset slow -crf 38 \
  -g 30 -keyint_min 30 -sc_threshold 0 -bf 0 -c:a aac -b:a 24k -ac 1 \
  -f mpegts -pat_period 0.5 test/fixtures/directo_1080p2997.ts
ls -l test/fixtures/directo_1080p2997.ts
