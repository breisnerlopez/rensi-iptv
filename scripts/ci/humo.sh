#!/bin/bash
# humo.sh <apk> <carpeta de clips> [serie]
# Humo de la app QA en un emulador de Android TV: arranque, siembra, foco, fichas,
# reproducción encadenada, salir y volver, y cierres. Detalle en docs/CI.md.
#   SALIDA=dir          capturas y logcat (por defecto build/emu-smoke)
#   FORZAR_FALLO=true   panel sin vídeos y cierre provocado: tiene que salir ROJO
. "$(dirname "$0")/lib.sh"
APK=${1:?falta el APK}; CLIPS=${2:?falta la carpeta de clips}; S=${3:-emulator-5554}
[[ $S == emulator-* ]] || { echo "solo emuladores (emulator-*): $S" >&2; exit 2; }
FORZAR=${FORZAR_FALLO:-false}

trap 'kill $(jobs -p) 2>/dev/null || true' EXIT
adb -s "$S" logcat -G 16M
adb -s "$S" logcat -b main,system,crash -v threadtime >"$SALIDA/logcat.txt" &
if [ "$FORZAR" = true ]; then echo "FALLO FORZADO: panel sin vídeos y cierre provocado"; panel
else panel --clips "$CLIPS"; fi

adb -s "$S" uninstall "$PKG" >/dev/null 2>&1 || true
adb -s "$S" install -g "$APK" # -g: sin diálogos de permisos encima de la app
QUID=$(sh_ "pm list packages -U $PKG" | tr -d '\r' | sed -n "s/^package:$PKG uid://p")
[ -n "$QUID" ] || { echo "la app QA no quedó instalada" >&2; exit 1; }
printf '| # | Paso | Resultado | Tiempo |\n|---|---|---|---|\n' >>"$RESUMEN"

siembra() { launch "--es qa_seed_xtream '$PANEL|qa|qa|Panel QA' --es qa_decoder hw_direct"
  expect '"e":"SEED","state":"(done|error)"' 60 | grep '"done"'; }
foco() { sleep 2; key abajo && expect '"e":"FOCUS"' 8; }
abre() { launch "--es qa_open '$1'"; expect '"e":"CMD","cmd":"QaOpen","ok":true' 15 && sleep 2; }
ve() { launch "--es qa_play '$1'"; expect '"state":"first_frame"' 25 && sleep 2; }
# Salir de verdad (destruye el motor de Flutter) con el proceso vivo: desde Inicio,
# ATRÁS va al menú, pide confirmar y sale. Algunas pulsaciones de margen.
sal() {
  local _; for _ in 1 2 3 4 5 6; do key atras || break; sleep 1; done
  sleep 2; [ "$(front)" != "$PKG" ] || { echo "la app sigue en primer plano tras 6 ATRÁS"; return 1; }
}
sincierres() { local c; c=$(crashes); [ -z "$c" ] || { echo "$c"; return 1; }; }

mark; T0=$MARK
launch; check "arranque (READY)" expect '"e":"READY"' 45
mark; check "siembra del panel falso" siembra
check "Inicio con catálogo" expect '"e":"HOME"' 20
mark; check "la cruceta mueve el foco" foco
mark; check "ficha de película" abre 'movie|1001'
mark; check "ficha de serie" abre 'series|5001'
mark; check "película H.264 (mp4)" ve 'movie|1001'
mark; check "2ª reproducción, mismo proceso: HEVC (mkv)" ve 'movie|1003'
mark; check "3ª reproducción: episodio" ve 'episode|5001|1|2'
mark; check "4ª reproducción: canal en directo (TS)" ve 'live|9005'
[ "$FORZAR" != true ] || { sh_ am crash "$PKG" || true; sleep 5; launch; sleep 5; }
order "--es qa_cmd stop"; sleep 4
pid=$(sh_ pidof "$PKG" || true)
check "salir con ATRÁS" sal
mark; check "volver y reproducir" ve 'movie|1001'
[ "$(sh_ pidof "$PKG" || true)" = "$pid" ] && echo "         (mismo proceso)" || echo "         (proceso nuevo)"
MARK=$T0
check "sin cierres ni bloqueos" sincierres
n=$(beacons | grep -c '"e":"ERROR"' || true)
[ "$n" = 0 ] || echo "::warning title=Humo::$n excepción(es) de Flutter en las balizas (informativo, ver logcat)"
beacons >"$SALIDA/balizas.jsonl"
order "--es qa_cmd stop" || true
verdict
