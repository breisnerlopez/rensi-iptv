# Asistente: qué hace cada acción de la app

Cada acción de la app que el asistente puede pedir, con la orden que la cubre, su nivel y
lo que la frena. Lo que no está cubierto lleva su motivo. Las órdenes viven en
`lib/services/assistant/assistant_tools.dart` (`AssistantToolbox.specs` y `levels`).

Niveles: **leer** (no cambia nada), **actuar** (abre o reproduce), **cambiar** (con
«Deshacer») y **destructivo** (pregunta siempre antes).

| Acción de la app | Orden | Nivel | Freno |
|---|---|---|---|
| Buscar por título, persona o canal, con filtros de tipo, género, década, nota y estado | `search_catalog` | leer | Control parental: lo oculto y lo bloqueado no sale |
| Ver qué géneros, décadas y categorías hay | `list_filters` | leer | Control parental |
| Historial, Seguir viendo, Mi lista, lista de deseos | `get_library` | leer | Control parental |
| «¿Qué veo?», parecidas a una que tengo | `recommend` | leer | Control parental; solo títulos del catálogo propio |
| Ficha de un título (sinopsis, reparto, duración) | `get_details` | leer | Textos acotados y sin datos de acceso |
| Abrir la ficha | `open_title` | actuar | PIN si el título está protegido |
| Reproducir película, episodio o canal; seguir una serie | `play` | actuar | PIN; no abre nada con todas las conexiones de la cuenta ocupadas; cierra lo que suena y espera a que suelte su conexión antes de abrir (`replacePlayer`) |
| Tráiler | `play_trailer` | actuar | Solo de títulos del catálogo: un nombre que no esté no se busca fuera |
| Añadir o quitar de Mi lista | `set_favorite` | cambiar | «Deshacer» 8 s; del segundo cambio de la petición en adelante, pregunta |
| Marcar visto o no visto | `set_watched` | cambiar | Igual; desmarcar guarda el avance para poder devolverlo |
| Ver los ajustes y su valor | `list_settings` | leer | PIN si Ajustes está protegido; sin los del control parental |
| Cambiar un ajuste (interruptor, opción o número) | `set_setting` | cambiar | «antes → después» y «Deshacer»; pregunta si en la conversación se leyó catálogo; los del control parental no se listan ni se envían, y cambiarlos pide confirmación y PIN |
| Ir a Inicio, Películas, Series, En vivo, Mi lista, Ajustes, Buscar, Listas | `navigate` | actuar | Ninguno |
| Ver qué listas hay | `list_sources` | leer | PIN si Listas está protegido; se envían como «List N», nunca su nombre |
| Cambiar de lista activa | `navigate` con `screen: "sources"` y `source: N` | destructivo | Pregunta la app con el nombre de la lista; PIN si Listas está protegido |
| Borrar historial (todo, por tipo, por fechas o un título), Mi lista, búsquedas | `clear_data` | destructivo | PIN si Ajustes está protegido; confirmación escrita por la app con la cifra; un título suelto, con «Deshacer» |
| Quitar de Seguir viendo | `clear_data` con `what: "continue_watching"` | cambiar | PIN si Ajustes está protegido; «Deshacer» |
| Desvincular Trakt o Google Drive | `disconnect_account` | destructivo | PIN si Ajustes está protegido; confirmación escrita por la app |
| Cambiar el PIN, restaurar una copia | `protected_action` | actuar | Solo abre Ajustes: lo hace la persona |

## Fuera, y por qué

| Acción | Motivo |
|---|---|
| Ajustes de texto (direcciones de guía, nombre del aparato, claves propias) | Son texto libre que puede ser una dirección o una clave: el asistente no los lee ni los escribe. Se cambian en Ajustes |
| Ajustes que son una tarjeta (Trakt, Google Drive, mando, enviar a la TV, ubicación de descargas, decodificador, asistente) | Son pantallas con varios pasos o permisos del sistema, no un valor. `navigate` lleva a Ajustes |
| Añadir, editar o borrar una lista | Piden la dirección y la cuenta del proveedor, que nunca pasan por el asistente. `navigate` abre Listas |
| La clave del asistente y el servicio elegido | El asistente no se configura a sí mismo |
| Descargas, grabaciones y enviar a otra TV | Son de otras ramas en curso; se añadirán como órdenes cuando estén |
| Restaurar una copia y cambiar el PIN | Decisión del equipo: el asistente abre la pantalla, no lo ejecuta |
| Guía de programas (qué echan ahora) | No hay orden todavía: la guía se consulta en En vivo |

## Reglas que valen para todas

- En la app, cada orden se ejecuta POR el registro común (`AppCommands`), con el nombre
  `assistant.<orden>` y el papel `assistant` (`lib/services/commands/areas/asistente_commands.dart`,
  `runAssistantOrder`). Ninguna otra cara (otra TV, el móvil, la página, un invitado) puede
  pedirlas. Lo que abre, cambia o borra cede ante una pregunta que solo se contesta con el
  mando (`TvOnlyPrompts`): contesta `busy` y no hace nada. Las preguntas del propio
  asistente (confirmaciones y PIN) se declaran también solo-TV, así que nadie de fuera las
  contesta por la persona. El asistente no tiene ninguna orden que escriba texto en un
  formulario, ni de listas ni de credenciales.

- Un «no» en una pregunta cierra las demás preguntas de esa petición.
- Un cambio sin preguntar por petición; como mucho dos borrados de un título sin preguntar.
- Cada referencia a un título se revalida contra el control parental en cada uso. Lo
  oculto y lo que lleva candado (categorías, y canales marcados a mano con `LiveRules`)
  no sale nunca, tampoco con el PIN dado en la sesión.
- Toda orden que acaba en reproducción (`play`, y `open_title` de un canal o de una
  lista sin fichas) y las tarjetas pasan por `AssistantToolbox.playbackGate`.
- `backup_auto`, `dl_wifi_only`, `dl_delete_watched`, `dl_smart`, `dl_max_parallel`,
  `update_channel` y `launch_on_boot` se preguntan siempre (`alwaysAsked`).
- «Pedido hace poco» (`assistant_recent`) no viaja en la copia.
- Con la app cerrada por PIN no contesta ninguna orden.
- Topes: 6 vueltas por petición, 6 órdenes por vuelta, 20 resultados, 6 000 letras por
  resultado y 24 000 por petición, 30 s de espera al servicio, 8 peticiones de
  conversación y un tope de peticiones al día que elige la persona (100 de fábrica).
- Lo que sale hacia el servicio está declarado campo a campo en
  `lib/services/assistant/assistant_disclosure.dart`; un campo nuevo sin declarar rompe
  `test/services/assistant/disclosure_test.dart`.
- La página para poner la clave es de un solo uso (manda la seguridad): quien la recarga
  tras guardar ve cómo acabó y que está cerrada.
