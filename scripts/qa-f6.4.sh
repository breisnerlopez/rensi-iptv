#!/bin/bash
# F6.4 Descargas, de punta a punta en un emulador o una TV, con las teclas del
# mando: baja una película de un panel falso que admite UNA conexión, comprueba
# que ver otra la aparta y que sigue sola, mata la app a mitad, apaga el panel
# y ve la descarga sin red.
#
#   scripts/qa-f6.4.sh <serie-adb> <carpeta-de-clips> [apk-qa]
#
# Los clips se hacen con scripts/make_qa_clips.sh. Sin APK usa la app QA ya
# instalada. BORRA los datos de la app QA (nunca los de la real).
# Capturas y registros en ${QA_OUT:-build/qa-f6.4}. Sale con 0 si todo pasa.
set -uo pipefail
S=${1:?serie adb}; CLIPS=$(realpath "${2:?carpeta de clips}"); APK=${3:-}
PORT=${QA_PORT:-8811}
RATE=${QA_RATE:-6000000}                  # el primer clip tarda alrededor de 1 min
DECODER=${QA_DECODER:-}                   # hw_direct en emuladores sin GPU
P=info.breisner.rensi.iptv.qa
A=$P/info.breisner.rensi.iptv.MainActivity
R=$P/info.breisner.rensi.iptv.QaCommandReceiver
HERE=$(cd "$(dirname "$0")" && pwd)
OUT=${QA_OUT:-$HERE/../build/qa-f6.4}; mkdir -p "$OUT"
LOG=$OUT/logcat.txt; WIRE=$OUT/panel.txt; : >"$LOG"; : >"$WIRE"
PANEL=''; LOGGER=''; MARK=0
adb() { command adb -s "$S" "$@" </dev/null; }
cleanup() {
  [ -n "$PANEL" ] && kill "$PANEL" 2>/dev/null
  [ -n "$LOGGER" ] && kill "$LOGGER" 2>/dev/null
  adb reverse --remove tcp:"$PORT" >/dev/null 2>&1
}
trap cleanup EXIT
ok() { echo "OK    $*"; }
shot() { adb exec-out screencap -p >"$OUT/$1.png"; }
die() { echo "FALLO $*"; shot fallo; texts >"$OUT/fallo.txt"; exit 1; }
key() { adb shell input keyevent "$1"; sleep "${2:-1}"; }
mark() { MARK=$(wc -l <"$LOG"); }
since() { tail -n "+$((MARK + 1))" "$LOG"; }
wait_for() { # wait_for <segundos> <regex>: baliza posterior a `mark`
  local end=$((SECONDS + $1))
  while [ $SECONDS -lt $end ]; do since | grep -E "$2" | tail -1 | grep . && return 0; sleep 0.5; done
  return 1
}
wire() { # wire <segundos> <regex>: línea del panel
  local end=$((SECONDS + $1))
  while [ $SECONDS -lt $end ]; do grep -qE "$2" "$WIRE" && return 0; sleep 0.5; done
  return 1
}
cmd() { adb shell "am broadcast -n $R --es qa_cmd $1" >/dev/null; }
start() { adb shell "am start -n $A $*" >/dev/null; }
texts() { mark; cmd texts; wait_for 8 '"e":"CMD"' >/dev/null; since | grep '"e":"TEXTS"'; }
see() { # see <segundos> <regex>: algo escrito en pantalla
  local end=$((SECONDS + $1))
  while [ $SECONDS -lt $end ]; do texts | grep -qE "$2" && return 0; sleep 1; done
  return 1
}
focus() { mark; cmd state; wait_for 6 '"e":"STATE"'; }
seek() { # seek <regex> <teclas…>: pulsa hasta que el foco lo diga
  local want=$1 k; shift
  focus | grep -qE "$want" && return 0
  for k in "$@"; do key "$k" 1; focus | grep -qE "$want" && return 0; done
  return 1
}

[ -z "$APK" ] || adb install -r "$APK" >/dev/null || { echo "no se instala"; exit 1; }
adb shell pm clear $P | grep -q Success || { echo "la app QA no está instalada"; exit 1; }
adb shell pm grant $P android.permission.POST_NOTIFICATIONS 2>/dev/null
python3 "$HERE/fake_panel/limited_panel.py" --clips "$CLIPS" --port "$PORT" \
  --max-connections 1 --rate "$RATE" >"$WIRE" 2>&1 & PANEL=$!
sleep 1; kill -0 "$PANEL" 2>/dev/null || { echo "el puerto $PORT está ocupado: usa QA_PORT"; exit 1; }
adb reverse tcp:"$PORT" tcp:"$PORT" >/dev/null || { echo "adb reverse"; exit 1; }
command adb -s "$S" logcat -T 1 -v raw -s RENSI_QA >>"$LOG" 2>/dev/null & LOGGER=$!
size=$(stat -c %s "$(find "$CLIPS" -maxdepth 1 -type f | sort | head -1)")

mark
start "${DECODER:+--es qa_decoder $DECODER} --es qa_pref 'dl_tv_preview=true' --es qa_seed_xtream 'http://127.0.0.1:$PORT|qa|qa|Panel QA'"
wait_for 120 '"e":"SEED","state":"done"' >/dev/null || die "siembra"
ok "panel sembrado"

start "--es qa_cmd locale --es qa_arg es"; sleep 2
start "--es qa_open 'movie|1001'"; sleep 6
# El botón de la ficha es solo un icono: se reconoce por ser cuadrado y no estar
# en el borde (ahí está la flecha de volver).
seek 'escargar|"rect":\[[1-9][0-9]{2},[0-9]+,(4[0-9]|5[0-9]),(4[0-9]|5[0-9])\]' 19 21 21 22 22 22 || die "no hay botón de descargar en la ficha"
shot 1-ficha
key 23 3
wire 20 'EMPIEZA /movie/qa/qa/1001' || die "la película no se pidió al panel"
ok "la película baja"
sleep 6; shot 2-anillo
adb shell dumpsys activity services $P | grep -q SystemForegroundService && ok "con servicio en primer plano"

mark
start "--es qa_play 'movie|1002'"
wire 15 'ACABA /movie/qa/qa/1001' || die "ver otra película no apartó la descarga"
ok "al reproducir, la descarga suelta la única conexión"
wait_for 30 '"e":"PLAYER".*"state":"first_frame"' >/dev/null || die "el vídeo no se ve (¿falta el enganche yieldTo en el reproductor?)"
grep -q 'EXCESO' "$WIRE" && die "el vídeo y la descarga coincidieron en el proveedor"
grep 'EMPIEZA' "$WIRE" | grep -vqE '/(1001|1002)\.' && die "el reproductor saltó de título"
ok "el vídeo pedido se ve, sin coincidir con la descarga"
sleep 3
cmd stop
end=$((SECONDS + 40))
until [ "$(grep -c 'EMPIEZA /movie/qa/qa/1001' "$WIRE")" -ge 2 ]; do
  [ $SECONDS -lt $end ] || die "la descarga no siguió al cerrar el vídeo"; sleep 1
done
grep 'EMPIEZA /movie/qa/qa/1001' "$WIRE" | tail -1 | grep -qE 'desde=[1-9]' || die "empezó de cero"
ok "al cerrarlo, sigue donde iba"

sleep 5
adb shell am force-stop $P; sleep 3
n=$(grep -c 'EMPIEZA /movie/qa/qa/1001' "$WIRE")
mark; start ""
end=$((SECONDS + 60))
until [ "$(grep -c 'EMPIEZA /movie/qa/qa/1001' "$WIRE")" -gt "$n" ]; do
  [ $SECONDS -lt $end ] || die "tras matar la app, la descarga no siguió"; sleep 1
done
ok "tras matar la app, sigue sola"

end=$((SECONDS + size / RATE * 3 + 300))   # el túnel de adb va a unos 3 MB/s
until wire 1 "EMPIEZA /movie/qa/qa/1001.* desde=[0-9]+" && \
      [ "$(grep -c 'EMPIEZA /movie/qa/qa/1001' "$WIRE")" = "$(grep -c 'ACABA /movie/qa/qa/1001' "$WIRE")" ]; do
  [ $SECONDS -lt $end ] || die "la descarga no termina"; sleep 2
done
sleep 5
last=$(grep '/movie/qa/qa/1001' "$WIRE" | tail -2)
from=$(sed -n 's/.*desde=\([0-9]*\).*/\1/p' <<<"$last"); got=$(sed -n 's/.*bytes=\([0-9]*\).*/\1/p' <<<"$last")
[ $((from + got)) -ge "$size" ] || die "la última conexión no llegó al final ($from + $got de $size)"
ok "descarga completa ($size bytes)"
kill $PANEL; wait $PANEL 2>/dev/null; PANEL=''
adb reverse --remove tcp:"$PORT" >/dev/null 2>&1
ok "panel apagado"

# Mi lista → Descargas; si esta versión aún no tiene ahí la entrada, por Ajustes.
rail() { # rail <regex>: abre una sección del riel desde el contenido
  seek '"rect":\[-?([0-9]|[1-3][0-9]),' 21 21 21 21 21 21 21 21 || return 1
  seek "$1" 19 19 19 19 19 19 20 20 20 20 20 20 20 && key 23 3
}
many() { local i; for i in $(seq "$2"); do printf '%s ' "$1"; done; }
cmd stop; sleep 3
{ rail '"text":"(Mi lista|My List)"' && seek 'escargas|Downloads' 22 19 20 22 22; } || {
  rail '"text":"(Ajustes|Settings)"' && key 22 1 && seek '"text":"[^"]*(Descargas|Downloads)' $(many 20 45)
} || die "no se llega a Descargas desde el menú"
key 23 3
see 8 'vista previa|preview' || die "no se abre Descargas"
shot 3-descargas
seek '"text":"[^"]*(MB|GB)' 20 20 20 || die "la descarga no está en la lista"
mark
key 23 1
wait_for 40 '"e":"PLAYER".*"state":"first_frame"' >/dev/null || die "no hay imagen con el panel apagado"
ok "se ve con el panel apagado"
sleep 6; shot 4-reproductor
since | grep '"state":"stats"' | tail -1 | cut -c1-260
# El reproductor pide dos ATRÁS seguidos; el primero puede solo quitar los controles.
back() { adb shell "input keyevent 4; sleep 0.6; input keyevent 4"; }
back; see 4 'vista previa|preview' || { back; see 6 'vista previa|preview'; } || die "ATRÁS no vuelve a Descargas"
ok "ATRÁS vuelve a Descargas"
echo "      rechazos del proveedor en toda la prueba: $(grep -c EXCESO "$WIRE")"
echo "VERDE · capturas en $OUT"
