#!/bin/bash
# comprueba_entrega.sh CARPETA_DE_SALIDA   Firma, versión y SHA256SUMS de los APK de una entrega.
# Falla si un APK no lleva el certificado de las versiones publicadas: Android no lo
# dejaría instalar encima, y desinstalar borra los datos.
set -euo pipefail
FIRMA=3dd8eb6ff98d78ba57f1d229c8665102b4c4483a466e9dafffce737d503cf4a9
S=${1:?falta la carpeta}; R=${GITHUB_STEP_SUMMARY:-/dev/null}
BT=$(ls -d "${ANDROID_HOME:?}"/build-tools/* | sort -V | tail -1); malo=0
apks=("$S"/flutter-apk/app-*-release.apk)
printf '\n| APK | Versión | Código | Firma |\n|---|---|---|---|\n' | tee -a "$R"
for a in "${apks[@]}"; do
  [ -f "$a" ] || { echo "no hay APK en $S" >&2; exit 1; }
  p=$("$BT/aapt2" dump badging "$a" | sed -n '/^package:/p')
  f=$("$BT/apksigner" verify --print-certs "$a" | sed -n 's/.*certificate SHA-256 digest: //p') || f=
  [ "$f" = $FIRMA ] && ok='la de las versiones publicadas' || { ok="**OTRA**: ${f:-sin firma}"; malo=1; }
  echo "| $(basename "$a") | $(sed "s/.* versionName='\([^']*\)'.*/\1/" <<<"$p") | $(sed "s/.* versionCode='\([^']*\)'.*/\1/" <<<"$p") | $ok |" | tee -a "$R"
done
aab=("$S"/bundle/release/*.aab); [ -f "${aab[0]}" ] || aab=()
for f in "${apks[@]}" "${aab[@]}"; do
  printf '%s  %s\n' "$(sha256sum <"$f" | cut -d' ' -f1)" "$(basename "$f")"
done >"$S/SHA256SUMS"
cat "$S/SHA256SUMS"
exit $malo
