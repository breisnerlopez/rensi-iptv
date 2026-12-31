#!/bin/bash
# Compila la libmpv de Rensi: la receta de media_kit (libmpv-android-video-build
# v1.1.7, la misma que trae la app) con más piezas de FFmpeg y un parche de mpv.
#
#   tool/motor/compilar.sh [armeabi-v7a] [arm64-v8a] [x86_64] [host]
#
# «host» es para Linux: sirve para probar el parche sin un aparato.
# Entorno: MOTOR_DIR (trabajo, ~5 GB; por defecto build/motor), ANDROID_HOME con
# el NDK 25.2.9519653, NUCLEOS. Hace falta meson, ninja, nasm (x86_64 y host),
# make, pkg-config, python3 con jsonschema y jinja2, git, curl, zip y unzip.
# Sale en $MOTOR_DIR/salida/<abi>/: libmpv.so y, en Android, el .jar.
set -euo pipefail

AQUI=$(cd "$(dirname "$0")" && pwd)
RAIZ=$(cd "$AQUI/../.." && pwd)
MOTOR_DIR=${MOTOR_DIR:-$RAIZ/build/motor}
NDK=25.2.9519653
NUCLEOS=${NUCLEOS:-$(nproc)}
ABIS=("$@"); [ $# -gt 0 ] || ABIS=(armeabi-v7a arm64-v8a x86_64)

RECETA=$MOTOR_DIR/receta
SCRIPTS=$RECETA/buildscripts
DEPS=$SCRIPTS/deps
mkdir -p "$MOTOR_DIR"

fuente() { # carpeta, repositorio, etiqueta, commit
  [ "$(git -C "$DEPS/$1" rev-parse HEAD 2>/dev/null)" = "$4" ] && return
  rm -rf "${DEPS:?}/$1"
  git -c advice.detachedHead=false clone -q --depth 1 --branch "$3" "$2" "$DEPS/$1"
  [ "$(git -C "$DEPS/$1" rev-parse HEAD)" = "$4" ] ||
    { echo "$1: la etiqueta $3 ya no apunta a $4" >&2; exit 1; }
}

paquete() { # carpeta, dirección, sha256. Trae `configure`: no hacen falta autotools.
  [ -f "$DEPS/$1/configure" ] && return
  curl -fsSL "$2" -o "$MOTOR_DIR/$1.tar"
  echo "$3  $MOTOR_DIR/$1.tar" | sha256sum -c --quiet
  mkdir -p "$DEPS/$1"
  tar -xf "$MOTOR_DIR/$1.tar" -C "$DEPS/$1" --strip-components=1
}

if [ ! -d "$RECETA" ]; then
  git clone -q https://github.com/media-kit/libmpv-android-video-build "$RECETA"
fi
git -C "$RECETA" -c advice.detachedHead=false checkout -qf fe8c3ac1a91c09aa6fb1deccbc833f1bafa54768
git -C "$RECETA" apply "$AQUI/parches/receta.patch"

mkdir -p "$DEPS"
fuente mbedtls  https://github.com/Mbed-TLS/mbedtls v3.4.0 1873d3bfc2da771672bd8e7e8f41f57e0af77f33
fuente dav1d    https://code.videolan.org/videolan/dav1d.git 1.2.0 676a864a11af2c0522e1f992e770589543894686
fuente ffmpeg   https://github.com/FFmpeg/FFmpeg n6.0 ea3d24bbe3c58b171e55fe2151fc7ffaca3ab3d2
fuente freetype https://gitlab.freedesktop.org/freetype/freetype.git VER-2-13-0 de8b92dd7ec634e9e2b25ef534c54a3537555c11
fuente fribidi  https://github.com/fribidi/fribidi v1.0.12 6428d8469e536bcbb6e12c7b79ba6659371c435a
fuente harfbuzz https://github.com/harfbuzz/harfbuzz 7.2.0 a321c4fee56b15247c10f9aa3db7e7ccb3b8173b
paquete libass  https://github.com/libass/libass/releases/download/0.17.1/libass-0.17.1.tar.gz \
  d653be97198a0543c69111122173c41a99e0b91426f9e17f06a858982c2fb03d
paquete libxml2 https://download.gnome.org/sources/libxml2/2.10/libxml2-2.10.3.tar.xz \
  5d2cc3d78bec3dbe212a9d7fa629ada25a7da928af432c93060ff5c17ee28a9c
if [ ! -d "$DEPS/mpv" ]; then
  git clone -q --filter=blob:none --no-checkout https://github.com/mpv-player/mpv "$DEPS/mpv"
fi
git -C "$DEPS/mpv" -c advice.detachedHead=false checkout -qf 78d43740f52db817d98bcf24fb30a76ab6fa13ff

# Parches: los de la receta y los nuestros. mpv y FFmpeg se dejan limpios antes.
cp "$AQUI"/parches/rensi_*.patch "$SCRIPTS/patches/mpv/"
for dep in ffmpeg mpv; do
  git -C "$DEPS/$dep" reset -q --hard
  git -C "$DEPS/$dep" clean -fdq -e '_build*'
  for p in "$SCRIPTS/patches/$dep"/*.patch; do
    git -C "$DEPS/$dep" apply --whitespace=nowarn "$p"
  done
done

# FFmpeg: lo de siempre más las opciones de ffmpeg.txt.
cp "$SCRIPTS/flavors/default.sh" "$SCRIPTS/scripts/ffmpeg.sh"
RENSI_FFMPEG=$(sed -E 's/#.*//' "$AQUI/ffmpeg.txt" | xargs)
export RENSI_FFMPEG NUCLEOS
mkdir -p "$SCRIPTS/sdk"
ln -sfn "${ANDROID_HOME:?falta ANDROID_HOME}" "$SCRIPTS/sdk/android-sdk-linux"
CADENA=$ANDROID_HOME/ndk/$NDK/toolchains/llvm/prebuilt/linux-x86_64/bin

for abi in "${ABIS[@]}"; do
  case $abi in
    armeabi-v7a) arch=armv7l ;;
    arm64-v8a) arch=arm64 ;;
    x86_64|host) arch=$abi ;;
    *) echo "No conozco la arquitectura $abi" >&2; exit 2 ;;
  esac
  inicio=$SECONDS
  (cd "$SCRIPTS" && ./build.sh --arch "$arch") > "$MOTOR_DIR/$abi.log" 2>&1 ||
    { tail -40 "$MOTOR_DIR/$abi.log" >&2; exit 1; }
  salida=$MOTOR_DIR/salida/$abi
  rm -rf "$salida"; mkdir -p "$salida"
  cp -L "$SCRIPTS/prefix/$abi/lib/libmpv.so" "$salida/"
  if [ "$abi" != host ]; then
    cp "$salida/libmpv.so" "$MOTOR_DIR/libmpv-$abi-simbolos.so"
    "$CADENA/llvm-strip" --strip-all "$salida/libmpv.so"
    # `libmediakitandroidhelper.so` no cambia: se toma del paquete original.
    "$AQUI/empaquetar.sh" "$abi" "$salida"
  fi
  "$CADENA/llvm-nm" -D --defined-only "$salida/libmpv.so" > "$MOTOR_DIR/$abi.simbolos"
  for s in mpv_create rensi_subs_set_callback rensi_subs_free; do
    grep -q " $s\$" "$MOTOR_DIR/$abi.simbolos" || { echo "$abi: falta $s" >&2; exit 1; }
  done
  echo "$abi: $(stat -c %s "$salida/libmpv.so") bytes, $((SECONDS - inicio)) s"
done
