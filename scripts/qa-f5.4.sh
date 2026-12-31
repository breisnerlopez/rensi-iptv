#!/bin/bash
# Descubrimiento (F5.4): «Siguiente por ver», nuevos episodios, similares y saga.
#
#   scripts/qa-f5.4.sh                       sin emulador: simulado y tests
#   scripts/qa-f5.4.sh <serie de adb> [apk]  además, en la app QA (docs/QA.md)
#
# La parte del emulador necesita el Inicio con las filas enganchadas y el panel
# falso con clips largos: python3 scripts/fake_panel.py --clips ~/clips
# Borra las listas y los ajustes de la app QA.
#
# Variables: RUN (delante de flutter, p. ej. un semáforo), TMDB_LIVE_KEY (clave
# real: añade cinco peticiones a TMDb; no se escribe en ningún sitio), QA_PKG,
# QA_PANEL_PORT (8799), QA_TMDB_PORT (8797).
set -uo pipefail
cd "$(dirname "$0")/.."
S=${1:-}; APK=${2:-}; RUN=${RUN:-}
PORT=${QA_PANEL_PORT:-8799}; TPORT=${QA_TMDB_PORT:-8797}
TMDB=http://127.0.0.1:$TPORT
TMP=$(mktemp -d); SIM=
trap '[ -z "$SIM" ] || kill "$SIM" 2>/dev/null; rm -rf "$TMP"' EXIT
FAILED=0
ok() { echo "  ok     $*"; }
bad() { echo "  FALLO  $*"; FAILED=$((FAILED + 1)); }
has() { grep -q "$2" <<<"$1" && ok "$3" || bad "$3"; }

echo "TMDb simulado"
dart run scripts/fake_panel/tmdb_server.dart --port "$TPORT" >"$TMP/tmdb.log" 2>&1 & SIM=$!
for _ in $(seq 60); do curl -sf -o /dev/null "$TMDB/__qa/state" && break; sleep 0.5; done
kill -0 "$SIM" 2>/dev/null || { echo "el simulado no arranca (¿puerto $TPORT ocupado?)" >&2; exit 2; }
R=$(curl -s "$TMDB/movie/100010?api_key=qa&append_to_response=recommendations,similar")
has "$R" '"id":100011' "película con recomendados"
has "$R" '"belongs_to_collection":{"id":2' "película con saga"
has "$(curl -s "$TMDB/3/collection/2?api_key=qa")" '"parts"' "saga"
has "$(curl -s "$TMDB/tv/200003?api_key=qa")" '"last_episode_to_air"' "serie"
[ "$(curl -s -o /dev/null -w '%{http_code}' "$TMDB/movie/100010")" = 401 ] && ok "sin clave, 401" || bad "sin clave, 401"

echo "Reglas, filtros, fusión con Trakt, novedades, peticiones, interfaz y catálogo grande"
if DISCOVERY_TIMES=1 $RUN flutter test --no-pub -r expanded \
  test/services/discovery test/widgets/discovery_rails_test.dart >"$TMP/test.log" 2>&1
then ok "$(tail -1 "$TMP/test.log" | sed 's/^[0-9: ]*//')"
else bad "tests"; grep '\[E\]' "$TMP/test.log" | cut -c1-200; fi
grep -o 'TIEMPOS.*' "$TMP/test.log" | sed 's/^/         /'
[ -n "${TMDB_LIVE_KEY:-}" ] || echo "  —      clave real: no se ha probado (TMDB_LIVE_KEY vacía)"

if [ -z "$S" ]; then
  echo "  —      emulador: no se ha probado (falta la serie de adb)"
else
  PKG=${QA_PKG:-info.breisner.rensi.iptv.qa}
  ACT=$PKG/info.breisner.rensi.iptv.MainActivity
  RCV=$PKG/info.breisner.rensi.iptv.QaCommandReceiver
  sh_() { adb -s "$S" shell "$@" </dev/null | tr -d '\r'; }
  launch() { sh_ "am start -n $ACT $*" >/dev/null; }
  order() { sh_ "am broadcast -n $RCV $*" >/dev/null; }
  mark() { MARK=$(sh_ 'date +%s.%N' | cut -c1-14); }
  beacons() { sh_ "logcat -d -v raw -T $MARK --uid=$QUID -s RENSI_QA" | grep '^{' || true; }
  expect() { # <regex> [s]
    local t=$((SECONDS + ${2:-15}))
    until beacons | grep -Eq "$1"; do [ $SECONDS -lt $t ] || return 1; sleep 0.5; done
  }
  shows() { # <texto> <descripción> [s]: aparece en pantalla
    local t=$((SECONDS + ${3:-20}))
    while :; do
      mark; order "--es qa_cmd texts"; sleep 1
      beacons | grep '"e":"TEXTS"' | grep -qF "$1" && { ok "$2"; return; }
      [ $SECONDS -lt $t ] || { bad "$2: no se ve «$1»"; return; }
    done
  }
  watch() { # <serie|temporada|episodio> <ms>
    mark; launch "--es qa_play 'episode|$1'"
    expect '"e":"PLAYER","state":"first_frame"' 40 || { bad "no reproduce $1"; return; }
    order "--es qa_cmd seek --ei qa_ms $2"; sleep 24 # el historial se guarda cada 20 s
    order "--es qa_cmd stop"; sleep 4
  }
  curl -sf -o /dev/null "http://127.0.0.1:$PORT/player_api.php?username=q&password=q" ||
    { echo "falta el panel falso en 127.0.0.1:$PORT" >&2; exit 2; }
  [ -z "$APK" ] || adb -s "$S" install -r "$APK" >/dev/null || exit 2
  QUID=$(sh_ "pm list packages -U $PKG" | sed -n "s/^package:$PKG uid://p")
  [ -n "$QUID" ] || { echo "$PKG no está instalada" >&2; exit 2; }

  echo "App QA en $S"
  sh_ am force-stop "$PKG"; mark; launch "--es qa_cmd reset"
  expect '"e":"CMD".*"ok":true' 40 || bad "reset"
  mark; launch "--es qa_seed_xtream 'http://10.0.2.2:$PORT|qa|qa|Panel QA'"
  expect '"e":"SEED","state":"done"' 90 || bad "siembra"
  order "--es qa_cmd locale --es qa_arg es"
  launch "--es qa_pref 'qa_base_tmdb=s:http://10.0.2.2:$TPORT'"
  # DUR: lo que dura el clip de ese episodio; se ve el 96 %.
  DUR=${QA_CLIP_MS:-200000}
  watch '5001|1|3' $((DUR * 96 / 100))
  shows 'Siguiente por ver' "fila «Siguiente por ver»"
  shows 'T1 E4' "tras ver T1 E3 al 96 %, propone T1 E4"
  watch '5001|1|6' $((DUR * 96 / 100))
  shows 'T2 E1' "al acabar la temporada, T2 E1"
  mark; launch "--es qa_open 'movie|1011'"; sleep 6
  shows 'Saga 2' "ficha con su saga"
  shows 'Similares en tu biblioteca' "ficha con similares"
fi

echo; [ $FAILED = 0 ] && echo "F5.4: bien" || { echo "F5.4: $FAILED fallos"; exit 1; }
