#!/bin/bash
# qa-f3.2.sh <serie> [apk]   Armazón de teléfono y tableta en un emulador TÁCTIL.
#
# Necesita la app QA (docs/QA.md), el panel falso (scripts/fake_panel.py) en el
# puerto 8799 del anfitrión y adb. Los toques se buscan por su texto en
# uiautomator, así que vale para cualquier tamaño; el script lo cambia él solo
# con `wm size` para pasar de teléfono a tableta y lo deja como estaba.
# Capturas en ${OUT:-build/qa-f3.2}.
set -u
S=${1:?serie de adb}; P=info.breisner.rensi.iptv.qa; A=$P/info.breisner.rensi.iptv.MainActivity
OUT=${OUT:-build/qa-f3.2}; mkdir -p "$OUT"
FAILS=0
sh_() { adb -s "$S" shell "$@" </dev/null | tr -d '\r'; }
[[ "$S" == emulator-* || "$S" == 127.0.0.1:* ]] || { echo "solo emuladores" >&2; exit 2; }
sh_ pm list features | grep -q touchscreen || { echo "$S no es táctil" >&2; exit 2; }
restore() { sh_ wm size reset; sh_ wm density reset; sh_ settings put system user_rotation 0; }
trap 'restore >/dev/null' EXIT

# uiautomator falla si la pantalla no se está quieta (un cursor parpadeando) y
# dejaría leer el volcado anterior: se borra y se reintenta.
ui() { sh_ 'for i in 1 2 3 4 5 6; do rm -f /sdcard/ui.xml; uiautomator dump /sdcard/ui.xml >/dev/null 2>&1; [ -s /sdcard/ui.xml ] && break; sleep 1; done; cat /sdcard/ui.xml' | tr '>' '\n'; }
# Centro del ÚLTIMO nodo cuya descripción empieza por $1 (la barra se dibuja al final).
at() { ui | grep -E "(content-desc|text)=\"$1(&#10;|\")" | tail -1 |
  sed -n 's/.*bounds="\[\([0-9]*\),\([0-9]*\)\]\[\([0-9]*\),\([0-9]*\)\]".*/\1 \2 \3 \4/p' |
  awk '{print int(($1+$3)/2), int(($2+$4)/2)}'; }
tap() { local c; c=$(at "$1"); [ -n "$c" ] || { echo "         no encuentro «$1»"; return 1; }; sh_ input tap $c; sleep 1.5; }
selected() { ui | grep -E "content-desc=\"$1(&#10;|\")" | grep -q 'selected="true"'; }
front() { sh_ dumpsys activity activities | grep -m1 -E 'ResumedActivity' | grep -q "$P"; }
shot() { adb -s "$S" exec-out screencap -p >"$OUT/$1.png" </dev/null; }
check() { local t=$1; shift; if "$@"; then echo "  OK     $t"; else echo "  FALLO  $t"; FAILS=$((FAILS+1)); fi; }
not() { ! "$@"; }
back() { sh_ input keyevent 4; sleep 1.5; }
has() { ui | grep -qE "$1"; }
size() { sh_ wm size "$1"; sh_ wm density "$2"; sleep 4; }

[ -z "${2:-}" ] || adb -s "$S" install -r "$2" >/dev/null
restore
sh_ am force-stop $P; sh_ logcat -b crash -c
sh_ "pm grant $P android.permission.POST_NOTIFICATIONS" >/dev/null 2>&1
# El guion busca los textos en español; sin animaciones uiautomator no espera.
sh_ cmd locale set-app-locales $P --locales es >/dev/null
for a in window_animation_scale transition_animation_scale animator_duration_scale; do
  sh_ settings put global $a 0
done
sh_ "am start -n $A --es qa_seed_xtream 'http://10.0.2.2:8799|qa|qa|Panel QA'" >/dev/null
for _ in $(seq 40); do has 'content-desc="Mi lista&#10;' && break; sleep 2; done

echo "== teléfono"
size 1080x2400 420
for s in Películas Series 'TV en vivo' 'Mi lista' Inicio; do
  tap "$s"; check "barra inferior: $s" selected "$s"; shot "tel-${s// /-}"
done
tap Películas; back
check "ATRÁS en Películas va a Inicio" selected Inicio
check "y no cierra la app" front
tap Películas; tap Películas; tap Películas; shot tel-categorias
check "tercer toque: categorías" has 'Ciencia ficción'
back; check "ATRÁS cierra solo la hoja" selected Películas
sh_ settings put system accelerometer_rotation 0; sh_ settings put system user_rotation 1; sleep 3
shot tel-apaisado; check "girar conserva la sección" selected Películas
sh_ settings put system user_rotation 0; sleep 3; tap Ajustes; shot tel-ajustes; back
check "ATRÁS desde Ajustes vuelve a la sección" selected Películas

echo "== tableta (plegar y desplegar sin reiniciar)"
size 1600x2560 320; shot tab-peliculas
check "sigue en Películas" selected Películas
for s in Inicio Series 'TV en vivo' 'Mi lista' Ajustes; do
  tap "$s"; check "raíl: $s" selected "$s"; shot "tab-${s// /-}"
done
size 1080x2400 420; shot plegado-ajustes; check "plegar con Ajustes abierto no cierra la app" front
back; check "ATRÁS lleva a Inicio" selected Inicio
back; check "ATRÁS en Inicio sale" not front

echo "== abrir con"
sh_ "am start -n $A" >/dev/null; sleep 4
sh_ "am start -a android.intent.action.VIEW -d 'http://10.0.2.2:8799/list.m3u' -p $P" >/dev/null; sleep 8
shot abrir-pregunta; check "un enlace pregunta y dice el anfitrión" has '10\.0\.2\.2:8799'
tap Cancelar; check "Cancelar no abre nada" selected Inicio
sh_ "am start -a android.intent.action.VIEW -d 'http://10.0.2.2:8799/list.m3u' -p $P" >/dev/null; sleep 4; tap Abrir; sleep 4
shot abrir-lista; back # el teclado tapa la dirección
check "una lista .m3u abre el alta de fuente" has 'list\.m3u'
sh_ am force-stop $P; sh_ "am start -n $A" >/dev/null; sleep 8
sh_ logcat -c; sh_ "am start -a android.intent.action.VIEW -t video/mp4 -d 'http://10.0.2.2:8799/movie/qa/qa/1001.mp4' -p $P" >/dev/null; sleep 8
check "un vídeo no suena sin confirmar" sh -c "! adb -s $S logcat -d -s RENSI_QA | grep -q '\"state\":\"\(first_frame\|playing\)'"
tap Abrir; sleep 8
shot abrir-video; check "un vídeo abre el reproductor y arranca" sh -c "adb -s $S logcat -d -s RENSI_QA | grep -q '\"state\":\"\(first_frame\|no_video\|playing\)'"
sh_ am force-stop $P; sh_ "am start -n $A" >/dev/null; sleep 8; sh_ logcat -c
for u in "file:///data/data/$P/shared_prefs/x.m3u" "file:///sdcard/../data/data/$P/x.m3u" "content://$P.fileprovider/x.m3u"; do
  sh_ "am start -n $A -a android.intent.action.VIEW -t audio/x-mpegurl -d '$u'" >/dev/null; sleep 2
done
check "los archivos propios de Rensi se rechazan" [ "$(sh_ logcat -d -s RensiAbrirCon | grep -c rechazado)" = 3 ]
check "sin cierres" [ -z "$(sh_ logcat -b crash -d | grep "$P")" ]
echo; [ $FAILS = 0 ] && echo "VERDE" || { echo "ROJO: $FAILS"; exit 1; }
