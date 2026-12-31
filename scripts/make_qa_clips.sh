#!/usr/bin/env bash
# Clips sintéticos para `fake_panel.py --clips DIR` (carta con contador y tono).
# Sin red ni contenido ajeno. Los clips no se suben al repo.
#
#   scripts/make_qa_clips.sh DIR        # FFMPEG=/ruta/ffmpeg si no está en PATH
#
#   c1  H.264 1080p24, 2 pistas AAC, mp4, 10 min
#   c2  H.264 1722x720, mp4, 3 min
#   c3  HEVC 1080p24, AAC + AC-3 5.1, 2 subtítulos (srt, ass), mkv, 10 min
#   c4  HEVC Main10 2160p24 SDR, mkv, 1 min
#   c5  MPEG-TS H.264 720p50, 5 min
#   c6  HEVC 2656x1072 23,976 píxel 80:83, 2 AAC, 2 ASS, mkv, 4 min (sonda S4e)
#   c9  H.264 1080p24, E-AC-3 5.1, mkv, 1 min        (sonido, S5)
#   c10 H.264 1080p24, DTS 5.1, mkv, 1 min
#   c11 H.264 720p24, AC-3 5.1 «paseo de canales»: suena uno cada vez, 2 s, en el
#       orden FL FR C LFE SL SR, 5 vueltas, mkv, 1 min
set -euo pipefail
dir=${1:?uso: make_qa_clips.sh DIR}
ff=${FFMPEG:-ffmpeg}
mkdir -p "$dir"

src() { echo "-f lavfi -i testsrc2=size=$1:rate=$2:duration=$3"; }
tone() { echo "-f lavfi -i sine=frequency=$1:duration=$2:sample_rate=48000"; }
make() {
  local name=$1; shift
  [ -s "$dir/$name" ] && { echo "ya existe $name"; return; }
  # Temporal con la misma extensión: ffmpeg deduce de ella el contenedor.
  "$ff" -y -nostdin -loglevel error "$@" "$dir/.tmp-$name"
  mv "$dir/.tmp-$name" "$dir/$name"
  echo "hecho $name"
}
h264="-c:v libx264 -preset veryfast -crf 24 -pix_fmt yuv420p -g 48"
h265="-c:v libx265 -preset ultrafast -crf 28 -x265-params log-level=error"

subs=$(mktemp -d); trap 'rm -rf "$subs"' EXIT
for i in $(seq 0 119); do
  s=$((i * 5)); e=$((s + 4))
  printf '%d\n00:%02d:%02d,000 --> 00:%02d:%02d,000\nSubtítulo %d · ñ á ¿?\n\n' \
    $((i + 1)) $((s / 60)) $((s % 60)) $((e / 60)) $((e % 60)) $((i + 1))
done >"$subs/s.srt"

# shellcheck disable=SC2046,SC2086  # las opciones van sin comillas a propósito
{
make c1-h264-1080p24.mp4 $(src 1920x1080 24 600) $(tone 440 600) $(tone 880 600) \
  -map 0:v -map 1:a -map 2:a $h264 -c:a aac -ac 2 \
  -metadata:s:a:0 language=spa -metadata:s:a:1 language=eng -movflags +faststart
make c2-h264-720p24.mp4 $(src 1722x720 24 180) $(tone 440 180) \
  $h264 -c:a aac -ac 2 -movflags +faststart
make c3-hevc-1080p24.mkv $(src 1920x1080 24 600) $(tone 440 600) $(tone 880 600) \
  -i "$subs/s.srt" -map 0:v -map 1:a -map 2:a -map 3:s -map 3:s $h265 -pix_fmt yuv420p \
  -c:a:0 aac -ac:a:0 2 -c:a:1 ac3 -ac:a:1 6 -c:s:0 srt -c:s:1 ass \
  -metadata:s:a:0 language=spa -metadata:s:a:1 language=eng \
  -metadata:s:s:0 language=spa -metadata:s:s:1 language=eng
make c4-hevc10-2160p24.mkv $(src 3840x2160 24 60) $(tone 440 60) \
  $h265 -pix_fmt yuv420p10le -c:a aac -ac 2
make c5-h264-720p50.ts $(src 1280x720 50 300) $(tone 440 300) \
  $h264 -c:a aac -ac 2
# Grano para que el flujo pese como el de una película (~8 Mb/s).
make c6-hevc-2656x1072p24.mkv $(src 2656x1072 24000/1001 240) $(tone 440 240) $(tone 880 240) \
  -i "$subs/s.srt" -map 0:v -map 1:a -map 2:a -map 3:s -map 3:s \
  -vf noise=alls=12:allf=t,setsar=80/83 -c:v libx265 -preset ultrafast -b:v 8M \
  -x265-params log-level=error -pix_fmt yuv420p -c:a aac -ac 2 -c:s ass -t 240 \
  -metadata:s:a:0 language=spa -metadata:s:a:1 language=eng \
  -metadata:s:s:0 language=spa -metadata:s:s:1 language=eng
paseo() { # un tono por canal, solo durante su turno de 2 s de cada 12
  local e="" i f; for i in 0 1 2 3 4 5; do f=1000; [ $i = 3 ] && f=60
    e+="${e:+|}0.25*sin(2*PI*$f*t)*eq(floor(mod(t\\,12)/2)\\,$i)"; done
  echo "-f lavfi -i aevalsrc=exprs=$e:c=5.1(side):s=48000:d=60"
}
make c9-h264-eac3-51.mkv $(src 1920x1080 24 60) $(tone 440 60) $h264 -c:a eac3 -ac 6
make c10-h264-dts-51.mkv $(src 1920x1080 24 60) $(tone 440 60) \
  $h264 -af "aformat=channel_layouts=5.1(side)" -c:a dca -strict -2
make c11-h264-ac3-paseo.mkv $(src 1280x720 24 60) $(paseo) $h264 -c:a ac3 -b:a 448k
}
