#!/bin/bash
# Filas de Google TV y «Seguir viendo», de punta a punta, con la app QA (docs/QA.md).
#
#   scripts/qa-f6.5.sh <serie de adb> [apk]
#
# Lee el proveedor de TV a través de la app QA (QaTvRowsProvider.kt): la shell no
# puede. Necesita el panel falso con clips de más de tres minutos:
#   python3 scripts/fake_panel.py --clips ~/clips
# Variables: QA_PKG (otra app QA instalada aparte), QA_PANEL_PORT (8799),
# QA_M3U_PORT (8798). Borra las listas y los ajustes de la app QA.
set -uo pipefail
S=${1:?serie de adb}; APK=${2:-}
PKG=${QA_PKG:-info.breisner.rensi.iptv.qa}
ACT=$PKG/info.breisner.rensi.iptv.MainActivity
RCV=$PKG/info.breisner.rensi.iptv.QaCommandReceiver
PORT=${QA_PANEL_PORT:-8799}; MPORT=${QA_M3U_PORT:-8798}
PANEL=http://10.0.2.2:$PORT
TV=content://$PKG.qarows
JOB=1414922241 # TvHomeJobService.PERIODIC_ID
TMP=$(mktemp -d); trap 'kill $(jobs -p) 2>/dev/null; rm -rf "$TMP"' EXIT
FAILED=0

sh_() { adb -s "$S" shell "$@" </dev/null 2>/dev/null | tr -d '\r'; }
launch() { sh_ "am start -n $ACT $*" >/dev/null; }
order() { sh_ "am broadcast -n $RCV $*" >/dev/null; }
mark() { MARK=$(sh_ 'date +%s.%N' | cut -c1-14); }
beacons() { sh_ "logcat -d -v raw -T $MARK --uid=$QUID -s RENSI_QA" | grep '^{' || true; }
expect() { # <regex> [s]: la primera baliza que cumple
  local t=$((SECONDS + ${2:-15})) l
  while :; do
    l=$(beacons | grep -Em1 "$1" || true); [ -z "$l" ] || { echo "$l"; return 0; }
    [ $SECONDS -lt $t ] || { echo "sin baliza en ${2:-15} s: $1"; return 1; }; sleep 0.5
  done
}
ok() { echo "  ok     $*"; }
bad() { echo "  FALLO  $*"; FAILED=$((FAILED + 1)); }
eq() { [ "$2" = "$3" ] && ok "$1: $2" || bad "$1: $2, se esperaba $3"; }
until_() { # <s> <orden…>: hasta que la orden acierte
  local t=$((SECONDS + $1)); shift
  until "$@"; do [ $SECONDS -lt $t ] || return 1; sleep 1; done
}

# ── Lo que guarda el proveedor de TV ──────────────────────────────────────────
rows() { # <preview_program|watch_next_program>: id|contentId|posición|enlace, visibles
  sh_ "content query --uri $TV/$1 --projection package_name:browsable:internal_provider_id:content_id:last_playback_position_millis:intent_uri" |
    sed -n "s/^Row: [0-9]* package_name=$PKG, browsable=1, internal_provider_id=\(.*\), content_id=\(.*\), last_playback_position_millis=\(.*\), intent_uri=\(.*\)$/\1|\2|\3|\4/p"
}
count() { rows "$1" | wc -l; }
ids() { rows "$1" | cut -d'|' -f1 | sort; }
has() { rows preview_program | grep -q "^$1"; }
hasnt() { ! has "$1"; }
filled() { [ "$(count preview_program)" -gt 0 ]; }
empty() { [ "$(count preview_program)$(count watch_next_program)" = 00 ]; }

# Pulsar la tarjeta: el intent guardado, tal cual, como hace el lanzador.
press() { # <principio del id>
  local uri; uri=$(rows preview_program | grep -m1 "^$1" | cut -d'|' -f4)
  [ -n "$uri" ] || { echo "no hay tarjeta $1"; return 1; }
  sh_ "am start -W '$uri'" >/dev/null
}
position() { sed -n 's/.*"posMs":\([0-9]*\).*/\1/p' <<<"$1"; }
resumes() { # <tarjeta> <regex del id en la baliza> <ms mínimos> <ms máximos> [regex de la duración]
  local b p; mark; press "$1" || { bad "tarjeta $1"; return; }
  b=$(expect "\"e\":\"PLAYER\",\"state\":\"first_frame\".*\"id\":\"[^\"]*$2" 40) || { bad "$1: $b"; return; }
  b=$(expect '"e":"PLAYER","state":"stats"' 15) || { bad "$1: $b"; return; }
  grep -q "\"durMs\":${5:-}" <<<"$b" || { bad "$1: es otro vídeo: $b"; return; }
  p=$(position "$b")
  if [ "${p:-0}" -ge "$3" ] && [ "$p" -le "$4" ]; then ok "$1 → $2, posición $p ms, sin pulsar nada en Rensi"
  else bad "$1: posición ${p:-?}, se esperaba entre $3 y $4"; fi
}
watch() { # reproduce lo pedido, salta y sale con INICIO
  local b; mark; launch "$1"
  b=$(expect '"e":"PLAYER","state":"first_frame"' 40) || { bad "$b"; return 1; }
  order "--es qa_cmd seek --ei qa_ms $2"; sleep 24 # el historial se guarda cada 20 s
  order "--es qa_cmd pause"; sh_ input keyevent 3; sleep 8
}

curl -sf -o /dev/null "http://127.0.0.1:$PORT/player_api.php?username=q&password=q" ||
  { echo "falta el panel falso en 127.0.0.1:$PORT" >&2; exit 2; }
[ -z "$APK" ] || adb -s "$S" install -r "$APK" >/dev/null || exit 2
QUID=$(sh_ "pm list packages -U $PKG" | sed -n "s/^package:$PKG uid://p")
[ -n "$QUID" ] || { echo "$PKG no está instalada" >&2; exit 2; }

echo "Xtream"
sh_ am force-stop $PKG; mark; launch "--es qa_cmd reset"; expect '"e":"CMD".*"ok":true' 40 >/dev/null
mark; launch "--es qa_seed_xtream '$PANEL|qa|qa|Panel QA' --es qa_decoder hw_direct"
expect '"e":"SEED","state":"done"' 90 >/dev/null || bad "siembra Xtream"
eq "sin pedirlo, la app QA no publica" "$(count preview_program)" 0
mark; order "--es qa_cmd tv-rows --es qa_arg 1"
expect '"e":"ROWS"' 60 >/dev/null || bad "tv-rows"
until_ 30 filled || true
N=$(count preview_program); [ "$N" -ge 20 ] && ok "programas en el proveedor: $N" || bad "programas: $N"
eq "programas sin contentId" "$(rows preview_program | awk -F'|' '$2=="" || $2=="NULL"' | wc -l)" 0
before=$(ids preview_program)
rowids() { sh_ "content query --uri $TV/preview_program --projection _id:package_name" | grep "$PKG" | sort; }
r1=$(rowids); mark; order "--es qa_cmd tv-rows --es qa_arg 1"; expect '"e":"ROWS"' 60 >/dev/null; sleep 2
[ "$(ids preview_program)" = "$before" ] && [ "$(rowids)" = "$r1" ] && ok "publicar otra vez no cambia nada" || bad "publicar otra vez cambia la fila"

watch "--es qa_play 'episode|5001|2|3'" 70000
EP=$(ids watch_next_program | head -1); eq "«Seguir viendo»" "$(count watch_next_program)" 1
[[ "$EP" == wn:*:5001203 ]] && ok "tarjeta del episodio" || bad "tarjeta: $EP"
sh_ am force-stop $PKG
resumes "$EP" 5001203 65000 125000

echo "Trabajo periódico e INITIALIZE_PROGRAMS"
wipe() { # como un lanzador que perdió sus datos
  sh_ "content delete --uri $TV/preview_program " >/dev/null
  eq "vaciado" "$(count preview_program)" 0
}
order "--es qa_cmd stop"; sleep 5; before=$(ids preview_program)
back() { [ "$(ids preview_program)" = "$before" ]; }
wipe; sh_ "cmd jobscheduler run -f $PKG $JOB" >/dev/null
until_ 40 back && ok "con la app viva, el trabajo repone la fila desde la base" || bad "trabajo con la app viva: $(count preview_program)"
sh_ input keyevent 3; sleep 2; sh_ am kill $PKG; sleep 1
[ -z "$(sh_ pidof $PKG)" ] || sh_ "kill $(sh_ pidof $PKG)"
wipe; sh_ "cmd jobscheduler run -f $PKG $JOB" >/dev/null
until_ 30 back && ok "con la app cerrada, también" || bad "trabajo con la app cerrada: $(count preview_program)"
wipe; sh_ "am broadcast -a android.media.tv.action.INITIALIZE_PROGRAMS -n $PKG/info.breisner.rensi.iptv.TvHomeInitReceiver" >/dev/null
until_ 30 back && ok "INITIALIZE_PROGRAMS" || bad "INITIALIZE_PROGRAMS: $(count preview_program)"

echo "Control parental"
sh_ am force-stop $PKG
lock() { sh_ "content call --uri $TV --method lock --arg '$1'" >/dev/null; sh_ am force-stop $PKG; }
cat_of() { curl -s "http://127.0.0.1:$PORT/player_api.php?username=q&password=q&action=$1" |
  python3 -c "import json,sys; print(next(str(r['category_id']) for r in json.load(sys.stdin) if str(r['$2'])=='$3'))"; }
SC=$(cat_of get_series series_id 5001)
lock "[\"$SC\"]"
# Una app parada a la fuerza no tiene trabajos: se repone con la otra vía (-f 32: aunque esté parada).
sh_ "am broadcast -f 32 -a android.media.tv.action.INITIALIZE_PROGRAMS -n $PKG/info.breisner.rensi.iptv.TvHomeInitReceiver" >/dev/null
until_ 30 hasnt wn: && ok "sin abrir la app, al reponer ya se respeta el bloqueo" || bad "se repone lo bloqueado"
launch
until_ 60 hasnt wn: && ok "bloqueada la categoría $SC, su episodio sale de la fila" || bad "sigue publicado: $(ids preview_program | grep ^wn:)"
LOCKED=$(curl -s "http://127.0.0.1:$PORT/player_api.php?username=q&password=q&action=get_series" |
  python3 -c "import json,sys; print('\n'.join('series:%s' % r['series_id'] for r in json.load(sys.stdin) if str(r['category_id'])=='$SC'))")
eq "series bloqueadas en la fila" "$(ids preview_program | grep -cxF "$LOCKED")" 0
eq "bloqueadas en «Seguir viendo»" "$(count watch_next_program)" 0
sh_ am force-stop $PKG; lock "[]"; launch
until_ 60 has wn: && ok "al desbloquear, vuelve" || bad "no vuelve al desbloquear"

echo "M3U"
python3 - "$PANEL" >"$TMP/f65.m3u" <<'PY'
import sys
panel = sys.argv[1]
print('#EXTM3U')
def item(kind, i, ext, group, name):
    print('#EXTINF:-1 tvg-logo="%s/img/%s%s.png" group-title="%s",%s' % (panel, kind, i, group, name))
    print('%s/%s/qa/qa/%s.%s' % (panel, kind, i, ext))
for i in range(12): item('movie', 1001 + i, 'mp4', 'Cine', 'Película %d' % i)
for i in range(4): item('movie', 1101 + i, 'mp4', 'Adultos +18', 'Neutra %d' % i)
for i in range(6): item('live', 9001 + i, 'ts', 'Canales', 'Canal %d' % i)
for e in range(1, 4): item('series', 5001100 + e, 'mp4', 'Series', 'La serie S01 E%02d' % e)
PY
python3 -m http.server "$MPORT" --bind 127.0.0.1 --directory "$TMP" >/dev/null 2>&1 &
sleep 1; mark; launch "--es qa_seed_m3u 'http://10.0.2.2:$MPORT/f65.m3u|M3U QA'"
expect '"e":"SEED","state":"done"' 90 >/dev/null || bad "siembra M3U"
until_ 60 hasnt series:5001 || true
mark; order "--es qa_cmd tv-rows --es qa_arg 1"; expect '"e":"ROWS"' 60 >/dev/null || bad "tv-rows en M3U"; sleep 2
for t in movie series live; do n=$(ids preview_program | grep -c "^$t:"); [ "$n" -gt 0 ] && ok "$t: $n" || bad "$t: 0"; done
eq "programas (12 películas, 1 serie, 6 canales)" "$(count preview_program)" 19
eq "direcciones o claves en el proveedor" "$(rows preview_program | grep -c "$MPORT\|$PORT\|/qa/")" 0
# El episodio, desde la ficha y con el mando, como en la TV.
SERIE=$(ids preview_program | grep -m1 ^series:)
mark; press "$SERIE"; expect '"e":"NAV","op":"push"' 20 >/dev/null && ok "la tarjeta de la serie abre su ficha" || bad "ficha de la serie"
sleep 3; mark
# ABAJO pasa por «Atrás» y llega a la temporada; OK abre su lista.
for k in 20 20 23; do sh_ input keyevent $k; sleep 1; done
expect '"e":"NAV","op":"push"' 5 >/dev/null || bad "lista de episodios"
sleep 1; for k in 20 23; do sh_ input keyevent $k; sleep 1; done
if expect '"e":"PLAYER","state":"first_frame"' 40 >/dev/null; then
  order "--es qa_cmd seek --ei qa_ms 70000"; sleep 24; order "--es qa_cmd pause"; sh_ input keyevent 3; sleep 8
  EP=$(ids watch_next_program | head -1); eq "«Seguir viendo» en M3U" "$(count watch_next_program)" 1
  [[ "$EP" == wn:*:1.1 ]] && ok "tarjeta de T1 E1" || bad "tarjeta: $EP"
  # La baliza tapa las direcciones; los clips se conocen por lo que duran:
  # el de T1 E1, 600 s, y el de T1 E2, 180.
  sh_ am force-stop $PKG; resumes "$EP" ".mp4" 65000 125000 "600[0-9][0-9][0-9],"
  order "--es qa_cmd seek --ei qa_ms 572000"; sleep 24; order "--es qa_cmd pause"; sh_ input keyevent 3; sleep 8
  EP=$(ids watch_next_program | head -1)
  [[ "$EP" == wn:*:1.2 ]] && ok "visto E1, la tarjeta pasa a T1 E2" || bad "tarjeta tras ver E1: $EP"
  sh_ am force-stop $PKG; resumes "$EP" ".mp4" 0 30000 "18[0-9][0-9][0-9][0-9],"
else bad "no se pudo reproducir un episodio M3U con el mando"; fi

echo "Retirada"
order "--es qa_cmd stop"; sleep 4
mark; order "--es qa_cmd reset"; expect '"e":"CMD".*"ok":true' 40 >/dev/null || bad "reset"
until_ 20 empty && ok "sin listas no queda nada publicado" || bad "quedan $(count preview_program) y $(count watch_next_program)"
C=$(sh_ "logcat -b crash -d" | grep -c "Process: $PKG"); eq "cierres" "$C" 0

[ $FAILED = 0 ] && echo VERDE || { echo "ROJO: $FAILED fallo(s)"; exit 1; }
