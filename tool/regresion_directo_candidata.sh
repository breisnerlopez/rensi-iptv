#!/bin/bash
# Pasada de la batería del directo para una CANDIDATA a versión: lo que la
# suite normal no puede ver porque son minutos de reloj.
#
#   tool/regresion_directo_candidata.sh
#
# Hace, uno detrás de otro (algo más de una hora):
#   1. la batería rápida entera (la misma de la suite);
#   2. `caida`     15 min  peticiones al proveedor con el canal caído;
#   3. `estados`   10 min  5xx y 404 a mitad y, al final, el 403 que para;
#   4. `retroceso` 20 min  pausa/atrás/directo y el RECORTE DE DISCO (la
#                          ventana es de 15 min: hasta los 18 no se ve);
#   5. `cadencia`  10 min  el remedio de la cadencia con sus anclas de cada
#                          minuto, y la cadencia medida todo el rato;
#   6. `goteo`      3 min  proveedor a 0,25× con pausas: cómo se para.
#
# Deja la tabla en build/regresion_directo/CANDIDATA.md y sale con error si
# algo falla. Ver docs/dev/REGRESION-DIRECTO.md («Antes de dar una candidata»).
set -uo pipefail
# Trabajo pesado: pide su plaza al semáforo de la máquina, si lo hay.
if [ -z "${REGRESION_CON_PLAZA:-}" ] && command -v pesado >/dev/null; then
  REGRESION_CON_PLAZA=1 exec pesado "$0" "$@"
fi
cd "$(dirname "$0")/.."
salida=build/regresion_directo
mal=0
tool/regresion_directo.sh || mal=1
mkdir -p "$salida/rapido"
mv "$salida"/*.json "$salida"/*.log "$salida"/RESUMEN.md "$salida/rapido/" 2>/dev/null
for par in caida:15 estados:10 retroceso:20 cadencia:10 goteo:3; do
  n=${par%%:*}; min=${par##*:}
  printf '%-14s %2s min  ' "$n" "$min"
  if RENSI_SOAK=1 RENSI_SOAK_MIN=$min flutter test --no-pub --reporter expanded \
      "test/regresion_directo/directo_${n}_test.dart" >"$salida/$n.log" 2>&1; then
    echo bien
  else
    echo FALLA "($salida/$n.log)"; mal=1
  fi
done
echo
{
  cat "$salida/rapido/RESUMEN.md"
  echo
  dart run tool/regresion_directo_resumen.dart "$salida"
} | tee "$salida/CANDIDATA.md"
exit $mal
