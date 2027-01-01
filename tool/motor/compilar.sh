#!/bin/bash
# Compila la libmpv de Rensi: la receta de media_kit (libmpv-android-video-build
# v1.1.7, la misma que trae la app) con más piezas de FFmpeg y un parche de mpv.
#
#   tool/motor/compilar.sh [armeabi-v7a] [arm64-v8a] [x86_64] [host]
#
# «host» es para Linux: sirve para probar los parches sin un aparato (prueba_campos.sh).
# La app solo lleva la de armeabi-v7a (android/app/build.gradle.kts); sumas.txt, igual.
# Entorno: MOTOR_DIR (trabajo, ~5 GB; por defecto build/motor), ANDROID_HOME con
# el NDK 25.2.9519653, NUCLEOS. Hace falta make, pkg-config, python3 con venv, git,
# curl, zip, unzip y, para x86_64 y host, nasm 2.16.03.
# Sale en $MOTOR_DIR/salida/<abi>/: libmpv.so y, en Android, el .jar.
#
# Es reproducible: siempre parte de cero, con fuentes y herramientas fijadas, y el
# resultado no lleva fecha ni carpetas de la máquina. Al acabar compara cada .jar con
# sumas.txt, que es lo que Gradle acepta. Si el cambio es a propósito,
# ACTUALIZAR_SUMAS=1 escribe las nuevas.
set -euo pipefail

AQUI=$(cd "$(dirname "$0")" && pwd)
RAIZ=$(cd "$AQUI/../.." && pwd)
MOTOR_DIR=${MOTOR_DIR:-$RAIZ/build/motor}
NDK=25.2.9519653
export NUCLEOS=${NUCLEOS:-$(nproc)}
export SOURCE_DATE_EPOCH=1735689600 LC_ALL=C TZ=UTC
ABIS=("$@"); [ $# -gt 0 ] || ABIS=(armeabi-v7a arm64-v8a x86_64)

mkdir -p "$MOTOR_DIR"
MOTOR_DIR=$(cd "$MOTOR_DIR" && pwd -P)
RECETA=$MOTOR_DIR/receta
SCRIPTS=$RECETA/buildscripts
DEPS=$SCRIPTS/deps

falla() { echo "$*" >&2; exit 1; }

# --- Herramientas ------------------------------------------------------------
CADENA=${ANDROID_HOME:?falta ANDROID_HOME}/ndk/$NDK/toolchains/llvm/prebuilt/linux-x86_64/bin
sha256sum -c --quiet <<S || falla "El NDK $NDK no es el esperado"
4e3f5ab4aed2139f942d2bfbab57bcb5daf33a24189658d01f28d37c91ada79a  $CADENA/clang-14
d3c6662e701b187320f35cf5a6efe65ec855559be26c73be06324d930bdf11da  $CADENA/lld
S
if [[ " ${ABIS[*]} " =~ \ (x86_64|host)\  ]]; then
  [[ "$(nasm -v)" == *" 2.16.03"* ]] || falla "Hace falta nasm 2.16.03: $(nasm -v)"
fi
[ -x "$MOTOR_DIR/herramientas/bin/pip" ] || python3 -m venv "$MOTOR_DIR/herramientas"
"$MOTOR_DIR/herramientas/bin/pip" install -q --disable-pip-version-check \
  --only-binary :all: --require-hashes -r "$AQUI/requisitos.txt"
export PATH="$MOTOR_DIR/herramientas/bin:$PATH"

# --- Fuentes -----------------------------------------------------------------
fuente() { # carpeta, repositorio, etiqueta, commit
  if [ "$(git -C "$DEPS/$1" rev-parse HEAD 2>/dev/null)" != "$4" ]; then
    rm -rf "${DEPS:?}/$1"
    git -c advice.detachedHead=false clone -q --depth 1 --branch "$3" "$2" "$DEPS/$1"
    [ "$(git -C "$DEPS/$1" rev-parse HEAD)" = "$4" ] || falla "$1: la etiqueta $3 ya no apunta a $4"
  fi
  limpia "$DEPS/$1"
}

limpia() { git -C "$1" reset -q --hard && git -C "$1" clean -ffdxq; }

paquete() { # carpeta, dirección, sha256. Trae `configure`: no hacen falta autotools.
  local tar=$MOTOR_DIR/$1.tar
  sha256sum -c --status <<<"$3  $tar" 2>/dev/null || curl -fsSL "$2" -o "$tar"
  sha256sum -c --quiet <<<"$3  $tar"
  rm -rf "${DEPS:?}/$1"; mkdir -p "$DEPS/$1"
  tar -xf "$tar" -C "$DEPS/$1" --strip-components=1
}

if [ ! -d "$RECETA" ]; then
  git clone -q https://github.com/media-kit/libmpv-android-video-build "$RECETA"
fi
git -C "$RECETA" -c advice.detachedHead=false checkout -qf fe8c3ac1a91c09aa6fb1deccbc833f1bafa54768
git -C "$RECETA" clean -fdq buildscripts/patches
git -C "$RECETA" apply --whitespace=nowarn "$AQUI/parches/receta.patch"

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
limpia "$DEPS/mpv"
# mpv graba `git describe`: su longitud depende de cuántos objetos haya en el clon.
git -C "$DEPS/mpv" config core.abbrev 10
# Sus archivos generados ya vienen en la etiqueta. Con la fecha de los demás, make a
# veces intenta rehacerlos y pide paquetes de Python.
(cd "$DEPS/mbedtls" && touch library/{error,version_features,ssl_debug_helpers_generated}.c \
  library/psa_crypto_driver_wrappers.* programs/psa/psa_constant_names_generated.c \
  programs/test/query_config.c)

# Parches: los de la receta y los nuestros.
cp "$AQUI"/parches/rensi_*.patch "$SCRIPTS/patches/mpv/"
cp "$AQUI"/parches/ffmpeg_*.patch "$SCRIPTS/patches/ffmpeg/"
for dep in ffmpeg mpv; do
  for p in "$SCRIPTS/patches/$dep"/*.patch; do
    git -C "$DEPS/$dep" apply --whitespace=nowarn "$p"
  done
done

# Lo que Rensi añade a FFmpeg como archivo entero; el parche solo lo da de alta.
cp "$AQUI"/ffmpeg/*.c "$DEPS/ffmpeg/libavcodec/"

# FFmpeg: lo de siempre más las opciones de ffmpeg.txt.
cp "$SCRIPTS/flavors/default.sh" "$SCRIPTS/scripts/ffmpeg.sh"
RENSI_FFMPEG=$(sed -E 's/#.*//' "$AQUI/ffmpeg.txt" | xargs)
export RENSI_FFMPEG
mkdir -p "$SCRIPTS/sdk"
ln -sfn "$ANDROID_HOME" "$SCRIPTS/sdk/android-sdk-linux"

# Compiladores que cambian la carpeta de trabajo por «.» en lo que graban
# (`__FILE__`, depuración): así da igual dónde se compile.
rm -rf "$SCRIPTS/envoltorios"; mkdir "$SCRIPTS/envoltorios"
for t in armv7a-linux-androideabi21 aarch64-linux-android21 x86_64-linux-android21; do
  for c in clang clang++; do
    printf '#!/bin/sh\nexec "%s" -ffile-prefix-map="%s"=. "$@"\n' \
      "$CADENA/$t-$c" "$SCRIPTS" > "$SCRIPTS/envoltorios/$t-$c"
  done
done
chmod +x "$SCRIPTS"/envoltorios/*

# --- Compilar ----------------------------------------------------------------
for abi in "${ABIS[@]}"; do
  case $abi in
    armeabi-v7a) arch=armv7l ;;
    arm64-v8a) arch=arm64 ;;
    x86_64|host) arch=$abi ;;
    *) echo "No conozco la arquitectura $abi" >&2; exit 2 ;;
  esac
  inicio=$SECONDS
  rm -rf "$SCRIPTS/prefix/$abi"
  (cd "$SCRIPTS" && ./build.sh --arch "$arch") > "$MOTOR_DIR/$abi.log" 2>&1 ||
    { tail -40 "$MOTOR_DIR/$abi.log" >&2; exit 1; }
  salida=$MOTOR_DIR/salida/$abi
  rm -rf "$salida"; mkdir -p "$salida"
  cp -L "$SCRIPTS/prefix/$abi/lib/libmpv.so" "$salida/"
  if [ "$abi" != host ]; then
    cp "$salida/libmpv.so" "$MOTOR_DIR/libmpv-$abi-simbolos.so"
    "$CADENA/llvm-strip" --strip-all "$salida/libmpv.so"
    ! grep -qaF "$MOTOR_DIR" "$salida/libmpv.so" || falla "$abi: quedan carpetas de esta máquina en libmpv.so"
    # `libmediakitandroidhelper.so` no cambia: se toma del paquete original.
    "$AQUI/empaquetar.sh" "$abi" "$salida"
  fi
  "$CADENA/llvm-nm" -D --defined-only "$salida/libmpv.so" > "$MOTOR_DIR/$abi.simbolos"
  for s in mpv_create rensi_subs_set_callback rensi_subs_free rensi_subs_now av_bsf_list_parse_str; do
    grep -q " $s\$" "$MOTOR_DIR/$abi.simbolos" || falla "$abi: falta $s"
  done
  echo "$abi: $(stat -c %s "$salida/libmpv.so") bytes, $((SECONDS - inicio)) s"
done

# --- Sumas -------------------------------------------------------------------
mal=0
for abi in "${ABIS[@]}"; do
  [ "$abi" != host ] || continue
  suma=$(sha256sum "$MOTOR_DIR/salida/$abi/rensi-$abi.jar" | cut -d' ' -f1)
  if [ "${ACTUALIZAR_SUMAS:-}" = 1 ]; then
    sed -i "/  rensi-$abi\.jar\$/d" "$AQUI/sumas.txt"
    echo "$suma  rensi-$abi.jar" >> "$AQUI/sumas.txt"
  elif ! grep -qx "$suma  rensi-$abi.jar" "$AQUI/sumas.txt"; then
    echo "$abi: el .jar no es el de sumas.txt ($suma)" >&2; mal=1
  fi
done
exit $mal
