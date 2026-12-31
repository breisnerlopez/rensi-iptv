#!/bin/bash
# fuentes.sh <archivo.tar.gz>   Junta todo el código de la libmpv propia, para adjuntarlo a la entrega.
# La LGPL pide ofrecer las fuentes exactas; así no dependen de enlaces ajenos.
# Después de compilar.sh, con el mismo MOTOR_DIR. Dentro van las fuentes originales, la
# receta de media_kit y esta carpeta (parches, opciones y guion).
set -euo pipefail
AQUI=$(cd "$(dirname "$0")" && pwd)
MOTOR_DIR=${MOTOR_DIR:-$AQUI/../../build/motor}
D=$MOTOR_DIR/receta/buildscripts/deps
destino=$(realpath -m "$1")
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
F=$tmp/rensi-libmpv-fuentes; mkdir -p "$F"
for dep in mpv ffmpeg fribidi mbedtls dav1d freetype harfbuzz; do
  git -C "$D/$dep" archive --format=tar --prefix="$dep/" HEAD | tar -x -C "$F"
done
git -C "$MOTOR_DIR/receta" archive --format=tar --prefix=receta/ HEAD | tar -x -C "$F"
cp "$MOTOR_DIR/libass.tar" "$MOTOR_DIR/libxml2.tar" "$F/"
mkdir "$F/rensi"; git -C "$AQUI" archive --format=tar HEAD . | tar -x -C "$F/rensi"
tar --sort=name --owner=0 --group=0 --numeric-owner --mtime=@1735689600 -C "$tmp" -c rensi-libmpv-fuentes |
  gzip -9n > "$destino"
sha256sum "$destino"
