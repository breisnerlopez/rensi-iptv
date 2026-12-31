#!/bin/bash
# Huella de lo que entra en el APK: todo el árbol menos lo que no se compila.
# Dos commits con la misma huella dan el mismo APK, y el flujo lo reutiliza.
set -euo pipefail
cd "$(dirname "$0")/../.."
git ls-tree -r HEAD |
  awk -F'\t' '$2 == "scripts/ci/compilar-qa.sh" || $2 !~ /^"?(\.github|docs|scripts|test|integration_test|test_driver|ios|macos|linux|windows|web)\// && $2 !~ /^[^\/]*\.md$/' |
  sha256sum | cut -c1-20
