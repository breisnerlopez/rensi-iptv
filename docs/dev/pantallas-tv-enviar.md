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

Buscar de la TV no tiene campo de texto real: cuando esa rama publique
`lib/services/commands/areas/text_commands.dart`, la pantalla de búsqueda se
apunta con `RemoteTextTargets.push(RemoteTextTarget(kind: RemoteTextKind.search, …))`
en `initState`, `remove` en `dispose` y `notifyChanged()` al cambiar con el
mando; el `from` de `write` alimenta «Escribiendo desde {device}…»
(`AppHandoffNotices.instance.info`, texto `env_phone_typing`).

Con la cara web (página del navegador): «Conectar el móvil» ofrece el
interruptor del navegador y el QR solo si la puerta ya sirve su página
(`runtime.hub.gate.pages != null`, que la cara web registra con el enganche
`CastReceiverRuntime.beforeStart`). Sin ella no se ofrecen: llevarían a una
página que no existe.

Pegar desde el móvil o la web solo con OK en la TV: el diálogo ya existe
(`lib/widgets/cast/paste_offer.dart`, prueba en
`test/widgets/cast/paste_offer_test.dart`). Cuando `feat/companero-app`
publique `RemoteTextOffer`, en el arranque:

```dart
RemoteTextTargets.confirmOffer = (o) => PasteOffers.ask(
    PasteOffer(from: o.from, label: o.label, secret: o.secret,
        length: o.length, preview: o.preview),
    timeout: RemoteTextTargets.offerTimeout);
RemoteTextTargets.offerWithdrawn.listen((_) => PasteOffers.withdraw());
```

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
- Tests de otros autores ajustados a la ruta nueva, sin quitar aserciones:
  `test/services/cast/handoff/handoff_e2e_test.dart`,
  `test/screens/settings/settings_tv_test.dart`,
  `test/widgets/cast/cast_receiver_runtime_test.dart`.
