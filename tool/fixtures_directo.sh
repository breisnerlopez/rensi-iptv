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
# El sonido de cada clip dura EXACTAMENTE lo que su vídeo, para que el bucle
# no acumule nada (ni colchón de más ni desfase entre sonido e imagen):
#   25 c/s:    300 imágenes = 12 s      = 375 tramas AAC a 32 kHz
#   29,97 c/s: 640 imágenes = 21,3547 s = 1001 tramas AAC a 48 kHz
# Vídeo y sonido se codifican por separado, cada uno con su cuenta exacta, y
# se unen sin recodificar. (ffmpeg añade una trama de cebado al sonido: por
# eso se piden 374 y 1000.) Lo comprueba proveedor_simulado_test.dart.
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
clip() { # salida  fuente  imágenes  Hz  tono  tramas  [opciones de vídeo…]
  local salida=$1 fuente=$2 imagenes=$3 hz=$4 tono=$5 tramas=$6; shift 6
  "$FF" -v error -y -f lavfi -i "$fuente" "$@" -c:v libx264 -preset slow \
    -crf 38 -sc_threshold 0 -bf 0 -frames:v "$imagenes" "$tmp/v.nut"
  "$FF" -v error -y -f lavfi -i "sine=f=$tono:r=$hz" -c:a aac -b:a 24k -ac 1 \
    -frames:a "$tramas" "$tmp/a.nut"
  "$FF" -v error -y -i "$tmp/v.nut" -i "$tmp/a.nut" -map 0:v -map 1:a -c copy \
    -f mpegts -pat_period 0.5 -pes_payload_size 0 "$salida"
  ls -l "$salida"
}
# 1080 entrelazado de verdad: H.264 con frame_mbs_only_flag=0.
clip test/fixtures/directo_1080i.ts "testsrc=s=1920x1080:r=25,format=yuv420p" \
  300 32000 440 374 -flags +ilme+ildct -x264opts tff=1 -g 25 -keyint_min 25
# 720p progresivo.
clip test/fixtures/directo_720p.ts "testsrc=s=1280x720:r=25,format=yuv420p" \
  300 32000 660 374 -g 25 -keyint_min 25
# 1080p progresivo a 29,97 (la señal que pierde imágenes directo al plano).
clip test/fixtures/directo_1080p2997.ts \
  "testsrc=s=1920x1080:r=30000/1001,format=yuv420p" 640 48000 550 1000 \
  -g 30 -keyint_min 30
