#!/bin/bash
# Prepara un árbol de trabajo recién creado: textos, dependencias y código generado.
set -euo pipefail
cd "$(dirname "$0")/.."
dart tool/l10n_merge.dart
flutter pub get
flutter gen-l10n
dart run build_runner build --delete-conflicting-outputs
