#!/bin/bash
# Batería de regresión del directo contra el proveedor simulado.
#
#   tool/regresion_directo.sh                    # modo rápido, todos
#   tool/regresion_directo.sh cortes zapeo       # solo esos
#   tool/regresion_directo.sh --largo            # modo largo, 10 min cada uno
#   tool/regresion_directo.sh --largo 30 paron   # 30 min de «paron»
#
# Un escenario detrás de otro (cada uno con su libmpv), el registro de cada
# uno en build/regresion_directo/<nombre>.log y, al final, una tabla con lo
# medido (también en build/regresion_directo/RESUMEN.md). Sale con error si
# alguno falla. Ver docs/dev/REGRESION-DIRECTO.md.
set -uo pipefail
# Trabajo pesado: pide su plaza al semáforo de la máquina, si lo hay.
if [ -z "${REGRESION_CON_PLAZA:-}" ] && command -v pesado >/dev/null; then
  REGRESION_CON_PLAZA=1 exec pesado "$0" "$@"
fi
cd "$(dirname "$0")/.."
if [ "${1:-}" = "--largo" ]; then
  shift
  export RENSI_SOAK=1
  if [[ "${1:-}" =~ ^[0-9]+$ ]]; then export RENSI_SOAK_MIN=$1; shift; fi
fi
salida=build/regresion_directo
mkdir -p "$salida"
rm -f "$salida"/*.json "$salida"/*.log "$salida"/RESUMEN.md
if [ $# -gt 0 ]; then
  archivos=()
  for e in "$@"; do archivos+=("test/regresion_directo/directo_${e}_test.dart"); done
else
  archivos=(test/regresion_directo/directo_*_test.dart)
fi
mal=0
for f in "${archivos[@]}"; do
  n=$(basename "$f" _test.dart); n=${n#directo_}
  printf '%-14s ' "$n"
  if flutter test --no-pub --reporter expanded "$f" >"$salida/$n.log" 2>&1; then
    if [ -f "$salida/$n.json" ]; then echo bien; else echo "omitido (solo en modo largo)"; fi
  else
    echo FALLA "($salida/$n.log)"; mal=1
  fi
done
echo
dart run tool/regresion_directo_resumen.dart "$salida" | tee "$salida/RESUMEN.md"
exit $mal
