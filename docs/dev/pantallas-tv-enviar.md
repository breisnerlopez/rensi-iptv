# Pantallas de TV del servicio de control

«Enviar a {aparato}» / «Traer aquí» entre aparatos y «Conectar el móvil».
Consumen la base descrita en `servicio-de-control.md`; aquí solo está lo que
es de las pantallas. Rama `feat/entre-tv-pantallas`.

## Archivos

| Qué | Dónde |
|---|---|
| Lógica de enviar y traer | `lib/controllers/handoff_controller.dart` |
| Panel (elegir aparato, código, espera, resultado) | `lib/widgets/cast/handoff_sheet.dart` |
| Avisos sin foco («Recibido de…», «Ahora se ve en…», «Móvil conectado») | `lib/widgets/cast/handoff_notice.dart` |
| «Conectar el móvil» | `lib/screens/devices/conectar_movil_{screen,model}.dart` |
| Filas en Ajustes | `lib/widgets/cast/cast_settings_section.dart` |
| Entradas | fichas (`movie_detail_screen`, `series_detail_screen`), opciones del reproductor (`video_settings_widget`), raíl de Inicio (`home_shell`) |
| Textos (10 idiomas) | `lib/l10n/src/enviar/` |

## Reglas que cumplen (con su prueba)

- **El origen solo suelta cuando el destino ya reproduce.** Tras `item.open`
  se pregunta `player.now` cada 0,7 s hasta `st: playing` (10 s como mucho).
  Si no llega, se pide al destino `player.release` y el origen se reanuda.
  Al traer es al revés: se abre aquí, y el otro solo suelta cuando el
  reproductor de aquí ya avanza. `test/controllers/handoff_controller_test.dart`
  (dos aparatos en 127.0.0.1 y un proveedor que cuenta flujos: 2 durante el
  paso, 1 al acabar, nunca 4) y `test/integration/handoff_playing_real_test.dart`
  (con libmpv de verdad en el destino).
- **Ningún aviso toma el foco.** Son una entrada del `Overlay` raíz dentro de
  `ExcludeFocus`. Con el mando, la acción («Deshacer», «Seguir aquí») está
  repetida en las opciones del reproductor (mantener OK) y en «Traer aquí» del
  raíl; con el dedo, el aviso tiene su botón. 10 s; con lector de pantalla no
  caducan. `test/widgets/cast/handoff_notice_test.dart`.
- **Cero teclados del sistema en la TV.** El código se escribe con `TvPinPad`.
- **Nace apagado**: `cast_handoff`, `companion_control` y `companion_web`.
- **Las confianzas no viajan en la copia** (almacén cifrado, familia `cast.`).
- **Vocabulario**: `test/l10n/enviar_words_test.dart`.

## Líneas de integración pendientes (al fusionar otras ramas)

Con `feat/sincronia-aparatos` («Mis aparatos», una sola lista de aparatos):

```dart
// arranque (main.dart)
HandoffLinks.openMyDevices = openDriveDevices;      // fila «Mis aparatos» en el panel, Ajustes y «Conectar el móvil»
DriveSync.onForget.add(forgetDeviceTrust);          // «Olvidar este aparato» corta también la red de casa
DriveDevicesScreen.extraRows.add((context) => RensiListRow(
    key: const ValueKey('f:drive-aparatos:conectar-movil'),
    title: context.loc.env_phone_title, chevron: true,
    onPressed: () => openConectarMovil(context)));
```

y `handoffIdentity()` (`handoff_sheet.dart`) pasa a tomar `id` y `name` de
`DriveDevice.current()`.

Con `feat/companero-app` (cara app del móvil), en el teléfono, junto a «Modo
mando» en `_PhoneCastSettings` de `cast_settings_section.dart`:

```dart
import '../../screens/companion/companion_screen.dart';
RensiListRow(title: loc.mtv_title, subtitle: loc.mtv_entry_subtitle,
    chevron: true, onPressed: () => openCompanion(context)),
```

Sus textos de error nombran «Ajustes › Conectar el móvil»: es el título de
la fila de Ajustes y de la pantalla (`env_phone_title`).

Buscar de la TV no tiene campo de texto real: `search_screen.dart` se apunta
en `RemoteTextTargets` (tipo `search`) al abrirse y se quita al cerrarse; lo
escrito desde el móvil entra por `_setQuery` y enseña «Escribiendo desde
{device}…» sin mover el foco.

Con la cara web (página del navegador): «Conectar el móvil» ofrece el
interruptor del navegador y el QR solo si la puerta ya sirve su página
(`runtime.hub.gate.pages != null`, que la cara web registra con el enganche
`CastReceiverRuntime.beforeStart`). Sin ella no se ofrecen: llevarían a una
página que no existe.

Pegar desde el móvil o la web solo con OK en la TV
(`lib/widgets/cast/paste_offer.dart`): `AppHandoffNotices.install()` lo cose
a `RemoteTextTargets.confirmOffer` y retira la pregunta con `offerWithdrawn`.
Una a la vez (la segunda es «no»), foco inicial en «Cancelar», Atrás = no, se
retira sola al vencer y, si hay otro diálogo delante (PIN parental, un
panel), espera a que se cierre en vez de ponerse encima.

## Una sola lista de teléfonos

Ajustes › Enviar a la TV ya no lista los teléfonos: tiene la fila «Conectar
el móvil» (con cuántos hay), y la lista, con último uso, permisos y
«Olvidar», está en esa pantalla. Los pases guardados por la versión publicada
se leen igual y se ven aunque «Conectar el móvil» esté apagado.

## Cambios fuera de los archivos de estas pantallas (mínimos)

- `lib/main.dart`: `AppHandoffNotices.install()`.
- `lib/navigation/home_shell.dart`: entrada «Traer aquí» en el raíl.
- `lib/widgets/player-buttons/video_settings_widget.dart`: filas «Enviar
  a…», «Traer aquí» y «Deshacer…» en las opciones del reproductor.
- `lib/screens/detail/{movie,series}_detail_screen.dart`: rótulo del botón.
- `test/a11y/screen_walk.dart`: «Conectar el móvil» en el recorrido.
- `docs/SETTINGS-INVENTORY.md`: regenerado.
- Tests de otros autores ajustados:
  - `test/services/cast/handoff/handoff_e2e_test.dart`: se QUITÓ el test
    «seguir viendo aquí también» (esa opción ya no existe: dejaba dos
    flujos) y la aserción de «escribir la dirección» en «una TV no se envía
    a sí misma» (el panel ya no tiene ese campo); `canStopLocal` pasó a
    `stopsHere`; el test «si no llega a verse a tiempo» sondea a 70 ms en
    vez de 20 ms (a 20 ms superaba el freno del receptor y era intermitente).
  - `test/screens/settings/settings_tv_test.dart` y
    `test/widgets/cast/cast_receiver_runtime_test.dart`: llegan a la lista de
    teléfonos por «Conectar el móvil»; sin quitar aserciones.

## «Pasar a la otra TV» pedido desde fuera

La página del navegador y la app del móvil no descubren aparatos: lo hace la
TV. `lib/services/commands/areas/handoff_send_commands.dart` (órdenes) y
`lib/controllers/handoff_remote_send.dart` (el «Enviar a…» de la TV sin
panel, con el mismo `HandoffController`). Las apunta
`registerHandoffSendArea()` (lo llama `AppHandoffNotices.install()`).

| Orden | Respuesta | Errores |
|---|---|---|
| `handoff.targets` | `{items:[{id, name}]}` | `none` |
| `handoff.send {id}` | `{code:'moved'}` | `no_source`, `parental`, `unreachable`, `failed`, `cannot_move`, `nothing`, `busy` |

Miembros (la visita no), permiso `control`, interruptores `companion_control`
Y `cast_handoff`; `locked` con la app cerrada con PIN. `id` son 16 hex opacos
y `name` va saneado. Solo son destino las TV a la vista con las que esta ya
está conectada: el código entre teles se escribe delante de la TV.

Con `parental` la orden contesta enseguida y aquí se sigue viendo; la TV mira
al destino 90 s: si allí ponen el PIN y empieza, aquí se para; si no, aquí
sigue. El final se avisa por el tema `notice`:
`{kind:'handoff', code:'moved'|'parental_timeout', name}`. El panel con mando
hace la misma espera (`HandoffController.onLateParental`).

## Pendiente declarado

- Alta TV↔TV con «OK en la otra tele»: no existe; sigue el código en pantalla.
- QR e interruptor del navegador en «Conectar el móvil»: construidos y
  probados, ocultos hasta que la puerta sirva la página.
- El camino real de `handoff.send` hasta el reproductor de la app está
  probado por piezas (dos aparatos en 127.0.0.1 con reproductor de prueba);
  falta validarlo en dos TV.

## Nunca dos flujos sin que se sepa

- **Respuesta a «abre esto» perdida o lenta** (`unreachable`/`timeout`):
  aquí se sigue viendo y al otro se le pide soltar hasta 5 veces en 30 s,
  reconectando; durante los primeros 15 s se insiste aunque conteste, por si
  su reproductor arranca después del primer «suéltalo».
- **Pedir soltar y que no conteste**: lo mismo. Si no se consigue, aviso
  aquí: «Puede que siga viéndose en {aparato}: páralo allí.»
- **PIN parental** (allí al enviar, aquí al traer): a los 90 s se avisa de
  que venció, pero se sigue mirando 10 min (cada 5 s); si el PIN se pone
  tarde, se suelta igual. Al enviar, lo de aquí solo se cierra si sigue
  siendo lo que se envió.
- **Solo delante de la TV**: «Conectar el móvil» entera, la sección de
  Ajustes › Enviar a la TV y el paso del código de otra tele
  (`TvOnlyScope` / `TvOnlyPrompts`).

Lo que esto NO cubre y es de la base (`handoff_host.dart`):

- La pregunta de PIN del destino no caduca: un PIN puesto pasados los
  10 min deja dos flujos. Hace falta que caduque antes que la espera del
  origen y una orden que la retire (no vale `player.release`: cerraría lo
  que el destino esté viendo por su cuenta).
- Destino con la app en segundo plano: `open` apila la ruta sin reproductor
  y `release` no hace nada.

### Tras la re-revisión

- La marca solo-TV cuenta lo que SE VE, no lo montado: ruta actual (o con un
  emergente suyo encima), no oculta por el armazón y, en un apartado de
  Ajustes, con el foco dentro.
- Deshacer atado a lo enviado: antes de pedir soltar se pregunta qué
  reproduce el otro; solo se suelta si es lo enviado, o si no dice qué y aún
  está abriendo.
- Pararse aquí tras un PIN tardío se decide mirando el reproductor de aquí
  (`HandoffController.localContent`), no lo que se cuenta a otros: vale
  también en incógnito o con el título oculto.
- Navegador: el interruptor y el QR están ocultos tras
  `RuntimeConectarMovil.webValidated` hasta validarlos en un aparato.
