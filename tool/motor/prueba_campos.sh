#!/bin/bash
# prueba_campos.sh <muestras>   Prueba el filtro h264_rensi_campos sin un aparato.
# Después de `compilar.sh host` y `muestra_entrelazado.py <muestras>`, con el mismo
# MOTOR_DIR. Comprueba que el canal con la marca mezclada sale con la marca igual en
# todos los fotogramas, que la imagen decodificada no cambia ni un píxel y que lo
# que no es un canal entrelazado H.264 pasa byte a byte.
set -euo pipefail
AQUI=$(cd "$(dirname "$0")" && pwd)
MOTOR_DIR=${MOTOR_DIR:-$AQUI/../../build/motor}
M=${1:?faltan las muestras}
P=$MOTOR_DIR/receta/buildscripts/prefix/host/usr/local
gcc -O1 -o "$MOTOR_DIR/prueba_campos" "$AQUI/prueba_campos.c" -I"$P/include" \
  "$MOTOR_DIR/salida/host/libmpv.so"
# El sistema puede traer otra libmpv.so.2: que se use la compilada aquí.
export LD_PRELOAD=$MOTOR_DIR/salida/host/libmpv.so
mal=0
mira() { "$MOTOR_DIR/prueba_campos" "$M/$1" ${2:+"h264_rensi_campos=modo=$2"}; }
campo() { sed -E "s/.*\b$1=([^ ]+).*/\1/" <<<"$2"; }
espera() { # qué, línea, campo, valor
  [ "$(campo "$3" "$2")" = "$4" ] || { echo "MAL $1: $3 debía ser $4 · $2"; mal=1; }
}

mezclado=$(mira 1080i-marca-mezclada.ts)
uniforme=$(mira 1080i-uniforme.ts)
n=$(campo fotogramas "$mezclado")
# La muestra es lo que dice ser: la marca cambia, y la imagen es la del uniforme.
[ "$(campo cambios "$mezclado")" -ge 8 ] || { echo "MAL muestra: la marca no cambia · $mezclado"; mal=1; }
espera muestra "$mezclado" pixeles "$(campo pixeles "$uniforme")"
espera uniforme "$uniforme" cambios 0

# mira: ni un byte. marca: vuelve a ser, byte a byte, el canal uniforme.
l=$(mira 1080i-marca-mezclada.ts 0); echo "mira   $l"
espera mira "$l" bytes "$(campo bytes "$mezclado")"
l=$(mira 1080i-marca-mezclada.ts 1); echo "marca  $l"
espera marca "$l" cambios 0
espera marca "$l" entrelazados "$n"
espera marca "$l" pixeles "$(campo pixeles "$mezclado")"
espera marca "$l" bytes "$(campo bytes "$uniforme")"
# quita: sin aviso, FFmpeg mira cómo está codificado: todos en campos.
l=$(mira 1080i-marca-mezclada.ts 2); echo "quita  $l"
espera quita "$l" cambios 0
espera quita "$l" entrelazados "$n"
espera quita "$l" pixeles "$(campo pixeles "$mezclado")"

# Lo que no hay que tocar: entrelazado ya uniforme, progresivo y HEVC.
for f in 1080i-uniforme.ts 1080p.ts 1080p-hevc.ts; do
  sin=$(mira "$f")
  for modo in 1 2; do
    [ "$f-$modo" != 1080i-uniforme.ts-2 ] || continue # ahí sí quita el aviso
    l=$(mira "$f" $modo); echo "$f modo=$modo  $l"
    espera "$f modo=$modo" "$l" bytes "$(campo bytes "$sin")"
    espera "$f modo=$modo" "$l" pixeles "$(campo pixeles "$sin")"
    espera "$f modo=$modo" "$l" entrelazados "$(campo entrelazados "$sin")"
  done
done
l=$(mira 1080p-hevc.ts 1); espera hevc "$l" filtro no_montado
l=$(mira 1080i-uniforme.ts 2); echo "1080i-uniforme.ts modo=2  $l"
espera "uniforme quita" "$l" pixeles "$(campo pixeles "$uniforme")"
espera "uniforme quita" "$l" cambios 0
[ $mal = 0 ] && echo "h264_rensi_campos: bien"
exit $mal
