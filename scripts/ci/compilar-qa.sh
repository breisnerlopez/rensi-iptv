#!/bin/bash
# compilar-qa.sh <carpeta> [ABI…]   App QA (docs/QA.md): deja rensi-qa-<ABI>.apk por cada
# ABI pedida (armeabi-v7a, arm64-v8a, x86_64; por defecto, x86_64). Firma con
# RENSI_QA_KEYSTORE; sin ella, con una clave de usar y tirar (los valores estándar de una
# clave debug).
set -euo pipefail
sal=$(realpath -m "${1:?uso: compilar-qa.sh <carpeta> [ABI…]}"); shift
[ $# -gt 0 ] || set -- x86_64
plataformas=
for abi in "$@"; do
  case $abi in
    armeabi-v7a) p=android-arm ;; arm64-v8a) p=android-arm64 ;; x86_64) p=android-x64 ;;
    *) echo "ABI desconocida: $abi" >&2; exit 2 ;;
  esac
  plataformas+=${plataformas:+,}$p
done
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
  -Ptarget=lib/main.dart -Ptarget-platform="$plataformas" -Psplit-per-abi=true \
  -Pdart-defines="$defines" -Pdart-obfuscation=false \
  -Ptrack-widget-creation=false -Ptree-shake-icons=true)
for abi in "$@"; do
  install -D -m 644 "build/app/outputs/apk/qa/app-$abi-qa.apk" "$sal/rensi-qa-$abi.apk"
done
ls -l "$sal"
