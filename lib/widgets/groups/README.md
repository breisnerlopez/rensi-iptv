# «Mi grupo»: contenido (recomendar, lista, fila de Inicio, actividad, seguir)

Las pantallas de crear, invitar, unirse y miembros están en `lib/screens/groups/`. Aquí vive lo que se hace
con los títulos una vez que hay grupo. Todo habla con `GroupService` (API congelada, `docs/dev/grupos.md`) y
con la base local; ninguna pantalla hace peticiones por su cuenta salvo **una** `sync()` al abrir «Lista» o
«Actividad», y nunca con la cuota agotada.

## Encender la función

Nace apagada: sin los dos valores del servicio al compilar (`GRUPOS_PROJECT_ID`, `GRUPOS_API_KEY`),
`GroupScope.ensure()` no construye nada y la ficha no ofrece «Recomendar al grupo», el Inicio no pinta «De tu
grupo» y «Personalizar Inicio» no lista la fila. Con ellos, la primera ficha o el Inicio enganchan
`GroupService.instance()` sin tocar la red. `GroupScope` solo lo leen los dos enganches en código ajeno; las
pantallas propias reciben el servicio por parámetro. En pruebas: `GroupScope.attach(servicio)`.

## Piezas

| Archivo | Qué es |
|---|---|
| `group_scope.dart` | Punto de inyección. |
| `group_catalog.dart` | Cruce de lo que llega del grupo con MI catálogo y con el control parental. Solo base local. |
| `group_recommend.dart` | «Recomendar al grupo» / «Quitar del grupo», con deshacer (aviso con acción al tacto; panel en TV). |
| `group_detail_hook.dart` | La entrada del menú «Más» de las fichas. |
| `group_shelf.dart` | La fila «De tu grupo» del Inicio y su tarjeta final. |
| `group_status.dart` | Franja de estado: sin conexión con antigüedad, límite diario con hora, servicio caído. |
| `group_parts.dart` | Página, espera con rótulo, carátula, saneado de textos recibidos. |
| `screens/groups_content/group_list_screen.dart` | `GroupListScreen` y `GroupListView` (incrustable). |
| `screens/groups_content/group_activity_screen.dart` | `GroupActivityScreen`, `GroupActivityView` (incrustable), `GroupMemberActivityScreen`, `GroupPinGate`. |

## Incrustar en «Mi grupo»

```dart
GroupListView(service: service, onInvite: abrirInvitar)
GroupPinGate(child: GroupActivityView(service: service))   // la actividad pide el PIN parental
```

`GroupActivityView` a secas **no** pide el PIN: quien la incruste la envuelve en `GroupPinGate`.

## Reglas que cumplen estas pantallas

- **Nada del proveedor sale del aparato.** De una ficha viaja el id de TMDb, el título de TMDb (o el del
  proveedor ya limpio si TMDb no lo dio), el año y la *ruta* del póster de TMDb. Prueba canario en
  `test/screens/groups_content/group_recommend_test.dart`.
- **Control parental.** Lo de una categoría oculta, bloqueada o de adultos no se puede recomendar (la entrada
  ni aparece, se haya dado el PIN o no) y, si llega de otro, no asoma en lista, fila ni actividad, ni cuenta
  en «No está en tu proveedor (n)».
- **Lo emparejado a mano manda.** `GroupCatalog` lee las correcciones de «Corregir coincidencia» de las fichas
  (`tmdb.matches`): una serie o película sin identidad en el catálogo que el usuario ató a un título se abre
  como ese título, y una que el catálogo ata mal y el usuario corrigió deja de serlo. En la actividad, lo que
  solo se tiene por una corrección a mano se abre pero no ofrece «Seguir donde lo dejó…» (el motor localiza
  el episodio por la identidad del catálogo).
- **Lo recibido es hostil.** Apodos y títulos se sanean (`groupSafe`); de un póster solo se acepta una ruta de
  TMDb bien formada.
- **Gasto.** Las pantallas no sincronizan tras recomendar o marcar (lo hace `GroupScheduler`, con su calma);
  piden una `sync()` al abrirse si la cuota no está agotada, y avisan al planificador de que están a la vista
  (`GroupScope.enter/leave`).
- **Sin foco muerto.** Cada estado tiene texto y una salida enfocable; lo que no está en mi proveedor abre un
  panel con «La vi», «Me apunto» y «Buscar en mi catálogo».
