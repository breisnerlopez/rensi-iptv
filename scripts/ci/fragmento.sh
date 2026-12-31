#!/bin/bash
# fragmento.sh <n.º> <total>   Archivos de test que tocan al fragmento <n.º> (desde 1).
# Se reparten archivos enteros, no tests sueltos como `--total-shards`: así cada uno
# se compila una sola vez y sus tests corren juntos y en orden, como en la suite completa.
set -euo pipefail
n=${1:?uso: fragmento.sh <n.º> <total>}; total=${2:?falta el total}
[ "$n" -ge 1 ] && [ "$n" -le "$total" ] || { echo "fragmento fuera de rango: $n/$total" >&2; exit 2; }
cd "$(dirname "$0")/../.."
find test -name '*_test.dart' | LC_ALL=C sort | awk -v n="$n" -v t="$total" 'NR % t == n % t'
