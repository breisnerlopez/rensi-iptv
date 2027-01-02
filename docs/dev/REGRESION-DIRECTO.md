# Batería de regresión del directo (proveedor simulado)

Para no depender de la TV ni del proveedor de verdad cada vez que se toca el
directo. Un servidor HTTP local se porta como el proveedor medido y el canal se
abre en el `PlayerWidget` de verdad, con el libmpv de verdad y el relevo local
(`LiveRelay`) en marcha. Nada de esto sale de la máquina: ni una petición a
fuera, ni un dato de nadie (los clips son sintéticos y la cuenta, inventada).

El criterio que fija, en palabras del dueño: **nunca queda congelado; si no
llegan datos reconecta solo; si no puede, lo dice en pantalla y sigue
reintentando.**

## Piezas

| Qué | Dónde |
|---|---|
| Proveedor simulado (servidor, emisión, tirones) | `test/support/proveedor_simulado.dart` |
| Sus propias pruebas (si él miente, lo demás no vale) | `test/support/proveedor_simulado_test.dart` |
| Lo común de los escenarios (abrir, mirar, medir, resumir) | `test/support/escenario_directo.dart` |
| Los escenarios, uno por archivo | `test/regresion_directo/directo_<nombre>_test.dart` |
| Clips: 1080 entrelazado y 720p (12 s) y 1080p a 29,97 (21,35 s); en cada uno el sonido dura exactamente lo que el vídeo, para que el bucle no acumule nada | `test/fixtures/directo_1080i.ts`, `directo_720p.ts`, `directo_1080p2997.ts` (`tool/fixtures_directo.sh`) |
| Lanzador y tabla de resultados | `tool/regresion_directo.sh`, `tool/regresion_directo_resumen.dart` |

## Lo que reproduce el proveedor simulado

Todo parametrizable desde el constructor o en caliente, con la prueba en marcha:

- **302 → 200 `video/mp2t` continuo**, sin longitud (`redirige`, `otroServidor`).
- **Ráfaga inicial «del pasado»** (`rafaga`, 10–19 s medidos) y después tiempo
  real. Una conexión nueva vuelve a empezar esos segundos atrás: **repite lo ya
  enviado**, byte a byte.
- **Entrega a tirones** (`Tirones`): 12 pausas/min, mediana 3,5 s, máxima
  6,6–7,7 s. Ciclo fijo por semilla; `maximaEn` coloca la pausa larga donde
  convenga.
- **Cortes de conexión**: `corta()` (cierre limpio) y `corta(rst: true)`.
- **Parones silenciosos**: `enmudece(s)` (calla la conexión abierta; una nueva
  sí recibe) y `mudo = true` (calla el proveedor entero).
- **Página en vez del canal**: `pagina = true` → `200 text/html`, con datos de
  la cuenta dentro para comprobar que se enmascaran.
- **403 / 404 / 5xx**: `estado = 503`.
- **403 / 404 / 5xx** también **en la entrada**, antes del 302
  (`erroresEnLaEntrada`).
- **Límite de conexiones a la vez** (`maxConexiones`, 3 de fábrica: rechaza la
  4.ª), con la plaza **retenida unos segundos al cerrar** como en un panel de
  verdad (`retienePlaza`), y **cuentas**: `maxALaVez`, `maxPlazas`,
  `maxPorMinuto`, `conexiones`, `rechazadas`… `maxPorMinuto` cuenta cada
  petición que llega a la entrada, también la que muere en el 302.
- **Formatos**: `Programa.i1080()` (H.264 con `frame_mbs_only_flag=0`),
  `Programa.p720()`, `Programa.cambiaA1080i(segundos)` (cambio de resolución a
  mitad) y `mbps:` para el caudal (14–20 Mbps).
- **Entrega lenta**: `ritmo: 0.96`.

Dos avisos para quien lo use:

- El **caudal alto se consigue con paquetes de relleno** (PID 0x1FFF): por la
  red, el relevo y el demultiplexor pasan 16 Mbps, pero la imagen que se
  decodifica es la del clip (unos 250 kbps). No mide la carga del decodificador.
- El cliente HTTP de Dart (el del relevo) **no distingue un RST de un cierre
  limpio** cuando la respuesta no lleva longitud. El simulador manda el RST de
  verdad (lo comprueba su prueba con un enchufe a pelo), pero el relevo ve las
  dos cosas igual.

## Escenarios

| Nombre | Qué fija |
|---|---|
| `tirones` | 302, ráfaga y tirones: la imagen no se para, sin avisos; el vigilante de silencio corta una vez, aprende y no pasa de 6/min |
| `cortes` | El proveedor cierra la conexión cada poco, en 1080i: empalme exacto (nada repetido ni perdido), sin recarga, una conexión cada vez |
| `paron` | Calla la conexión → reconecta solo sin notarse. Calla el proveedor → «Reintentando…» nunca antes de 8 s, pocas conexiones, y al volver, imagen sola |
| `html` | `200 text/html` con el canal viéndose: se dice QUÉ contesta el proveedor, se reintenta, 0 datos privados, vuelve solo |
| `estados` | 5xx y 404 a mitad (se dice y se sigue) y 403 (pantalla de error, y para) |
| `zapeo` | 15 cambios seguidos y 4 con estancia, con límite de conexiones y plaza retenida 2 s: nunca dos a la vez, ninguna rechazada, sin fugas de conexiones ni de servidores locales |
| `bufer` | Búfer de 60 s como TOPE: el canal va siempre a 1,00× (nunca 0,96), el colchón es el de la ráfaga, sin avisos |
| `lento` | Proveedor que entrega a 0,6×: no se baja de 1,00×; al vaciarse se para a rehacer colchón y sigue solo, sin recargar |
| `caida` | Peticiones al proveedor con el canal caído, por causa (página, 503, 404, mudo): primer minuto, segundo y máximo. **Solo en largo** (15 min o más) |
| `retroceso` | Pausa, atrás, al directo sin reabrir, y nada en disco al cerrar (recorte de disco, en largo ≥ 18 min) |
| `caudal` | 16 Mbps y cambio 720p → 1080i a mitad: sin recargar ni reconectar |
| `entrelazado` | Detección de entrelazado antes de la imagen; decisión «por copia» y memoria por canal |
| `cadencia` | 1080p a 29,97 con marcas de tiempo repetidas (1 de cada 4,6) en una TV MediaTek simulada: el remedio (`cadencia remedio=retemporiza camino=plano` + `reancla=inicio resultado=ok`) se pone solo aunque la cabecera llegue 1,4 s antes de que el reproductor tenga la pista, sin reabrir ni remontar, y la cadencia MEDIDA queda regular (≤ 3 % de pasos con hueco). Contraprueba: quitando el remedio, la misma medida ve el fallo (> 12 %) |
| `cadencia_paron` | Con el remedio puesto, el proveedor calla dos veces seguidas (6 s y 13 s: dos reconexiones de verdad): `reancla=empalme resultado=ok`, el remedio sigue puesto, cadencia regular, sin recarga ni imagen parada |
| `contraprueba` | El instrumento falla cuando debe: con una imagen por segundo (`vf=fps=1`) y con el vídeo apagado y el sonido siguiendo, `seVe()` TIENE que fallar; y vuelve a pasar al arreglarlo |
| `goteo` | Proveedor a 0,25× con pausas de 8–9 s, 3 min: cuántas veces se para la imagen y cuánto (`paradas`, `parada_total_s`, `parada_max_s`). Medida para comparar arreglos del colchón. **Solo en largo** (`--largo 3 goteo`) |

En cada uno se mira, dos veces por segundo (`CanalSimulado.mira`):

- que la **imagen avanza**, viéndola pasar: la marca de la imagen en pantalla
  (`time-pos`, que con vídeo es la de la imagen) se lee cientos de veces por
  segundo y se cuentan sus pasos, una imagen cada uno. `seVe()` exige, si la
  posición ha avanzado un segundo o más, que en lo que se alcanzó a mirar pasen
  entre el 80 % y el 120 % de las imágenes que tocan (la cadencia de la pista,
  `container-fps`; el doble si el motor desentrelaza), con la pista de vídeo
  encendida y sin que el motor tire más del 20 %. Lo exigen todos los
  escenarios. **No es** la cuenta `estimated-frame-number` de mpv (esa sale de
  la posición y no prueba nada). Qué caza y qué no: `contraprueba` lo demuestra
  con una imagen por segundo y con el vídeo apagado y el sonido siguiendo.
  **Cuenta marcas de tiempo, no píxeles**: una imagen congelada que se repite
  con marcas nuevas, o una imagen negra, pasan por buenas; y la salida es nula,
  así que lo que pase después del motor (decodificador por hardware, panel)
  tampoco se ve. Eso lo juzga la TV;
- cuánto está **parada sin que la pantalla lo diga**;
- si **salta atrás** (una recarga o un empalme que repite);
- los avisos «Reintentando…», visibles de verdad: pintados y sin nada que los
  apague (`Offstage`, opacidad 0…). El mensaje grande de `html`, además,
  con `hitTestable`;
- el **ritmo** del motor, cada segundo: siempre 1,00×;
- las **recargas completas** y, del lado del proveedor, conexiones, **máximo a
  la vez** y **por minuto**.

`CanalSimulado.cumple()` exige lo que se pide siempre, y `termina()` que en
todo el escenario el canal fue a 1,00× y que al cerrar no queda nada abierto
ni en disco.

### Las tolerancias, y de dónde salen

No son «lo que hoy tarda más un poco»: cada una sale del criterio.

| Constante | Valor | Por qué |
|---|---|---|
| `sinDecirlo` | 5 s | Lo más que la imagen puede estar parada sin que la pantalla lo diga. La app mira la imagen cada 2 s y la da por parada a la segunda mirada (4 s: menos es un tirón, y avisar de cada uno sería peor); + 0,5 s que es cada cuánto mira la batería + 0,5 s de holgura con la máquina cargada. La usan `paron`, `html`, `estados`, `lento` y `caida` |
| `sinMotivo` | 2 s | Con el canal entregando el colchón lo cubre todo: la imagen no tiene por qué pararse. Se admite el hipo de un empalme o de un cambio de formato. Es el de `cumple()` |
| aviso no antes de 8 s | se mira 6,5 s | El umbral es del relevo (8 s sin datos). Se comprueba que a los 6,5 s NO ha salido; el margen es para que una máquina cargada, que muestrea tarde, no lo confunda |
| por minuto ≤ 7 | — | La conexión del canal más el tope de 6 cortes por minuto del vigilante de silencio |
| por minuto ≤ 12 con el canal caído | — | Lo medido (10) con holgura; pendiente del tope que decida el dueño (abajo) |

**Ojo con «por minuto» en modo rápido**: un escenario rápido dura 15–35 s, así
que `max_por_minuto` es ahí el máximo visto en ese rato, no una tasa. El tope
por minuto solo se comprueba de verdad en modo largo (`caida`, y los demás con
`--largo`).

## Cómo se ejecuta

**Modo rápido** — entra en la suite normal (`flutter test`), con los tiempos
comprimidos: unos segundos por escenario.

```
tool/regresion_directo.sh                # todos, con tabla al final
tool/regresion_directo.sh cortes zapeo   # solo esos
flutter test test/regresion_directo/directo_cortes_test.dart
```

**Modo largo** — `RENSI_SOAK=1`; cada escenario repite su guion durante
`RENSI_SOAK_MIN` minutos (10 de fábrica; lo previsto es de 10 a 30), con los
tiempos de verdad (parones de 10–60 s, cortes cada 20–60 s, zapeo cada 2–4 s).
No entra en la suite: se lanza a mano.

```
tool/regresion_directo.sh --largo            # 10 min cada uno
tool/regresion_directo.sh --largo 30 paron   # 30 min de «paron»
```

Algunas cosas solo se ven en largo, porque son minutos de reloj que no se
dejan comprimir: las peticiones por minuto con el canal caído (`caida`, con
15 min o más; en la suite normal sale como omitido), el recorte de disco del
retroceso (`retroceso`, con 18 min o más: la ventana es de 15) y el 403 que
acaba en pantalla de error (`estados`), que tarda cerca de un minuto.

### Antes de dar una candidata

```
tool/regresion_directo_candidata.sh
```

Algo más de una hora, uno detrás de otro: la batería rápida entera y, en largo, lo que
la suite no puede ver — `caida` (15 min: peticiones con el canal caído),
`estados` (10 min: acaba con el 403 que para), `retroceso` (20 min: el
recorte de disco, que no empieza hasta pasada la ventana de 15), `cadencia`
(10 min: el remedio con sus anclas de cada minuto y la cadencia medida todo
el rato) y `goteo` (3 min: cómo se para con un proveedor a 0,25×). La tabla
queda en `build/regresion_directo/CANDIDATA.md`. Se pasa una vez por cada
candidata a versión, con la máquina lo más libre posible. Los guiones piden
ellos mismos su plaza a `pesado` si está instalado.

Cada escenario, acabe bien o mal, deja una línea `REGRESION <nombre> {…}` en su
salida y `build/regresion_directo/<nombre>.json`; el lanzador las junta en
`build/regresion_directo/RESUMEN.md`, que se lee de un vistazo.

## Fallos conocidos

Si un escenario encuentra algo que la app no cumple, **no se tapa**: la
comprobación se envuelve en `falloConocido(resumen, 'explicación', () => …)`.
Se ejecuta igual y tiene que fallar; el resumen sale como `FALLO CONOCIDO` con
la explicación, la suite sigue en verde y, el día que la app lo arregle, la
prueba falla pidiendo que se quite la marca.

Hoy hay uno, en `goteo` (solo en largo): con un proveedor a 0,25× y pausas de
8–9 s, la primera vez que se vacía el colchón la imagen queda parada unos 11 s
a rehacerlo con solo la rueda de carga; «Reintentando…» no sale hasta el
segundo vaciado. Línea base medida en `tren/0102`: 10 paradas en 3 min, 132 s
parados, la más larga 15 s.

(El que hubo antes —el mensaje claro de qué contesta el
proveedor no salía con el canal ya viéndose— se arregló y `html` lo exige.)

### Tope de peticiones en caída (pendiente de decisión)

El vigilante de silencio tiene su tope (6 cortes por minuto). Con el proveedor
contestando una página o un error no hay tope común. Medido con `caida` sobre
rc.9 (primer minuto / segundo minuto): página 10 / 6, 503 10 / 6, 404 8 / 6,
proveedor mudo 6 / 4; máximo en un minuto cualquiera, 10; nunca dos
conexiones a la vez. `caida` lo mide por causa y exige
hoy `tope = 12`; cuando el dueño decida el número, se cambia esa constante en
`directo_caida_test.dart` (y el 12 de `html`, `estados` y `paron`).

### Nada anclado al reloj del servidor desde su arranque

Con la máquina cargada el reproductor puede tardar 5–6 s en llegar al
proveedor. Un escenario no puede depender de eso:

- el reloj del simulador arranca con la **primera petición**, así que lo
  programado «en el segundo N» (la pausa larga de `tirones`, el cambio de
  formato de `caudal`) queda a N s de que el cliente llegó;
- lo demás se dispara desde la prueba después de un hecho del cliente
  (`empieza()` ya tiene imagen; `mira(listo: …)`), nunca «a los N s de abrir
  el servidor».

Para comprobarlo en cualquier escenario: `RENSI_APERTURA_TARDA=6` retrasa la
apertura a propósito, y `RENSI_RELOJ_DESDE_ARRANQUE=1` devuelve el vicio
antiguo (con los dos, `tirones` y `caudal` fallan como fallaron en el tren;
solo con el primero, pasan).

## Cómo añadir un escenario

1. Un archivo nuevo, `test/regresion_directo/directo_<nombre>_test.dart`. **Uno
   por escenario**: dos libmpv seguidos en el mismo proceso a veces no llegan a
   abrir, y así además corren en paralelo en la suite.
2. Dentro, un solo `escenario(...)`:

   ```dart
   import 'package:flutter_test/flutter_test.dart';

   import '../support/escenario_directo.dart';

   void main() {
     escenario('mi_caso', 'qué le pasa al canal y qué se exige', (t, r) async {
       final p = ProveedorSimulado(rafaga: 14);        // cómo es el proveedor
       final d = CanalSimulado(t, p);
       await d.empieza();                              // abre y espera imagen
       final reloj = Stopwatch()..start();
       do {
         await d.mira(largo ? 30 : 2);
         p.corta();                                    // lo que le pasa
         final m = await d.mira(4);                    // se mira y se mide
         d.cumple(m);                                  // lo de siempre
         expect(d.empalmes, greaterThan(0));           // y lo propio
       } while (reloj.elapsedMilliseconds < dura(1) * 1000);
       r.addAll(d.cuenta());                           // al resumen
       await d.termina();                              // cierra y mira fugas
     });
   }
   ```

3. **Los dos modos salen del mismo guion.** `dura(rapido)` da esos segundos en
   la suite y todo el escenario en largo; `largo` deja elegir tiempos de verdad.
   Lo normal es un `do { … } while` que en rápido da una vuelta.
4. **El tiempo no se puede comprimir del todo**: mpv y el proveedor van a
   tiempo real. Lo que sí: acortar lo que se espera (ráfagas más cortas, un
   parón de 16 s en vez de 60). Acelerar el reloj de la app NO vale: las
   lecturas del motor tienen plazos de 1 s que vencerían en falso. Lo que
   necesite minutos de verdad va con `soloLargoDesde: <minutos>` (en la suite
   normal sale omitido, con el motivo).
5. Lo que haga falta saber del relevo o del reproductor está en el registro del
   directo: `lineas('relevo empalme')`, `lineas('reapertura n=')`,
   `lineas('ritmo')`… Y de mpv, `d.texto('propiedad')`.
6. Presupuesto: la batería rápida entera va justa de tiempo. Un escenario
   nuevo, unos 20 s; si hace falta más, que lo gane quitándoselo a otro.
7. Añádelo a la tabla de arriba y pásalo una vez en largo antes de darlo por
   bueno: `tool/regresion_directo.sh --largo 10 mi_caso`.

Si lo que falta es un comportamiento del proveedor, se añade al simulador **con
su prueba** en `proveedor_simulado_test.dart`.

## La cadencia: qué se ve aquí y qué solo en la TV

El fallo de las TV MediaTek: en un canal progresivo de hasta 1080 líneas a
29,97/30, el decodificador por hardware devuelve la marca de tiempo repetida
en una imagen de cada 4,6; directo al plano, esa imagen se pisa (unas 23 por
segundo, a tirones). El remedio es re-temporizar
(`lib/playback/live_cadence.dart`).

**Lo que fijan `cadencia` y `cadencia_paron`** (con el reproductor, el relevo y
el decodificador por software de verdad):

- La TV se simula con `CanalSimulado(tvConPlano: true)`: aparato MediaTek y
  lado nativo del plano contestados por la prueba, con salida nula.
- El defecto del decodificador se pone en el flujo:
  `Programa.p1080a2997(marcasRepetidas: 4.6)` repite la marca de una imagen de
  cada 4,6. El reproductor ve lo mismo que en la TV: imágenes con la hora
  repetida.
- `pistaTarda: 1.4`: el reproductor no sabe la cadencia de la pista hasta
  1,4 s después de la cabecera del relevo, como se midió en la TV.
- `d.cadencia(segundos)` mide la cadencia con la que el motor presenta: lee sin
  parar la marca de la imagen en pantalla y cuenta los pasos que saltan una
  imagen. Solo juzga los pasos que vio enteros (lecturas a menos de 12 ms), así
  que la carga de la máquina quita muestras pero no inventa huecos.
- La contraprueba va en el propio escenario: se quita el remedio a mano y la
  misma medida tiene que ver el fallo.
- Lo que se exige (`Cadencia.regular()`): fuera de los re-anclajes, como
  mucho 2 huecos por cada 20 s medidos (sano da 0) y 0,3 % en total; junto a
  cada re-anclaje, 3 huecos y lo que pasa en tres cuartos de segundo
  (1,35 × imágenes/s); ninguno hacia atrás. Lo apartado se anota
  (`pasos_apartados`, `huecos_apartados`). `cadencia_paron` mide A TRAVÉS del
  re-anclaje del empalme: uno que deje el remedio quitado segundos en vez de
  200 ms tiene que caer.
- Lo que pasa en el medio segundo de antes y el cuarto de después de cada
  re-anclaje no se juzga: ahí la app deja pasar adrede unas imágenes con su
  marca real, y un hueco no es el fallo.

**Lo que sigue sin verse aquí**: el decodificador por hardware y el compositor
del televisor. Si un cambio hace que el panel vuelva a perder imágenes con el
remedio puesto (otra causa), esta batería no lo nota.

- **Cables trampa** de las opciones, con el lado nativo simulado:
  `test/playback/player_widget_plane_test.dart`, grupo «progresivo a 29,97/30
  re-temporizado (cadencia)», y `test/playback/live_cadence_test.dart`.
- **Puerta de salida en la TV**, antes de dar por buena una versión que toque
  el plano o el decodificador: en un canal a 29,97 por plano directo, durante
  60 s, **imágenes presentadas ÷ imágenes de la fuente ≥ 0,97** (≥ 29,1 de
  29,97 por segundo). Por debajo, no sale.

### Observado: con `deinterlace=yes`, un canal progresivo sale al doble

La app pone `deinterlace=yes` de fábrica cuando va por textura
(`player_widget.dart`, «DESENTRELAZADO»), contando con que mpv solo toca las
imágenes marcadas como entrelazadas. Con el libmpv de escritorio de esta
batería (mpv 0.40) no es así: un 720p progresivo a 25 sale a 50 imágenes por
segundo (`estimated-vf-fps=50`, `video-frame-info/interlaced=no`; con
`deinterlace=no`, 25). Por eso `seVe()` espera el doble de `container-fps`
cuando `deinterlace=yes`. Si en Android pasa lo mismo (no se puede ver desde
aquí) es trabajo de más para el aparato en cada canal progresivo: pendiente de
comprobar en una TV/teléfono que vaya por textura.

## Qué no cubre

- **La TV**: decodificador por hardware, plano de vídeo, HDMI, memoria. El
  cambio de salida de un canal entrelazado («por copia») necesita el plano de
  Android; aquí se prueban la detección, la decisión y la memoria, y el cambio
  en sí queda en `test/playback/player_widget_plane_test.dart` con el lado
  nativo simulado.
- **La cadencia más allá de lo medido**: se mide sobre las marcas de tiempo con
  las que el motor presenta, con salida nula. Solo se prueba 1080p a 29,97;
  **50/59,94, 4K y el sonido de verdad (la salida de audio es nula) no se
  prueban**. Un vídeo que se congele DESPUÉS del motor (decodificador por
  hardware, compositor, panel) con el sonido siguiendo no se ve desde aquí.
- **La red de verdad**: todo es `127.0.0.1`. Ni pérdida de paquetes, ni wifi,
  ni DNS, ni el ancho de banda de casa.
- **La carga de decodificar** un canal de 16 Mbps (ver arriba).
- **HLS**: el proveedor simulado solo sirve TS continuo (lo que se midió).
- Un proveedor cuyo comportamiento no se haya medido: el simulador hace lo que
  se vio en uno. Si otro se porta distinto, hay que enseñárselo.
