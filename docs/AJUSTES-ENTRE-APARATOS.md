# Ajustes entre aparatos: qué viaja y qué se recalcula

Regla: **los ajustes son de la aplicación, no del aparato.** Todo lo que el usuario elige viaja en la copia de
seguridad (y en la sincronización entre aparatos) y se aplica en cualquier aparato, sea del modelo que sea.

La única excepción es lo que es **físicamente del aparato**: el resultado de una medida o sonda de su panel o de su
decodificador, lo que ha aprendido de sus fallos, sus capacidades, sus rutas de almacenamiento y su identidad en la
red. Eso no se aplica en otro aparato: allí se vuelve a calcular o se queda de fábrica.

Hasta la 2.24.2, diecisiete ajustes viajaban «por modelo»: iban en la copia etiquetados con el modelo del aparato
y solo volvían a ese modelo; en otro quedaban guardados e inactivos. Hoy doce de ellos viajan a cualquier aparato
y cinco siguen siendo de cada aparato.

## Qué es «modelo» para la app

Un texto: fabricante + `ro.product.model` de Android, comparado letra a letra (`DeviceModel`). Dos televisores
idénticos salvo el tamaño del panel son el mismo modelo solo si el fabricante les pone el mismo `ro.product.model`;
si el tamaño va en el nombre, eran modelos distintos y aquellos diecisiete ajustes no cruzaban entre ellos. Con la
regla nueva eso deja de importar para doce de ellos.

## Los diecisiete, uno por uno

| Ajuste | Clave | Ahora | Por qué |
|---|---|---|---|
| Volumen de la app | `volume` | **De cada aparato** | Solo lo mueven el deslizador del envío desde el teléfono y la atenuación por avisos; ni la TV ni el teléfono tienen otro control para subirlo. Un 0 llegado de otro aparato lo dejaría mudo sin remedio. Además, un 0 no se restaura nunca, ni en su propio aparato. |
| Decodificación de vídeo | `video_decoder_mode` | **Viaja, y el destino la valida** | Es una preferencia. Forzada en un aparato donde no vale deja la imagen negra o corrupta sin error: ver «El caso peligroso». |
| Salida de vídeo | `video_surface` | **Viaja, y el destino la valida** | Igual: el plano de vídeo solo se ha visto funcionar en algunas TV. |
| Evitar parpadeos en canales entrelazados | `interlaced_copy` | **Viaja** | Interruptor. Solo actúa donde el vídeo va por el plano; en los demás no hace nada. Qué canales son entrelazados (`interlaced_channels`) se aprende en cada aparato. |
| Igualar la frecuencia de la pantalla | `afr_mode` | **Viaja** | Preferencia. La app solo elige entre los modos que esa pantalla declara. |
| Igualar la frecuencia en | `afr_scope` | **Viaja** | Va con la anterior. |
| Márgenes de pantalla | `tv_overscan` | **Viaja** | Lo ajusta el usuario a ojo (0–6 %), no lo mide la app. En otra pantalla se retoca en Ajustes. |
| Sonido envolvente | `audio_passthrough` | **Viaja** | Preferencia. El envío directo solo se usa si el motor de ese aparato lo admite, y lo que falló con un equipo de sonido (`audio_surround_failed`) es de cada aparato. |
| Modo noche | `audio_night_mode` | **Viaja** | Preferencia de escucha. |
| Realzar diálogos | `audio_dialogue_boost` | **Viaja** | Preferencia de escucha. |
| Retraso del sonido | `audio_delay_ms.<salida>` | **De cada aparato** | Es una medida. Va guardado por salida, pero los altavoces, ARC y HDMI se llaman igual en todos los aparatos (`speaker`, `arc`, `hdmi`): el retraso de los altavoces de uno no vale para los de otro. |
| Retroceso en directo | `live_shift_level` | **Viaja** | Es cuánto se quiere guardar. Si en el destino no cabe, guarda menos y lo dice; ese límite se mide allí. |
| Abrir Rensi al encender | `launch_on_boot` | **Viaja** | Preferencia. |
| Recibir envíos en esta TV | `cast_receive` | **Viaja** | Preferencia. |
| Carpeta de grabaciones | `rec_location` | **De cada aparato** | Es una ruta de su almacenamiento. |
| Guardar lo ya visto para grabarlo | `rec_back_minutes` | **De cada aparato** | Gasta almacenamiento de ese aparato: cada uno decide. |
| Guardar descargas en | `dl_location` | **De cada aparato** | Es el identificador de una unidad conectada a él. |
| Nombre de la TV en la red | `cast_tv_name` | **De cada aparato** | Es su identidad: dos aparatos con el mismo nombre no se distinguirían. |

Los cinco «de cada aparato» siguen yendo en la copia etiquetados con su modelo (`PrefScope.backupPerModel`): al
restaurar en el mismo aparato vuelven, y en otro quedan guardados sin aplicarse. Si la carpeta o la unidad no
están, la app graba y descarga en la memoria interna.

## Lo que nunca viaja porque se mide o se aprende en cada aparato

| Clave | Qué es |
|---|---|
| `video_decoder_auto_memory` | Lo que «Automático» aprendió de los fallos de ese decodificador. |
| `decoder_matrix_v1` | Medida del decodificador. Se repite sola. |
| `video_decoder_software_ok` | Alguien confirmó ante esa pantalla que el software se ve bien. |
| `video_decoder_auto_restarts` | Reinicios por un decodificador atascado. |
| `interlaced_channels` | Canales vistos entrelazados. |
| `audio_surround_failed` | Equipos de sonido con los que el envolvente no sonó. |
| `remote_keys_seen_v1` | Botones que ese mando entrega en ese aparato. |
| `device_is_television`, `cast_device_id`, secretos `cast.` | Qué es el aparato y su identidad. |
| `dl_leftovers`, `dl_pending_delete`, tabla `downloads` | Archivos que están en ese aparato. |

La lista completa de lo que no viaja, con su motivo, está escrita dos veces y las dos se comparan en cada
ejecución de los tests: en la declaración de cada clave (`lib/repositories/prefs/`) y en
`test/services/backup/backup_inventario_completo_test.dart`.

## El caso peligroso: vídeo forzado a mano

«Decodificación de vídeo» y «Salida de vídeo» en un valor distinto de «Automático» pueden dejar otro aparato sin
imagen. Por eso viaja la preferencia, pero el aparato que la recibe la valida con lo que sabe de sí mismo
(`lib/services/backup/device_fit.dart`):

| Llega de otro aparato | En este aparato | Qué se hace |
|---|---|---|
| «Hardware con copia» o «Software» | TV que pinta por textura y puede llevar el decodificador de MediaTek, o TV de la que no se sabe nada | Se deja en «Automático» y se avisa. |
| «Plano de vídeo» | Cualquiera que no sea una TV MediaTek reconocida | Se deja en «Automático» y se avisa. |
| Un valor que esta versión no conoce | Cualquiera | Se deja en «Automático» y se avisa. |
| Cualquier otro caso | — | Se aplica tal cual. |

- Si el aparato no contesta qué es (el lado nativo falla o tarda más de 4 s), no se fuerza nada: todo lo que no
  sea «Automático» se deja en «Automático», con el mismo aviso.
- Solo se valida lo que llega de **otro** aparato; una copia del mismo modelo se aplica sin discutir.
- Un valor que ya estaba elegido en este aparato no se toca.
- El aviso sale en el resumen de la restauración y, en «Enviar mi configuración a la TV», en el mensaje que
  enseña la TV al terminar. `BackupReport.adjustedForDevice` lleva las claves cambiadas.
- Límite conocido: «Hardware con copia» no tiene la pregunta «¿Se ve bien el vídeo?» que sí tiene «Software». En
  una TV que no sea MediaTek ni desconocida se aplica tal cual, como si se hubiera elegido allí.
- Además siguen en pie las defensas del reproductor: la primera vez que se usa «Software» donde puede salir negro
  pregunta «¿Se ve bien el vídeo?» y vuelve solo a «Automático» si nadie contesta.

## Copias antiguas

Una copia hecha antes de este cambio trae esos ajustes en la sección «por modelo». Al restaurarla se aplican los
del modelo de este aparato y, si no los hay, los del aparato que hizo la copia; pasan por la misma validación. Lo
que la copia traiga ya entre los ajustes generales manda sobre lo etiquetado.

**Copia nueva en una app antigua.** Una versión anterior solo busca esos doce ajustes en la sección «por modelo».
Para que no los pierda, la copia nueva los escribe en los dos sitios: entre los generales y, repetidos, en la
sección del modelo que la hizo (`DeviceFit.formerlyPerModel`). Así una app antigua del mismo modelo los restaura
como siempre, también con «Reemplazar» (sin la repetición los devolvería a fábrica); en otro modelo los deja
guardados sin aplicar, que es lo que aquella versión hacía. Al leer, la app nueva ignora la repetición.

## Para quien sincroniza entre aparatos (`feat/sincronia-aparatos`)

- Qué sincronizar: toda clave con `PrefScope.backup` (`PrefsRegistry.exportValues(prefs)`), que desde ahora
  incluye las doce «Viaja» de la tabla.
- Qué no: `PrefScope.backupPerModel` (las cinco «De cada aparato»), `device` y `cache`.
- Al **recibir** valores de otro aparato, antes de guardarlos:
  `final cambiadas = await DeviceFit.apply(valores, current: loQueHayAqui);` — deja en «Automático» lo que aquí no
  vale y devuelve las claves cambiadas para avisar. El valor corregido **no** debe volver a subirse como si fuera
  una elección del usuario de este aparato: pisaría la preferencia del aparato donde sí vale. Lo correcto es
  guardar aquí «Automático» y no marcar la clave como modificada localmente.
- El mapa del mando (`remote_bindings_v1`) viaja entero. Los botones del catálogo valen en todos los aparatos; un
  botón aprendido que el catálogo no conoce lleva la lista de televisores donde se ha visto (`model` + `also`) y
  en los demás queda inactivo hasta que se pulse en «Probar mando».
- Límite conocido del mando: un código de tecla tiene un solo significado para todos los aparatos. Si el mismo
  código se vuelve a identificar en la TV B como otro botón, cambia también lo que hace en la TV A.
