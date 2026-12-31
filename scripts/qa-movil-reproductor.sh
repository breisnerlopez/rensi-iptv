#!/bin/bash
# qa-movil-reproductor.sh <serie> [apk]   Reproductor táctil en un emulador de
# teléfono: gestos, brillo, volumen, bloqueo, giro e imagen en imagen.
#
# Como scripts/qa-f3.2.sh: app QA y panel falso en el puerto 8799 del anfitrión,
# con una película 1001 que dure más de un minuto. Capturas en
# ${OUT:-build/qa-movil-reproductor}.
set -u
S=${1:?serie de adb}; P=info.breisner.rensi.iptv.qa; A=$P/info.breisner.rensi.iptv.MainActivity
R=$P/info.breisner.rensi.iptv.QaCommandReceiver
OUT=${OUT:-build/qa-movil-reproductor}; mkdir -p "$OUT"; FAILS=0
[[ "$S" == emulator-* ]] || { echo "solo emuladores" >&2; exit 2; }
sh_() { adb -s "$S" shell "$@" </dev/null | tr -d '\r'; }
sh_ pm list features | grep -q touchscreen || { echo "$S no es táctil" >&2; exit 2; }
check() { local t=$1; shift; if "$@"; then echo "  OK     $t"; else echo "  FALLO  $t"; FAILS=$((FAILS+1)); fi; }
shot() { adb -s "$S" exec-out screencap -p >"$OUT/$1.png" </dev/null; }
cmd() { sh_ "am broadcast -n $R --es qa_cmd $*" >/dev/null; sleep 1; }
# Posición y estado los dice la propia app (baliza STATE).
state() { sh_ logcat -c; cmd state; sh_ logcat -d -s RENSI_QA | grep STATE | tail -1; }
num() { state | grep -oE "\"$1\":[0-9]+" | head -1 | cut -d: -f2; }
pos() { num posMs; }
vol() { sh_ cmd media_session volume --stream 3 --get | grep -oE 'volume is [0-9]+' | grep -oE '[0-9]+'; }
bright() { sh_ dumpsys window windows | grep -oE 'sbrt=[0-9.]+' | head -1; }
# uiautomator fija el giro del aparato en el que haya al volcar: se deshace, o
# al salir del vídeo parecería que la app no suelta la orientación.
ui() { sh_ 'for i in 1 2 3 4; do rm -f /sdcard/ui.xml; uiautomator dump /sdcard/ui.xml >/dev/null 2>&1; [ -s /sdcard/ui.xml ] && break; done; settings put system user_rotation 0; cat /sdcard/ui.xml' | tr '>' '\n'; }
at() { ui | grep -E "content-desc=\"$1" | tail -1 | sed -n 's/.*bounds="\[\([0-9]*\),\([0-9]*\)\]\[\([0-9]*\),\([0-9]*\)\]".*/\1 \2 \3 \4/p' | awk '{print int(($1+$3)/2), int(($2+$4)/2)}'; }
front() { sh_ dumpsys activity activities | grep -m1 ResumedActivity | grep -q "$P"; }
pinned() { sh_ dumpsys activity activities | grep -qE "mode=pinned|windowingMode=2"; }
size() { sh_ dumpsys window displays | grep -oE 'cur=[0-9]+x[0-9]+' | head -1 | cut -d= -f2 | tr x ' '; }
more() { [ "${1:-0}" -gt "${2:-0}" ]; }
frac() { echo $(( $1 * $3 / 100 )) $(( $2 * $4 / 100 )); }
trap 'sh_ settings put system user_rotation 0; sh_ am force-stop $P' EXIT

[ -z "${2:-}" ] || adb -s "$S" install -r "$2" >/dev/null
sh_ settings put system accelerometer_rotation 0; sh_ settings put system user_rotation 0
sh_ am force-stop $P; sh_ logcat -b crash -c
sh_ "am start -n $A --es qa_seed_xtream 'http://10.0.2.2:8799|qa|qa|Panel QA'" >/dev/null; sleep 12
sh_ "am start -n $A --es qa_play 'movie|1001'" >/dev/null
for _ in $(seq 15); do sleep 2; [ -n "$(pos)" ] && more "$(pos)" 1500 && break; done
# En pausa las barras no se esconden solas y uiautomator llega a leerlas.
cmd seek --ei qa_ms 20000; cmd pause; sleep 4
read -r W H <<<"$(size)"; echo "pantalla ${W}x$H"

echo "== toques"
a=$(pos); read -r x y <<<"$(frac $W $H 85 50)"
sh_ "input tap $x $y; input tap $x $y"; sleep 2; b=$(pos)
echo "         doble toque derecha: $a → $b"; check "doble toque a la derecha avanza" more "$b" "$a"
read -r x y <<<"$(frac $W $H 15 50)"
sh_ "input tap $x $y; input tap $x $y"; sleep 2; c=$(pos)
echo "         doble toque izquierda: $b → $c"; check "doble toque a la izquierda retrocede" more "$b" "$c"
sh_ input swipe $((W*30/100)) $((H/2)) $((W*60/100)) $((H/2)) 600; sleep 2; d=$(pos)
echo "         arrastre horizontal: $c → $d"; check "arrastrar en horizontal busca" more "$d" "$c"

# El sistema se queda el gesto a medias: cancelar no confirma.
sh_ "input swipe $((W*30/100)) $((H/2)) $((W*70/100)) $((H/2)) 3000 & sleep 1.5; input keyevent 3; wait"; sleep 2
sh_ "am start -n $A" >/dev/null 2>&1; sleep 3; e=$(pos)
echo "         INICIO a mitad de arrastre: $d → $e"; check "un arrastre cancelado no salta" [ -n "$e" -a "$d" = "$e" ]

echo "== brillo y volumen"
# Primero abajo: el volumen de partida puede estar ya al máximo.
sh_ input swipe $((W*80/100)) $((H*35/100)) $((W*80/100)) $((H*65/100)) 600; sleep 1; v0=$(vol)
sh_ input swipe $((W*80/100)) $((H*65/100)) $((W*80/100)) $((H*35/100)) 600; sleep 1; v1=$(vol)
echo "         volumen: $v0 → $v1"; check "arrastrar arriba a la derecha sube el volumen" more "$v1" "$v0"
sh_ input swipe $((W*20/100)) $((H*35/100)) $((W*20/100)) $((H*60/100)) 600; sleep 1
echo "         brillo de la ventana: $(bright)"; check "arrastrar a la izquierda cambia el brillo de la ventana" [ -n "$(bright)" ]

echo "== controles"
sh_ input tap $((W/2)) $((H/3)); sleep 1; shot controles
c=$(at 'Girar pantalla'); [ -n "$c" ] || { sh_ input tap $((W/2)) $((H/3)); c=$(at 'Girar pantalla'); }
check "un toque enseña los controles" [ -n "$c" ]
[ -n "$c" ] && sh_ input tap $c; sleep 3; read -r W2 H2 <<<"$(size)"; shot girado
echo "         ${W}x$H → ${W2}x$H2"; check "Girar cambia la orientación" [ "$W$H" != "$W2$H2" ]
W=$W2 H=$H2
c=$(at 'Bloquear pantalla'); [ -n "$c" ] || { sh_ input tap $((W/2)) $((H/3)); c=$(at 'Bloquear pantalla'); }
[ -n "$c" ] && sh_ input tap $c; sleep 1; a=$(pos)
read -r x y <<<"$(frac $W $H 85 50)"; sh_ "input tap $x $y; input tap $x $y"; sleep 2; shot bloqueado
b=$(pos); check "bloqueado: el doble toque no salta" [ -n "$a" -a "$a" = "$b" ]
sh_ input keyevent 4; sleep 2; check "bloqueado: ATRÁS no sale del vídeo" [ -n "$(pos)" ]
c=$(at 'Desbloquear'); [ -n "$c" ] || { sh_ input tap $((W/2)) $((H/2)); c=$(at 'Desbloquear'); }
check "aparece Desbloquear" [ -n "$c" ]; [ -n "$c" ] && sh_ input tap $c; sleep 1

echo "== imagen en imagen"
c=$(at 'Imagen en imagen'); [ -n "$c" ] || { sh_ input tap $((W/2)) $((H/3)); c=$(at 'Imagen en imagen'); }
check "hay botón de imagen en imagen" [ -n "$c" ]; [ -n "$c" ] && sh_ input tap $c; sleep 3; shot pip
check "el botón la deja flotando" pinned
sh_ "am start -n $A" >/dev/null; sleep 3; check "volver a la app la amplía" front
cmd resume; sh_ input keyevent 3; sleep 3; check "INICIO mientras suena también la deja flotando" pinned
sh_ "am start -n $A" >/dev/null; sleep 3
cmd pause; sh_ input keyevent 4; sleep 1; sh_ input keyevent 4; sleep 3 # el primero avisa
for i in 1 2 3 4 5; do read -r W3 H3 <<<"$(size)"; echo "         al salir: ${W3}x$H3"; [ "$W3" -lt "$H3" ] && break; sleep 1; done; shot al-salir
check "ATRÁS dos veces sale del vídeo" [ -z "$(pos)" ]
check "y la app sigue" front
check "al salir vuelve la orientación del aparato" [ "$W3" -lt "$H3" ]
check "sin cierres" [ -z "$(sh_ logcat -b crash -d | grep "$P")" ]
echo; [ $FAILS = 0 ] && echo VERDE || { echo "ROJO: $FAILS"; exit 1; }
