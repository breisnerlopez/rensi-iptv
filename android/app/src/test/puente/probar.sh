#!/bin/bash
# Prueba rensi_mpv.c en el equipo contra una libmpv de mentira. Necesita gcc y un JDK.
set -euo pipefail
d=$(cd "$(dirname "$0")" && pwd); o=$(mktemp -d); trap 'rm -rf "$o"' EXIT
j=$(dirname "$(dirname "$(readlink -f "$(command -v javac)")")")
w="-Wall -Wextra -Werror -fPIC -shared -fsanitize=undefined -fno-sanitize-recover"
gcc $w -o "$o/libmpv.so" "$d/mpv_falsa.c"
gcc $w -I"$j/include" -I"$j/include/linux" -o "$o/librensi_mpv.so" "$d/../../main/cpp/rensi_mpv.c" -ldl -lpthread
javac -d "$o" "$d/android/view/Surface.java" "$d/info/breisner/rensi/iptv/videoplane/MpvNativo.java"
LD_LIBRARY_PATH=$o java -Xcheck:jni -Djava.library.path="$o" -cp "$o" info.breisner.rensi.iptv.videoplane.MpvNativo
