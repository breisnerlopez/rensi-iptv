# shellcheck shell=bash
# Primitivas del humo en emulador (docs/CI.md). Se incluye con `.`.
# Solo habla con emuladores: nunca con una TV real.
set -euo pipefail
PKG=${QA_PKG:-info.breisner.rensi.iptv.qa}
ACT=$PKG/info.breisner.rensi.iptv.MainActivity
RCV=$PKG/info.breisner.rensi.iptv.QaCommandReceiver
PUERTO=${QA_PANEL_PORT:-8799}
PANEL=http://10.0.2.2:$PUERTO
RAIZ=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
SALIDA=${SALIDA:-$RAIZ/build/emu-smoke}
# Los ejecutores alojados son lentos y desiguales: multiplica todas las esperas.
ESCALA=${QA_ESCALA:-2}
mkdir -p "$SALIDA"

sh_() { adb -s "$S" shell "$@" </dev/null; }
front() { sh_ dumpsys activity activities | sed -n 's/.*ResumedActivity[:=] *ActivityRecord{[^ ]* [^ ]* \([^/ ]*\)\/.*/\1/p' | head -1; }
guard() { local f; f=$(front); [ "$f" = "$PKG" ] || { echo "en primer plano está «$f», no la app QA"; return 1; }; }
launch() { sh_ "am start -n $ACT $*" >/dev/null 2>&1; } # launch "--es qa_play 'movie|1001'"
order() { sh_ "am broadcast -n $RCV $*" >/dev/null; }    # order "--es qa_cmd state"
shot() { adb -s "$S" exec-out screencap -p >"$SALIDA/$1.png" </dev/null || true; }

# Balizas: `mark` fija el punto de partida; `beacons` da las posteriores (solo el JSON).
mark() { MARK=$(sh_ "date +%s.%N" | tr -d '\r' | cut -c1-14); }
beacons() { sh_ "logcat -d -v raw -T $MARK --uid=$QUID -s RENSI_QA" | tr -d '\r' | grep '^{' || true; }
expect() { # expect <regex> [segundos]: imprime la primera baliza que cumple
  local s=$((${2:-10} * ESCALA)) l t; t=$((SECONDS + s))
  while :; do
    l=$(beacons | grep -Em1 "$1" || true); [ -z "$l" ] || { echo "$l"; return 0; }
    [ $SECONDS -lt $t ] || { echo "sin baliza en $s s: $1"; return 1; }; sleep 0.5
  done
}
# Cierres de Java, nativos y «la aplicación no responde», desde MARK.
crashes() {
  sh_ "logcat -b crash -d -T $MARK" | grep -A12 -F "$PKG" || true
  sh_ "logcat -b system -d -T $MARK" | grep -F "ANR in $PKG" || true
}
declare -A KEYS=([arriba]=19 [abajo]=20 [izq]=21 [der]=22 [ok]=23 [atras]=4 [inicio]=3)
key() { guard && sh_ input keyevent "${KEYS[$1]:-$1}"; }

panel() { # panel [opciones de fake_panel.py]: lo arranca y espera a que conteste
  python3 "$RAIZ/scripts/fake_panel.py" --port "$PUERTO" "$@" >"$SALIDA/panel.log" 2>&1 &
  PANEL_PID=$!
  for _ in $(seq 20); do
    kill -0 $PANEL_PID 2>/dev/null || break
    curl -sf -o /dev/null "http://127.0.0.1:$PUERTO/player_api.php?username=q&password=q" && return
    sleep 0.5
  done
  echo "el panel falso no arrancó:"; cat "$SALIDA/panel.log"; return 1
}

PASO=0; FALLOS=0; RESUMEN=${GITHUB_STEP_SUMMARY:-/dev/null}
check() { # check <texto> <orden…>: ejecuta, apunta el resultado y guarda una captura
  local t=$1 o r t0=$SECONDS; shift
  PASO=$((PASO + 1))
  if o=$("$@" 2>&1); then r=ok; else r=FALLO; FALLOS=$((FALLOS + 1)); fi
  printf '  %-6s %s (%d s)\n' "$r" "$t" $((SECONDS - t0))
  echo "| $PASO | $t | $r | $((SECONDS - t0)) s |" >>"$RESUMEN"
  if [ $r = FALLO ]; then
    tail -15 <<<"$o" | cut -c1-300 | sed 's/^/           /'
    echo "::error title=Humo::$t"
  fi
  shot "$(printf %02d $PASO)-$r"
}
verdict() {
  if [ $FALLOS = 0 ]; then echo "VERDE"; printf '\n**VERDE**\n' >>"$RESUMEN"
  else echo "ROJO: $FALLOS fallo(s)"; printf '\n**ROJO: %d fallo(s)**\n' $FALLOS >>"$RESUMEN"; exit 1; fi
}
