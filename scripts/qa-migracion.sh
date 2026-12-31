#!/bin/bash
# qa-migracion.sh SERIE [todo|tv]…   Ensayo de actualización 2.23.0 → esta rama en un emulador.
#   todo  dos listas, favoritos, historial, ajustes, PIN…  (por defecto se pasan los dos)
#   tv    lo que hay en una TV con 2.23.0, que solo recibe del móvil
# Variables: BASE=origin/main (versión vieja), NUEVA=HEAD, SALIDA=carpeta de resultados,
#   TRABAJO=árboles y APK (se reutilizan si no cambió el commit), PELIS/SERIES/CANALES,
#   COMPILA y PREPARA = prefijos para las órdenes pesadas (colas de una máquina compartida).
# Solo emuladores: instala y borra el paquete info.breisner.rensi.iptv.ensayo.
set -euo pipefail
S=${1:?serie del emulador (emulator-…)}; shift
[[ $S == emulator-* || $S == 127.0.0.1:* ]] || { echo "solo emuladores: $S" >&2; exit 2; }
[ $# -gt 0 ] || set -- todo tv
R=$(cd "$(dirname "$0")/.." && pwd); E=$R/tool/ensayo_migracion
BASE=$(git -C "$R" rev-parse "${BASE:-origin/main}"); NUEVA=$(git -C "$R" rev-parse "${NUEVA:-HEAD}")
TRABAJO=${TRABAJO:-${TMPDIR:-/tmp}/ensayo-migracion}; SALIDA=${SALIDA:-$TRABAJO/resultados}
PKG=info.breisner.rensi.iptv.ensayo; D=/sdcard/Android/data/$PKG/files/ensayo
P1=${PUERTO:-8961}; P2=$((P1+1)); CLAVE=clave-de-ensayo
mkdir -p "$TRABAJO" "$SALIDA"
A() { adb -s "$S" "$@" </dev/null; }

compila() { # vieja|nueva commit
  local n=$1 c=$2 t=$TRABAJO/$1 apk; apk=$TRABAJO/$n.apk
  local marca; marca="$c $(cat "$E"/comun.dart.txt "$E/$n.dart.txt" | sha1sum | cut -c1-12) $(A shell getprop ro.product.cpu.abi | tr -d '\r')"
  [ "$(cat "$apk.de" 2>/dev/null)" = "$marca" ] && [ -f "$apk" ] && { echo "$n: APK ya compilado"; return; }
  [ -d "$t" ] || git -C "$R" worktree add --detach "$t" "$c" >/dev/null 2>&1
  git -C "$t" checkout -q -f --detach "$c"
  cp "$E/comun.dart.txt" "$t/lib/ensayo_main.dart"; cp "$E/$n.dart.txt" "$t/lib/ensayo_propio.dart"
  sed -i "s/applicationId = \"info.breisner.rensi.iptv\"/applicationId = \"$PKG\"/" "$t/android/app/build.gradle.kts"
  # Misma clave en las dos: la de depuración de esta máquina.
  local k=${LLAVE:-$HOME/.android/debug.keystore}
  printf 'storePassword=android\nkeyPassword=android\nkeyAlias=androiddebugkey\nstoreFile=%s\n' "$k" >"$t/android/key.properties"
  local plat=android-x64; [[ $marca == *arm64* ]] && plat=android-arm64
  ( cd "$t"
    if [ "$(cat .dart_tool/ensayo 2>/dev/null)" != "$c" ]; then
      if [ -f tool/bootstrap.sh ]; then ${PREPARA:-} bash tool/bootstrap.sh
      else ${PREPARA:-} flutter pub get; ${PREPARA:-} dart run build_runner build --delete-conflicting-outputs; fi
      echo "$c" >.dart_tool/ensayo
    fi
    ${COMPILA:-} flutter build apk --release -t lib/ensayo_main.dart --target-platform $plat
  ) >"$TRABAJO/$n.log" 2>&1 || { tail -30 "$TRABAJO/$n.log" >&2; echo "no compila: $n" >&2; exit 1; }
  cp "$t/build/app/outputs/flutter-apk/app-release.apk" "$apk"; echo "$marca" >"$apk.de"
}
abre() { # abre la app y espera a que atienda
  A shell am force-stop $PKG; A shell rm -f $D/listo.json
  A shell am start -W -n $PKG/info.breisner.rensi.iptv.MainActivity >"$O/$1-arranque.txt"
  local t=$((SECONDS+180)); until A shell cat $D/listo.json 2>/dev/null | grep -q primer_cuadro; do
    [ $SECONDS -lt $t ] || { echo "FALLO: la app no arrancó ($1)"; A exec-out screencap -p >"$O/$1.png"; return 1; }; sleep 1; done
  A shell cat $D/listo.json >"$O/$1-tiempos.json"
}
manda() { # salida orden argumento…
  A shell "rm -f $D/$1.json; echo '$*' >$D/orden.tmp && mv $D/orden.tmp $D/orden.txt"
  local t=$((SECONDS+600)); until A shell "[ -f $D/$1.json ]"; do [ $SECONDS -lt $t ] || { echo "FALLO: sin respuesta a $1" >&2; return 1; }; sleep 1; done
  A pull "$D/$1.json" "$O/$1.json" >/dev/null 2>&1
  ! grep -q '^{"error"' "$O/$1.json" || { echo "FALLO en $1:"; head -c 1500 "$O/$1.json"; echo; return 1; }
}
foto() { sleep "${2:-4}"; A exec-out screencap -p >"$O/$1.png"; }
textos() { A shell "uiautomator dump /sdcard/ensayo.xml >/dev/null 2>&1; cat /sdcard/ensayo.xml; rm -f /sdcard/ensayo.xml"; }
visible() { # ¿lo que se veía al abrir sigue a la vista?
  printf '\n| En la pantalla de inicio | 2.23.0 | Nueva |\n|---|---|---|\n'
  local t a b; for t in "A medias" "Enviada con cuenta" "Episodio enviado"; do
    a=no; b=no; grep -q "$t" "$O/vieja.xml" && a=sí; grep -q "$t" "$O/segundo.xml" && b=sí
    [ $a$b != síno ] || { b="**NO**"; malo=1; }; echo "| $t | $a | $b |"; done
}
instala() { A install "$@" >/dev/null; A shell pm grant $PKG android.permission.POST_NOTIFICATIONS 2>/dev/null || true; }

git -C "$R" rev-parse --verify -q "$NUEVA:tool/ensayo_migracion" >/dev/null || echo "aviso: la versión nueva no lleva este ensayo; se usan los archivos de $R"
compila vieja "$BASE"; compila nueva "$NUEVA"
python3 -I "$R/scripts/fake_panel.py" --port $P1 --movies ${PELIS:-17500} --series ${SERIES:-5100} --live ${CANALES:-2600} >/dev/null 2>&1 & W1=$!
python3 -I "$R/scripts/fake_panel.py" --port $P2 >/dev/null 2>&1 & W2=$!
trap 'kill $W1 $W2 2>/dev/null || true' EXIT
H1=http://10.0.2.2:$P1; H2=http://10.0.2.2:$P2; malo=0

for caso in "$@"; do
  O=$SALIDA/$caso; rm -rf "$O"; mkdir -p "$O"; echo "== $caso"
  A uninstall $PKG >/dev/null 2>&1 || true
  instala "$TRABAJO/vieja.apk"; abre vieja
  if [ "$caso" = tv ]; then manda siembra sembrar-tv $H1; else manda siembra sembrar $H1 $H2; manda exporta exportar $CLAVE
    A pull $D/copia.json "$O/" >/dev/null 2>&1; A pull $D/copia.aipbak "$O/" >/dev/null 2>&1; fi
  abre vieja2; manda antes volcar; foto vieja; textos >"$O/vieja.xml"
  A logcat -c
  instala -r "$TRABAJO/nueva.apk"; abre nueva; manda despues volcar antes; foto nueva 1
  sleep "${REPOSO:-60}"; manda reposo volcar antes; foto reposo 1
  abre nueva2; manda segundo volcar antes; foto segundo; textos >"$O/segundo.xml"
  A logcat -d -b main,crash | grep -E 'FATAL|Uncaught|ANR in|\[bd\]|E/flutter' | grep -v Gralloc | sed -E 's#[a-z]+://[^ ]+#URL#g' >"$O/errores.txt" || true
  python3 -I "$E/comparar.py" actualiza "$O" | tee "$O/tabla.md" || malo=1
  visible >"$O/visible.md"; cat "$O/visible.md"
  if [ "$caso" = todo ]; then
    for f in copia.json "copia.aipbak $CLAVE"; do
      A uninstall $PKG >/dev/null; instala "$TRABAJO/nueva.apk"; abre limpia; A push "$O/${f%% *}" $D/ >/dev/null 2>&1
      n=restaurada-${f%% *}; manda "$n-informe" importar $f || { malo=1; continue; }; abre restaurada; A push "$O/antes.json" $D/ >/dev/null 2>&1
      manda "$n" volcar antes; foto "$n"
      python3 -I "$E/comparar.py" restaura "$O" "$n" | tee "$O/tabla-$n.md" || malo=1
    done
  fi
done
[ $malo = 0 ] && echo VERDE || { echo "ROJO: hay pérdidas"; exit 1; }
