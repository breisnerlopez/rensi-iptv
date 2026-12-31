#!/bin/bash
# qa-migracion.sh [SERIE] [APK…] [todo|tv]…   Ensayo de actualización desde 2.23.0 en un emulador.
#   APK…  se instalan uno tras otro sobre 2.23.0 y se compara lo que queda: con uno, 18 → su
#         esquema; con dos (p. ej. uno de esquema 19 y otro de 20), también el paso intermedio.
#         Vale cualquier APK de Rensi (QA o de entrega) con la ABI del emulador: 2.23.0 se compila
#         con su paquete y se refirma una copia con la clave de pruebas.
#   sin APK: compila NUEVA (HEAD) y prueba además restaurar en ella la copia hecha con 2.23.0.
#   todo  dos listas, favoritos, historial, ajustes, PIN…  (por defecto se pasan los dos)
#   tv    lo que hay en una TV con 2.23.0, que solo recibe del móvil
# SERIE: si falta, el único emulador encendido. Acaba en VERDE (0) o ROJO (1).
# Variables: BASE=origin/main (versión vieja), NUEVA=HEAD, SALIDA=carpeta de resultados,
#   TRABAJO=árboles y APK (se reutilizan si no cambió el commit), PELIS/SERIES/CANALES,
#   LLAVE=almacén de claves de pruebas (por defecto ~/.android/debug.keystore), REPOSO=60 s,
#   PUERTO=8961 (y el siguiente) para los paneles falsos, BORRA=1 si el paquete ya está instalado,
#   COMPILA y PREPARA = prefijos para las órdenes pesadas (colas de una máquina compartida).
#   OFICIAL=apk  el APK publicado de 2.23.0. Ensayo con la firma REAL: 2.23.0 publicada en lugar de la
#         compilada, y los APK… encima tal cual, sin refirmar (`install -r` comprueba la firma de verdad).
#         Exige un emulador con root (imagen google_apis); TELE=1 lo hace pasar por una TV.
# Al terminar desinstala el paquete ensayado: solo emuladores.
set -euo pipefail
if [[ ${1:-} == emulator-* || ${1:-} == 127.0.0.1:* ]]; then S=$1; shift; else
  mapfile -t vivos < <(adb devices | awk '$1 ~ /^emulator-/ && $2 == "device" {print $1}')
  [ ${#vivos[@]} = 1 ] || { echo "indica la serie: hay ${#vivos[@]} emuladores encendidos" >&2; exit 2; }
  S=${vivos[0]}
fi
APKS=()
while [[ ${1:-} == *.apk ]]; do [ -f "$1" ] || { echo "no existe: $1" >&2; exit 2; }; APKS+=("$(realpath "$1")"); shift; done
[ $# -gt 0 ] || set -- todo tv
for c in "$@"; do [[ $c == todo || $c == tv ]] || { echo "caso desconocido: $c" >&2; exit 2; }; done
R=$(cd "$(dirname "$0")/.." && pwd); E=$R/tool/ensayo_migracion
BASE=$(git -C "$R" rev-parse "${BASE:-origin/main}"); NUEVA=$(git -C "$R" rev-parse "${NUEVA:-HEAD}")
TRABAJO=${TRABAJO:-${TMPDIR:-/tmp}/ensayo-migracion}; SALIDA=${SALIDA:-$TRABAJO/resultados}
LLAVE=${LLAVE:-$HOME/.android/debug.keystore}; PKG=info.breisner.rensi.iptv.ensayo
P1=${PUERTO:-8961}; P2=$((P1+1)); CLAVE=clave-de-ensayo
mkdir -p "$TRABAJO" "$SALIDA"
A() { adb -s "$S" "$@" </dev/null; }
ABI=$(A shell getprop ro.product.cpu.abi | tr -d '\r')

if [ ${#APKS[@]} -gt 0 ]; then
  SDK=$(ls -d "${ANDROID_HOME:?falta ANDROID_HOME}"/build-tools/* | sort -V | tail -1); PKG=
  for i in "${!APKS[@]}"; do
    ficha=$("$SDK/aapt2" dump badging "${APKS[$i]}"); p=$(sed -n "s/^package: name='\([^']*\)'.*/\1/p" <<<"$ficha")
    grep -q "^native-code:.*'$ABI'" <<<"$ficha" || { echo "${APKS[$i]} no lleva $ABI, la ABI del emulador" >&2; exit 2; }
    [ "${PKG:-$p}" = "$p" ] || { echo "los APK son de paquetes distintos: $PKG y $p" >&2; exit 2; }
    PKG=$p
    if [ -n "${OFICIAL:-}" ]; then cp "${APKS[$i]}" "$TRABAJO/ensayado-$i.apk"; continue; fi
    "$SDK/apksigner" sign --ks "$LLAVE" --ks-pass pass:android --out "$TRABAJO/ensayado-$i.apk" "${APKS[$i]}"
  done
fi
D=/sdcard/Android/data/$PKG/files/ensayo
if A shell pm path $PKG | grep -q . && [ $PKG != info.breisner.rensi.iptv.ensayo ] && [ "${BORRA:-}" != 1 ]; then
  echo "$PKG ya está instalado en $S y el ensayo lo borraría con sus datos; BORRA=1 para seguir" >&2; exit 2; fi

espera_android() { # tras reiniciar el entorno de Android
  local t=$((SECONDS+240)); sleep 5
  until [ "$(A shell getprop sys.boot_completed | tr -d '\r')" = 1 ] && A shell pm path android 2>/dev/null | grep -q .; do
    [ $SECONDS -lt $t ] || { echo "Android no volvió a arrancar" >&2; exit 2; }; sleep 2; done
  sleep 15; A shell 'input keyevent KEYCODE_WAKEUP; wm dismiss-keyguard' >/dev/null 2>&1 || true
}
cambia_apk() { # deja otro APK en el sitio del instalado, con sus datos, su uid y su llavero intactos
  # Los datos los siembra 2.23.0 compilada aquí, que no puede llevar la firma real. Se quita la firma
  # apuntada en packages.xml y Android la vuelve a tomar del APK que encuentre.
  local ruta x=/data/system/packages.xml
  A shell am force-stop $PKG; ruta=$(A shell pm path $PKG | tr -d '\r' | sed -n 's/^package://p' | head -1)
  A shell 'sync; sleep 12; stop; setprop sys.boot_completed 0; sleep 3'
  # El original lleva fs-verity: no se puede reescribir, hay que sustituirlo.
  A shell "abx2xml $x /data/local/tmp/p.xml"; A pull /data/local/tmp/p.xml "$TRABAJO/p.xml" >/dev/null 2>&1
  python3 -I "$E/quita_firma.py" "$TRABAJO/p.xml" $PKG
  A push "$TRABAJO/p.xml" /data/local/tmp/p.xml >/dev/null 2>&1
  A shell "xml2abx /data/local/tmp/p.xml /data/local/tmp/p.abx && rm -f $x && cp /data/local/tmp/p.abx $x && chown system:system $x && chmod 640 $x && restorecon $x; rm -f $x.reservecopy /data/system/packages-backup.xml; rm -rf /data/system/package_cache/*"
  A push "$1" /data/local/tmp/otro.apk >/dev/null 2>&1
  A shell "cat /data/local/tmp/otro.apk >$ruta; rm -rf ${ruta%/*}/oat ${ruta%/*}/*.idsig; rm -f /data/local/tmp/otro.apk; start"
  espera_android
}
firma_de() { A pull "$(A shell pm path $PKG | tr -d '\r' | sed -n 's/^package://p' | head -1)" "$TRABAJO/instalado.apk" >/dev/null 2>&1
  "$SDK/apksigner" verify --print-certs "$TRABAJO/instalado.apk" | sed -n 's/.*certificate SHA-256 digest: //p' | head -1; }
version_de() { A shell dumpsys package $PKG | tr -d '\r' | grep -m2 -E 'versionCode|versionName' | xargs; }

compila() { # vieja|nueva|lector commit
  local n=$1 c=$2 t=$TRABAJO/$1 apk=$TRABAJO/$1-$PKG.apk entrada=main; local opciones=()
  # El lector sale del árbol viejo y debe poder instalarse encima de cualquier versión.
  [ $n != lector ] || { t=$TRABAJO/vieja; entrada=lector; opciones=(--build-number 2000000000); }
  local marca; marca="$c $(cat "$E"/{comun,volcado,$n}.dart.txt "$LLAVE" | sha1sum | cut -c1-12) $ABI"
  [ "$(cat "$apk.de" 2>/dev/null)" = "$marca" ] && [ -f "$apk" ] && { echo "$n: APK ya compilado"; return; }
  [ -d "$t" ] || git -C "$R" worktree add --detach "$t" "$c" >/dev/null 2>&1
  git -C "$t" checkout -q -f --detach "$c"
  cp "$E/volcado.dart.txt" "$t/lib/ensayo_volcado.dart"
  if [ $n = lector ]; then cp "$E/lector.dart.txt" "$t/lib/ensayo_lector.dart"
  else cp "$E/comun.dart.txt" "$t/lib/ensayo_main.dart"; cp "$E/$n.dart.txt" "$t/lib/ensayo_propio.dart"; fi
  sed -i "s/applicationId = \"info.breisner.rensi.iptv\"/applicationId = \"$PKG\"/" "$t/android/app/build.gradle.kts"
  # Misma clave en las dos: la de depuración de esta máquina.
  printf 'storePassword=android\nkeyPassword=android\nkeyAlias=androiddebugkey\nstoreFile=%s\n' "$LLAVE" >"$t/android/key.properties"
  local plat=android-x64; [[ $ABI == arm64* ]] && plat=android-arm64
  ( cd "$t"
    if [ "$(cat .dart_tool/ensayo 2>/dev/null)" != "$c" ]; then
      if [ -f tool/bootstrap.sh ]; then ${PREPARA:-} bash tool/bootstrap.sh
      else ${PREPARA:-} flutter pub get; ${PREPARA:-} dart run build_runner build --delete-conflicting-outputs; fi
      echo "$c" >.dart_tool/ensayo
    fi
    ${COMPILA:-} flutter build apk --release -t lib/ensayo_$entrada.dart --target-platform $plat "${opciones[@]}"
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
arranca() { # APK sin buzón: se da por abierta si sigue viva tras el reposo
  A shell am force-stop $PKG; A shell am start -W -n $PKG/info.breisner.rensi.iptv.MainActivity >"$O/$1-arranque.txt"
  sleep "$2"; A shell pidof $PKG >/dev/null || { echo "FALLO: la app se cerró ($1)"; malo=1; }
}
lee_datos() { # instala el lector encima y recoge lo que dejó el último APK
  # Al arrancar Android puede abrir ya la app (reproductor en segundo plano): se cierra otra vez.
  if [ -n "${OFICIAL:-}" ]; then cambia_apk "$TRABAJO/lector-$PKG.apk"; A shell am force-stop $PKG; else
    A shell am force-stop $PKG; instala -r "$TRABAJO/lector-$PKG.apk"; fi; A shell rm -f $D/lectura.json
  A shell am start -W -n $PKG/info.breisner.rensi.iptv.MainActivity >/dev/null
  local t=$((SECONDS+180)); until A shell "[ -f $D/lectura.json ]"; do [ $SECONDS -lt $t ] || { echo "FALLO: el lector no responde"; A logcat -d -b main,system,crash >"$O/lector-logcat.txt"; A shell dumpsys package $PKG >"$O/lector-paquete.txt"; return 1; }; sleep 1; done
  A pull $D/lectura.json "$O/" >/dev/null 2>&1
  ! grep -q '^{"error"' "$O/lectura.json" || { echo "FALLO al leer:"; head -c 1500 "$O/lectura.json"; echo; return 1; }
}
errores() { A logcat -d -b main,crash | grep -E 'FATAL|Uncaught|ANR in|\[bd\]|E/flutter' | grep -v Gralloc | sed -E 's#[a-z]+://[^ ]+#URL#g' >"$O/errores.txt" || true; }
foto() { sleep "${2:-4}"; A exec-out screencap -p >"$O/$1.png"; }
textos() { A shell "uiautomator dump /sdcard/ensayo.xml >/dev/null 2>&1; cat /sdcard/ensayo.xml; rm -f /sdcard/ensayo.xml"; }
recorre() { # baja por el Inicio y guarda lo que se va viendo: una fila puede quedar bajo el borde
  textos >"$O/segundo.xml"; local i
  for i in 1 2 3 4 5 6; do
    A shell input keyevent KEYCODE_DPAD_DOWN; foto "inicio-$i" 2; textos >>"$O/segundo.xml"
  done
}
visible() { # ¿lo que se veía al abrir sigue a la vista?
  printf '\n| En la pantalla de inicio | 2.23.0 | Nueva |\n|---|---|---|\n'
  local t a b; for t in "A medias" "Enviada con cuenta" "Episodio enviado"; do
    a=no; b=no; grep -q "$t" "$O/vieja.xml" && a=sí; grep -q "$t" "$O/segundo.xml" && b=sí
    [ $a$b != síno ] || { b="**NO**"; malo=1; }; echo "| $t | $a | $b |"; done
}
instala() { A install "$@" >/dev/null; A shell pm grant $PKG android.permission.POST_NOTIFICATIONS 2>/dev/null || true; }

compila vieja "$BASE"
if [ ${#APKS[@]} -gt 0 ]; then compila lector "$BASE"; else
  git -C "$R" rev-parse --verify -q "$NUEVA:tool/ensayo_migracion" >/dev/null || echo "aviso: la versión nueva no lleva este ensayo; se usan los archivos de $R"
  compila nueva "$NUEVA"
fi
python3 -I "$R/scripts/fake_panel.py" --port $P1 --movies ${PELIS:-17500} --series ${SERIES:-5100} --live ${CANALES:-2600} >/dev/null 2>&1 & W1=$!
python3 -I "$R/scripts/fake_panel.py" --port $P2 >/dev/null 2>&1 & W2=$!
trap 'kill $W1 $W2 2>/dev/null || true; A uninstall $PKG >/dev/null 2>&1 || true' EXIT
if [ -n "${OFICIAL:-}" ]; then
  adb -s "$S" root >/dev/null; sleep 3; adb -s "$S" wait-for-device
  [ "$(A shell id -u | tr -d '\r')" = 0 ] || { echo "OFICIAL necesita un emulador con root" >&2; exit 2; }
  if [ "${TELE:-}" = 1 ] && ! A shell pm list features | grep -q software.leanback; then
    # /system es de solo lectura: se tapa un archivo de permisos con otro que declara la TV.
    A shell 'f=/system/etc/permissions/android.software.credentials.xml; [ -f $f ] || f=$(ls /system/etc/permissions/android.software.*.xml | head -1)
      echo "<permissions><feature name=\"android.software.leanback\"/><feature name=\"android.hardware.type.television\"/></permissions>" >/data/local/tmp/tv.xml
      chmod 644 /data/local/tmp/tv.xml; chcon u:object_r:system_file:s0 /data/local/tmp/tv.xml; mount --bind /data/local/tmp/tv.xml $f; stop; setprop sys.boot_completed 0; sleep 2; start'
    espera_android; A shell pm list features | grep -q software.leanback || { echo "no pasa por TV" >&2; exit 2; }
  fi
fi
H1=http://10.0.2.2:$P1; H2=http://10.0.2.2:$P2; malo=0

for caso in "$@"; do
  O=$SALIDA/$caso; rm -rf "$O"; mkdir -p "$O"; echo "== $caso"
  A uninstall $PKG >/dev/null 2>&1 || true
  instala "$TRABAJO/vieja-$PKG.apk"; abre vieja
  if [ "$caso" = tv ]; then manda siembra sembrar-tv $H1; else manda siembra sembrar $H1 $H2; manda exporta exportar $CLAVE
    A pull $D/copia.json "$O/" >/dev/null 2>&1; A pull $D/copia.aipbak "$O/" >/dev/null 2>&1; fi
  abre vieja2; manda antes volcar; foto vieja; textos >"$O/vieja.xml"
  if [ -n "${OFICIAL:-}" ]; then
    cambia_apk "$OFICIAL"; arranca oficial 25; foto vieja 0; textos >"$O/vieja.xml"
    { echo "antes:   $(version_de) firma $(firma_de)"; } | tee "$O/firma.txt"
  fi
  A logcat -c
  if [ ${#APKS[@]} -gt 0 ]; then
    for i in "${!APKS[@]}"; do
      A install -r "$TRABAJO/ensayado-$i.apk" | tee -a "$O/firma.txt"
      [ -z "${OFICIAL:-}" ] || echo "después: $(version_de) firma $(firma_de)" | tee -a "$O/firma.txt"
      arranca "apk$i" "${REPOSO:-60}"; foto "apk$i" 0; arranca "apk$i-segundo" 8
    done
    foto segundo; recorre; errores; lee_datos
    python3 -I "$E/comparar.py" apk "$O" | tee "$O/tabla.md" || malo=1
    visible >"$O/visible.md"; cat "$O/visible.md"; continue
  fi
  instala -r "$TRABAJO/nueva-$PKG.apk"; abre nueva; manda despues volcar antes; foto nueva 1
  sleep "${REPOSO:-60}"; manda reposo volcar antes; foto reposo 1
  abre nueva2; manda segundo volcar antes; foto segundo; recorre
  errores
  python3 -I "$E/comparar.py" actualiza "$O" | tee "$O/tabla.md" || malo=1
  visible >"$O/visible.md"; cat "$O/visible.md"
  if [ "$caso" = todo ]; then
    for f in copia.json "copia.aipbak $CLAVE"; do
      A uninstall $PKG >/dev/null; instala "$TRABAJO/nueva-$PKG.apk"; abre limpia; A push "$O/${f%% *}" $D/ >/dev/null 2>&1
      n=restaurada-${f%% *}; manda "$n-informe" importar $f || { malo=1; continue; }; abre restaurada; A push "$O/antes.json" $D/ >/dev/null 2>&1
      manda "$n" volcar antes; foto "$n"
      python3 -I "$E/comparar.py" restaura "$O" "$n" | tee "$O/tabla-$n.md" || malo=1
    done
  fi
done
[ $malo = 0 ] && echo VERDE || { echo "ROJO: hay pérdidas"; exit 1; }
