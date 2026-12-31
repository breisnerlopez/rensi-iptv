#!/bin/bash
# compilar-qa.sh <salida.apk>   App QA x86_64 (docs/QA.md) con la clave debug de la máquina.
set -euo pipefail
sal=$(realpath -m "${1:?uso: compilar-qa.sh <salida.apk>}")
cd "$(dirname "$0")/../.."
tool/bootstrap.sh
flutter build apk --config-only --release --no-pub
defines=$(printf 'RENSI_QA=true' | base64 -w0),$(printf 'RENSI_QA_BUILD=%s' "$(git rev-parse --short=10 HEAD)" | base64 -w0)
(cd android && ./gradlew assembleQa --console=plain --build-cache \
  -Ptarget=lib/main.dart -Ptarget-platform=android-x64 -Psplit-per-abi=true \
  -Pdart-defines="$defines" -Pdart-obfuscation=false \
  -Ptrack-widget-creation=false -Ptree-shake-icons=true)
install -D -m 644 build/app/outputs/apk/qa/app-x86_64-qa.apk "$sal"
ls -l "$sal"
