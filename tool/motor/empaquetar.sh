#!/bin/bash
# empaquetar.sh <abi> <carpeta con libmpv.so>   Hace el .jar con la forma del de media_kit v1.1.7.
set -euo pipefail
abi=$1; dir=$(cd "$2" && pwd)
case $abi in
  armeabi-v7a) md5=22e21526fefc0a2b8f17adbec9f57590 ;;
  arm64-v8a) md5=83df25b61193af8fa815e373143ac9af ;;
  x86_64) md5=6fa26bf0459b11f1c0b0dbc29e5b940d ;;
  *) exit 2 ;;
esac
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
curl -fsSL "https://github.com/media-kit/libmpv-android-video-build/releases/download/v1.1.7/default-$abi.jar" -o "$tmp/original.jar"
echo "$md5  $tmp/original.jar" | md5sum -c --quiet
mkdir -p "$tmp/lib/$abi"
unzip -qj "$tmp/original.jar" "lib/$abi/libmediakitandroidhelper.so" -d "$tmp/lib/$abi"
cp "$dir/libmpv.so" "$tmp/lib/$abi/"
# Fecha fija y orden fijo: el mismo libmpv.so da siempre el mismo .jar.
find "$tmp/lib" -exec touch -d '2025-01-01T00:00:00Z' {} +
rm -f "$dir/rensi-$abi.jar"
(cd "$tmp" && TZ=UTC zip -qX "$dir/rensi-$abi.jar" "lib/$abi/libmediakitandroidhelper.so" "lib/$abi/libmpv.so")
(cd "$dir" && sha256sum "rensi-$abi.jar" > "rensi-$abi.jar.sha256")
