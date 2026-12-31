#!/bin/bash
# empaquetar.sh <abi> <carpeta con libmpv.so>   Hace el .jar con la forma del de media_kit v1.1.7.
set -euo pipefail
abi=$1; dir=$(cd "$2" && pwd)
case $abi in
  armeabi-v7a) suma=8ead114fc5a43348d89dc0eb8f41823e549b15115c29f73ee26973f973620995 ;;
  arm64-v8a) suma=4363dfa5d3d415b91c1f16f6fb90c3fe59a77dfd3f9b824d2b24b492d6b09df9 ;;
  x86_64) suma=90268cd15f0766e07fb8e427388c621161177c9eb343c544f327bd63232bb236 ;;
  *) exit 2 ;;
esac
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
curl -fsSL "https://github.com/media-kit/libmpv-android-video-build/releases/download/v1.1.7/default-$abi.jar" -o "$tmp/original.jar"
echo "$suma  $tmp/original.jar" | sha256sum -c --quiet
mkdir -p "$tmp/lib/$abi"
unzip -qj "$tmp/original.jar" "lib/$abi/libmediakitandroidhelper.so" -d "$tmp/lib/$abi"
cp "$dir/libmpv.so" "$tmp/lib/$abi/"
# Fecha fija y orden fijo: el mismo libmpv.so da siempre el mismo .jar.
find "$tmp/lib" -exec touch -d '2025-01-01T00:00:00Z' {} +
rm -f "$dir/rensi-$abi.jar"
(cd "$tmp" && TZ=UTC zip -qX "$dir/rensi-$abi.jar" "lib/$abi/libmediakitandroidhelper.so" "lib/$abi/libmpv.so")
(cd "$dir" && sha256sum "rensi-$abi.jar" > "rensi-$abi.jar.sha256")
