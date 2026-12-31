#!/bin/bash
# compilar-qa.sh <salida.apk>   App QA x86_64 (docs/QA.md) firmada con RENSI_QA_KEYSTORE; sin
# ella, con una clave de usar y tirar (los valores estándar de una clave debug).
set -euo pipefail
sal=$(realpath -m "${1:?uso: compilar-qa.sh <salida.apk>}")
cd "$(dirname "$0")/../.."
if [ -z "${RENSI_QA_KEYSTORE:-}" ]; then
  tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
  export RENSI_QA_KEYSTORE=$tmp/debug.keystore
  keytool -genkeypair -keystore "$RENSI_QA_KEYSTORE" -storepass android -keypass android \
    -alias androiddebugkey -dname 'CN=Android Debug,O=Android,C=US' -keyalg RSA -validity 10000 2>/dev/null
fi
tool/bootstrap.sh
flutter build apk --config-only --release --no-pub
defines=$(printf 'RENSI_QA=true' | base64 -w0),$(printf 'RENSI_QA_BUILD=%s' "$(git rev-parse --short=10 HEAD)" | base64 -w0)
# Sin el lint de publicación: no afecta al APK y tarda más de un minuto.
(cd android && ./gradlew assembleQa -x lintVitalQa --console=plain --build-cache \
  -Ptarget=lib/main.dart -Ptarget-platform=android-x64 -Psplit-per-abi=true \
  -Pdart-defines="$defines" -Pdart-obfuscation=false \
  -Ptrack-widget-creation=false -Ptree-shake-icons=true)
install -D -m 644 build/app/outputs/apk/qa/app-x86_64-qa.apk "$sal"
ls -l "$sal"
