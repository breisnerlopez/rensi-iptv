#!/bin/bash
# make_sound_clips.sh <carpeta>     Clips sintéticos para medir el sonido (docs/QA.md, «Sonido»).
#   medida-51.mkv    30 s, un tono por canal; pistas 1 E-AC-3 5.1, 2 AC-3 5.1, 3 DTS 5.1 y 4 AAC estéreo
#   medida-sync.mkv  60 s, destello y pitido a la vez cada segundo; pistas 1 AAC estéreo, 2 E-AC-3 5.1 (pitido en el centro) y 3 FLAC, sin retraso de códec
# Las frecuencias son las de lib/qa/qa_sound_math.dart. FFMPEG=… para usar otro ffmpeg.
set -euo pipefail
out=${1:?carpeta}; ff=${FFMPEG:-ffmpeg}; mkdir -p "$out"
q=(-hide_banner -loglevel error -y)
cinco() { # frecuencia del frontal izquierdo → 5.1 (FL FR FC LFE SL SR), cada canal a −20 dB
  echo "aevalsrc='0.1*sin(2*PI*$1*t)|0.1*sin(2*PI*800*t)|0.1*sin(2*PI*1100*t)|0.1*sin(2*PI*60*t)|0.1*sin(2*PI*1700*t)|0.1*sin(2*PI*2300*t)':c=5.1(side):s=48000:d=30"
}
x264=(-c:v libx264 -preset veryfast -profile:v high -pix_fmt yuv420p -g 25)
"$ff" "${q[@]}" -f lavfi -i "smptebars=s=1280x720:r=25:d=30" \
  -f lavfi -i "$(cinco 500)" -f lavfi -i "$(cinco 560)" -f lavfi -i "$(cinco 620)" \
  -f lavfi -i "aevalsrc='0.1*sin(2*PI*3000*t)|0.1*sin(2*PI*3500*t)':c=stereo:s=48000:d=30" \
  -map 0:v -map 1:a -map 2:a -map 3:a -map 4:a "${x264[@]}" \
  -c:a:0 eac3 -b:a:0 640k -c:a:1 ac3 -b:a:1 448k -c:a:2 dca -strict -2 -b:a:2 1509k -c:a:3 aac -b:a:3 192k \
  -metadata:s:a:0 language=spa -metadata:s:a:1 language=eng -metadata:s:a:2 language=fra -metadata:s:a:3 language=por \
  "$out/medida-51.mkv"
# El destello empieza en el fotograma 12 de cada segundo (0,48 s) y dura 3.
p="if(between(mod(t\,1)\,0.48\,0.5999)\,0.4*sin(2*PI*1000*t)\,0)"
"$ff" "${q[@]}" -f lavfi -i "color=black:s=1280x720:r=25:d=60,drawbox=c=white:t=fill:enable='between(mod(n\,25)\,12\,14)'" \
  -f lavfi -i "aevalsrc='$p|$p':c=stereo:s=48000:d=60" \
  -f lavfi -i "aevalsrc='0|0|$p|0|0|0':c=5.1(side):s=48000:d=60" \
  -map 0:v -map 1:a -map 2:a -map 1:a "${x264[@]}" -c:a:0 aac -b:a:0 192k -c:a:1 eac3 -b:a:1 640k -c:a:2 flac \
  -metadata:s:a:0 language=spa -metadata:s:a:1 language=eng -metadata:s:a:2 language=fra "$out/medida-sync.mkv"
ls -l "$out"
