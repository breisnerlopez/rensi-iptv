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
# Solo H.264: el emulador tarda 8 s o más con HEVC de 10 bits y 4K.
mkdir -p "$out/clips"; ln -sf "$CLIPS"/*h264* "$out/clips/"
PORT=8791; LOG=$out/panel.log
python3 "$here/fake_panel.py" --port $PORT --clips "$out/clips" --live 3000 --archive 7 \
  --connections 1 --log >"$LOG" 2>&1 7>&- &
PANEL_PID=$!; trap 'kill $PANEL_PID 2>/dev/null || true' EXIT
sleep 1
count() { local n; n=$(tail -n +"$1" "$LOG" | grep -Ec "$2" || true); echo "$n"; }
here_() { echo $(($(wc -l <"$LOG") + 1)); }
between() { [ "$1" -ge "$2" ] && [ "$1" -le "$3" ] || { echo "$1 fuera de $2–$3"; return 1; }; }
most() { [ "$1" -le "$2" ] || { echo "$1 > $2"; return 1; }; }

from() { tail -n +"$1" "$LOG"; }                                # lo pedido desde esa línea
videos() { from "$1" | grep -oE '/qa/qa/([0-9]+/[^/]+/)?[0-9]+' | sort -u | wc -l; }
peak() { from "$1" | sed -n 's/^STREAMS //p' | sort -n | tail -1; }
num() { echo "  nº     $1"; printf '%s\n' "$1" >>"$out/cuentas.txt"; }
sees() { mark; order "--es qa_cmd texts"; expect "\"e\":\"TEXTS\".*($1)" 6; }
back_to_list() { for _ in 1 2 3 4; do key atras; sleep 1.5; sees 'Filter channels|Filtrar canales' >/dev/null 2>&1 && return 0; done; return 1; }
: >"$out/cuentas.txt"; rm -f "$out"/[0-9]*.png

# De cero: la guía corta se guarda 30 min en memoria y la app retoma la sección
# donde se dejó; las dos cosas falsean las cuentas. En el paquete QA compartido
# no se borran datos: solo se cierra.
if [ "$PKG" = info.breisner.rensi.iptv.qa ]; then sh_ am force-stop "$PKG"; else sh_ pm clear "$PKG" >/dev/null; fi; sleep 1
mark; launch "--es qa_decoder software --es qa_seed_xtream 'http://10.0.2.2:$PORT|qa|qa|Panel vivo'"
check "lista sembrada" expect '"e":"SEED","state":"done"' 90
sleep 5

# Inicio → raíl → TV en vivo. (La tecla TV no vale: el emulador se la queda.)
a=$(here_); key izq; sleep 1; for _ in 1 2 3; do key abajo; sleep 0.4; done; key ok; sleep 6; shot "$out/01-en-vivo.png"
check "está en En vivo" sees 'Filter channels|Filtrar canales'
n=$(count "$a" get_short_epg); num "entrar en En vivo: $n guías cortas, $(videos "$a") vídeos, $(count "$a" 'get_(live|vod|series)') catálogos"
check "entrar: guías cortas 1–12" between "$n" 1 12
check "entrar: ningún vídeo ni catálogo" test "$(videos "$a")$(count "$a" 'get_(live|vod|series)')" = 00

key menu; sleep 1; shot "$out/02-menu-canal.png"; check "MENÚ abre el del canal" sees 'Hide channel|Ocultar canal'
key atras; sleep 1; key der; sleep 1; shot "$out/03-ficha.png"; key atras; sleep 1

a=$(here_); for _ in $(seq 15); do key abajo; done; sleep 2; shot "$out/04-quince-abajo.png"
num "bajar 15 canales: $(count "$a" get_short_epg) guías cortas, $(videos "$a") vídeos"
check "bajar 15 canales: ningún vídeo, ≤ 27 guías" test "$(videos "$a")" = 0 -a "$(count "$a" get_short_epg)" -le 27

# Tres cambios de categoría, parándose en cada una.
key izq; sleep 1
for c in 1 2 3; do
  a=$(here_); key abajo; sleep 4; n=$(count "$a" get_short_epg)
  num "categoría $c: $n guías cortas, $(videos "$a") vídeos, $(count "$a" 'get_(live|vod|series)') catálogos"
  check "categoría $c: ≤ 12 guías y nada más" test "$n" -le 12 -a "$(videos "$a")" = 0 -a "$(count "$a" 'get_(live|vod|series)')" = 0
done
shot "$out/05-categoria.png"; key der; sleep 1

a=$(here_); mark; key ok
check "abrir un canal: sale imagen" expect '"e":"PLAYER","state":"first_frame"' 25
sleep 3; shot "$out/06-reproduce.png"
num "abrir un canal: $(videos "$a") vídeos, $(count "$a" get_short_epg) guías cortas, máx. $(peak "$a") a la vez"
check "abrir un canal: solo su vídeo" test "$(videos "$a")" = 1

a=$(here_); seen=0; for _ in $(seq 10); do
  b=$(here_); mark; key ch+; sleep 1.5; id=$(from "$b" | grep -oE '/qa/qa/[0-9]+' | tail -1 | cut -d/ -f4)
  l=$(expect "\"state\":\"first_frame\".*\"id\":\"${id:-x}\"" 20 2>/dev/null) && { seen=$((seen+1)); echo "  canal $id: imagen a los $(grep -oE '"ms":[0-9]+' <<<"$l" | head -1 | cut -d: -f2) ms (emulador)"; }
  sleep 2
done; shot "$out/07-zapping.png"
n=$(count "$a" get_short_epg)
num "zapping, 10 canales parándose: $(videos "$a") vídeos, $n guías cortas, $(count "$a" 'get_(live|vod|series)') catálogos, máx. $(peak "$a") a la vez"
num "zapping: $seen de 10 canales con imagen"
check "zapping de 10: los 10 dan imagen" test "$seen" = 10
check "zapping de 10: 10 vídeos, ≤ 10 guías, sin catálogo" test "$(videos "$a")" = 10 -a "$n" -le 10 -a "$(count "$a" 'get_(live|vod|series)')" = 0
check "zapping de 10: nunca dos canales a la vez (cuenta de 1 conexión)" test "$(peak "$a")" -le 1

a=$(here_); sh_ input keyevent 166 166 166 166 166 166 166 166 166 166; sleep 5
num "10 CH+ seguidos: $(videos "$a") vídeos, $(count "$a" get_short_epg) guías cortas"
check "10 CH+ seguidos: ≤ 2 vídeos" test "$(videos "$a")" -le 2
sleep 8; check "ATRÁS vuelve a la lista" back_to_list; shot "$out/08-de-vuelta.png"

# Archivo. En el panel falso lo tiene un canal de cada tres: se busca bajando.
shows_archive() { for _ in 1 2 3; do key menu; sleep 1.5; sees 'Watch from earlier|Ver desde hace' >/dev/null 2>&1 && return 0; key atras; sleep 1; key abajo; sleep 2.5; done; return 1; }
check "un canal con archivo lo ofrece" shows_archive; shot "$out/09-menu-archivo.png"
a=$(here_); mark; key abajo; sleep 0.4; key abajo; sleep 0.4; key ok
check "«desde el principio»: sale imagen" expect '"e":"PLAYER","state":"first_frame"' 25
sleep 3; shot "$out/10-desde-el-principio.png"
u=$(from "$a" | grep -oE '/timeshift/qa/qa/[0-9]+/[^/]+/[0-9]+' | head -1); num "archivo pedido: ${u:-ninguno}"
right_time() { # el programa del panel empezó hace 22 min y dura 75
  local min when; min=$(cut -d/ -f5 <<<"$u"); when=$(cut -d/ -f6 <<<"$u" | sed -E 's/:([0-9]+)-([0-9]+)$/ \1:\2/')
  local d=$(( $(date -u +%s) - $(date -u -d "$when" +%s) )); echo "minutos=$min hace=${d}s"; [ "$min" = 75 ] && [ $d -gt 1200 ] && [ $d -lt 1700 ]; }
check "archivo: hora del panel y duración correctas" right_time
check "ATRÁS del archivo vuelve a la lista" back_to_list; shot "$out/11-tras-archivo.png"
check "sin cierres" test -z "$(crashes)"
sheet "$out"; verdict
