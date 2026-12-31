#!/bin/bash
# qa-f7.1.sh <emulator-N> [carpeta de capturas]
# «TV en vivo» en un emulador con la app QA ya instalada: menús, ocultos, última
# emisora, reproducir, archivo y, sobre todo, cuántas peticiones llegan al panel.
# Panel falso propio (puerto 8791, 1 conexión, 3.000 canales, archivo de 7 días).
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
. "${QA_LIB:-/home/admin/rensi-work/bin/qa-lib.sh}"
qa_serial "${1:?serie del emulador}"; out=${2:-/tmp/qa-f7.1}; mkdir -p "$out"
# QA_APK=ruta: la instala ya con el emulador reservado (con QA_PKG si es otro paquete).
[ -z "${QA_APK:-}" ] || adb -s "$S" install -r -g "$QA_APK" >/dev/null 7>&-
PORT=8791; LOG=$out/panel.log
python3 "$here/fake_panel.py" --port $PORT --clips "$CLIPS" --live 3000 --archive 7 \
  --connections 1 --log >"$LOG" 2>&1 7>&- &
PANEL_PID=$!; trap 'kill $PANEL_PID 2>/dev/null || true' EXIT
sleep 1
count() { local n; n=$(tail -n +"$1" "$LOG" | grep -Ec "$2" || true); echo "$n"; }
here_() { echo $(($(wc -l <"$LOG") + 1)); }
between() { [ "$1" -ge "$2" ] && [ "$1" -le "$3" ] || { echo "$1 fuera de $2–$3"; return 1; }; }
most() { [ "$1" -le "$2" ] || { echo "$1 > $2"; return 1; }; }

mark; launch "--es qa_seed_xtream 'http://10.0.2.2:$PORT|qa|qa|Panel vivo'"
check "lista sembrada" expect '"e":"SEED","state":"done"' 90
sleep 4

# Inicio → raíl → TV en vivo. (La tecla TV no vale: el emulador se la queda.)
a=$(here_); key izq; sleep 1; for _ in 1 2 3; do key abajo; sleep 0.4; done; key ok; sleep 6; shot "$out/01-en-vivo.png"
check "al entrar: guía corta de lo que se ve (1–12)" between "$(count "$a" get_short_epg)" 1 12
check "al entrar: ningún vídeo abierto" most "$(count "$a" '/qa/qa/')" 0

key menu; sleep 1; shot "$out/02-menu-canal.png"; key atras; sleep 1
key der; sleep 1; shot "$out/03-ficha.png"; key atras; sleep 1

a=$(here_); for _ in $(seq 15); do key abajo; done; sleep 2; shot "$out/04-quince-abajo.png"
check "15 canales abajo: ningún vídeo" most "$(count "$a" '/qa/qa/')" 0

a=$(here_); mark; key ok; sleep 12; shot "$out/05-reproduce.png"
check "abrir un canal: se pide su vídeo, y solo ese" test "$(tail -n +"$a" "$LOG" | grep -o '/qa/qa/[0-9]*' | sort -u | wc -l)" = 1
check "abrir un canal: sin volver a pedir el catálogo" most "$(count "$a" 'get_(live|vod|series)')" 0
a=$(here_); key ch-; sleep 6; shot "$out/06-canal-siguiente.png"
check "cambiar de canal: un solo canal nuevo" test "$(tail -n +"$a" "$LOG" | grep -o '/qa/qa/[0-9]*' | sort -u | wc -l)" = 1
check "cambiar de canal: ≤ 1 guía corta" most "$(count "$a" get_short_epg)" 1
sleep 8
key atras; sleep 1; [ "$(front)" = "$PKG" ] && shot "$out/07-atras.png"
key atras; sleep 2; shot "$out/08-de-vuelta.png"
check "sin cierres" test -z "$(crashes)"
sheet "$out"; verdict
