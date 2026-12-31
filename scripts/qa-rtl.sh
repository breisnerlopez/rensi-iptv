#!/usr/bin/env bash
# Humo de derecha a izquierda y de letra grande, sin aparato: recorre cada
# pantalla de TV (960×540 dp) con la cruceta en árabe, español y alemán, con la
# letra del sistema al 130 %, y lista por pantalla lo que falla.
#
#   scripts/qa-rtl.sh            # todas las pantallas
#   scripts/qa-rtl.sh ajustes    # solo las que contengan «ajustes»
#
# Sale con 0 si no hay desbordes, excepciones ni elementos mudos.
set -uo pipefail
cd "$(dirname "$0")/.."
out=$(mktemp); trap 'rm -f "$out"' EXIT
flutter test --no-pub -j 2 -r expanded ${1:+--plain-name "$1"} \
  test/a11y/rtl_test.dart test/a11y/text_scale_test.dart >"$out" 2>&1
code=$?
grep -E '\[E\]' "$out" | sed -E 's/^.*_test\.dart: //; s/ \[E\].*$//' | sort -u |
  sed 's/^/FALLA  /'
grep -oE 'A RenderFlex overflowed by [^}]*' "$out" | sort | uniq -c
tail -n 1 "$out"
exit "$code"
