# La fila de Rensi en el Inicio de la TV

Qué publica Rensi en la pantalla de inicio de Android TV / Google TV, en qué orden y qué no
sale nunca. Código: `lib/services/tv_home_service.dart` (reglas en `TvHomePayloads`, sin E/S) y
`android/.../TvHome*.kt` (escritura en el proveedor de TV). Pruebas:
`test/services/tv_home_fila_inicio_test.dart` y `test/services/tv_home_service_test.dart`.

El Inicio de Google TV enseña **una sola fila por aplicación** y decide él dónde la pone; Rensi
solo decide qué lleva dentro y en qué orden.

## Orden de la fila única (Google TV)

Hasta 20 tarjetas, sin repetir ninguna:

| # | Bloque | Qué lleva | Tope |
|---|---|---|---|
| 1 | Seguir viendo | Lo dejado a medias y el episodio siguiente de una serie terminada, lo más reciente primero. Una tarjeta por serie | 6 |
| 2 | TV en vivo | Los 3 últimos canales vistos, después los favoritos (en el orden de «Mi lista»), después el resto de los vistos | 6 |
| 3 | Películas | Las más nuevas del catálogo | la mitad de lo que quede |
| 4 | Series | Las más nuevas del catálogo | la otra mitad |

- Lo que un bloque no llena lo ocupan los siguientes (sin películas ni series, el directo puede
  llenar la fila).
- Un título que ya está en «Seguir viendo» no se repite como novedad; un canal que es reciente
  y favorito sale una vez.
- «Visto» es lo mismo que en «Recientes» de En vivo: el canal se vio al menos 10 segundos
  seguidos. Zapear no cuenta.
- **Sin ningún canal visto ni favorito** se publican los primeros de la lista, como antes, para
  que una instalación nueva tenga directo. En cuanto hay uno, los de la lista dejan de salir.

En el lanzador clásico de Android TV y en otros (una fila por tipo), la fila «TV en vivo» usa la
misma regla de canales, con tope de 20. «Seguir viendo» del sistema (Watch Next) se sigue
publicando igual: hasta 5 en Google TV y 10 en los demás, lo más reciente primero.

## Interruptores (Ajustes › Pantalla de inicio de Google TV)

Los cuatro que ya había; no hay ninguno nuevo, así que la copia de seguridad no cambia:
películas, series, TV en vivo y «empezar por lo que dejaste a medias». Apagar uno quita su
bloque y los demás ocupan su sitio. El orden no es configurable.

## Qué no sale nunca

El Inicio lo ve toda la casa, también con Rensi cerrada. Quedan fuera, aunque se hayan visto o
estén en favoritos:

- categorías ocultas o con PIN, y las de adultos (por su nombre);
- canales ocultos o con candado uno a uno (`LiveRules`), **esté o no desbloqueada la sesión**;
- títulos y grupos que se declaran de adultos por su nombre;
- lo visto en **incógnito**: esa sesión no escribe ni historial ni canales recientes, que es de
  donde sale la fila (`LiveRecents.add` lo rechaza además por su cuenta);
- lo que se estaba viendo **al encender el incógnito a mitad** (solo se enciende desde el menú
  del reproductor, así que siempre hay algo ya en marcha):
  - un canal sale de «Recientes» y de la fila en el momento, llevara más o menos de 10 s. Sale
    de «Recientes» aunque ya estuviera de otro día, y si era el «último canal» de este aparato
    esa marca se vacía (el arranque en «último canal» cae al siguiente reciente). Con todas las
    fuentes juntas se quita de la lista del canal, no de la activa;
  - una película o una serie sale de la fila y de Watch Next en el momento. El historial local
    guardado hasta entonces **se conserva** (sigue en «Continuar viendo» dentro de la app), pero
    no se vuelve a publicar mientras ese reproductor siga abierto, aunque se apague el incógnito.
    La supresión caduca por una sola regla: el reproductor guarda avance de ese título **sin
    incógnito** y después se cierra. Por tanto:
    - incógnito encendido y luego **apagado** en la misma sesión, seguir viendo y cerrar → al
      cerrar se publica con el avance nuevo (lo apagó el usuario);
    - cerrado en incógnito → sigue sin publicarse, también tras reiniciar la app, hasta que se
      vuelva a ver sin incógnito;
    - historial que llega de fuera (Trakt, una copia, otro aparato) no la levanta, por nuevo que
      sea; tampoco hay tope que la haga caducar por desborde.
    La lista vive en `tv_home_private_titles`, que no viaja en la copia;
- lo que ya no está en la lista (su tarjeta no se podría abrir).

**Con «pedir el PIN al abrir Rensi» activo no se publica nada**: ni tarjetas ni Watch Next, y se
olvida lo que hubiera. No hay versión «sin título»: la carátula dice lo mismo que el título. Las
filas se vacían, no se borran, para no perder su sitio; al quitar la protección vuelven en la
siguiente publicación. Vale con la sesión desbloqueada: lo que protege es la app, no la sesión.

El lado nativo, que repone las tarjetas sin Flutter (cada 6 h, cuando el Inicio lo pide, **al
actualizar la app y al encender la TV**), también lo sabe (`TvHomeRules.forbidden`): lee
`tv_home_app_locked`, que Dart deja escrito cada vez que lo comprueba. Una versión recién
actualizada que aún no lo ha escrito se juzga por `parental_scope`: si incluye la app, no se
repone nada hasta abrir Rensi (el PIN no se puede leer desde ahí; si resulta que no había PIN,
la fila vuelve al abrir la app). Igual con los canales ocultos o con candado uno a uno
(`live_hidden_channels`, `live_locked_channels`): cada tarjeta de canal lleva su clave.
Las tarjetas de canal publicadas por una versión anterior no llevan clave. **Actualizar no vacía
una fila que estaba bien**: esas tarjetas se quedan, salvo en el único caso en que no se puede
saber si una es un canal oculto o con candado: una lista M3U que tiene alguno (su clave es
`tvg-id|nombre`, que el identificador de la tarjeta no dice). Solo en esa lista se retiran (al
actualizar, y también al encender o a las 6 h si la actualización no llegó a hacerlo) y vuelven,
ya con clave, al abrir Rensi. En Xtream la clave
es el número del canal, que sí va en el identificador: se retira solo el canal afectado. Al
encender la TV (`BOOT_COMPLETED`) se repone lo registrado menos lo que los ajustes prohíben;
una fila o una tarjeta que el usuario quitó a mano en el Inicio no se vuelve a crear. Si el
registro falta o no se entiende y los ajustes lo prohíben todo (PIN al abrir, ninguna lista
abierta, ajustes ilegibles), se vacían igualmente las filas y Watch Next. Un ajuste de canales
ocultos o con candado que no sea una lista de textos cuenta como ilegible: se retira todo.

Las tarjetas llevan solo identificadores (`rensi://open?p=…&t=…&id=…`), nunca la dirección del
canal, y las carátulas las sirve un proveedor propio.

## Cuándo se escribe

- Solo con **datos locales**: historial, recientes, favoritos y la copia del catálogo en la base
  de datos. Construir la fila no pide nada al proveedor de IPTV.
- En una lista M3U los canales vistos se buscan por su clave estable, sin índice: se recorre la
  lista una vez (50 000 canales: decenas de milisegundos en la prueba), con tope de 800 filas. Un
  canal repetido en la lista sale una sola vez. En Xtream un canal siempre tiene categoría (la
  columna no admite nulos), así que el filtro por categoría no deja fuera a ninguno por no tenerla.
- Cada cambio espera 2 s y los que llegan juntos se escriben de una vez.
- Con el reproductor abierto, como mucho una escritura cada 5 minutos (el avance se guarda cada
  pocos segundos y cada cambio de canal apunta un reciente); al salir del reproductor o de la
  app se escribe enseguida.
- **Retiradas, sin antirrebote y en el registro nativo** (sobreviven a cerrar la app acto
  seguido): ocultar o bloquear una categoría o un canal, borrar historial (todo o un título),
  borrar la lista, activar el PIN al abrir la app, y encender el incógnito con una película o
  serie en marcha. El canal en incógnito sale con la republicación inmediata (sin esperar los 2 s
  ni los 5 min). El hueco que dejan se rellena en la publicación siguiente (2 s).
- Lo que deja de proceder desaparece en la siguiente publicación: la fila se reescribe entera y
  el lado nativo borra las tarjetas que ya no vienen.
- Fuera de Android TV (móvil, tableta, aparatos sin proveedor de TV) no se hace nada: ni
  temporizadores ni llamadas.

## Al pulsar una tarjeta

Abre Rensi con ese contenido por el mismo camino que una tarjeta de dentro de la app
(`navigateByContentType` / `playByContentType`): espera al desbloqueo de la app, pide el PIN si
el canal o la categoría lo tienen, y la reproducción pasa por el reproductor de siempre, con su
control de conexiones. Si el título ya no existe, lo dice. Esta parte no cambia con el orden
nuevo: las tarjetas de canal llevan el mismo enlace que antes.

## Guion de validación en una TV con Google TV

Con una lista con directo, películas y series, la app instalada y abierta al menos una vez, y sin
tocar nada más entre paso y paso. «Fila» es la de Rensi en el Inicio de Google.

1. Ve 15 s de tres canales (A, B y C, en ese orden), marca como favorito un cuarto (D) y deja una
   película a medias. Inicio: la fila empieza por la película (con su barra), sigue con C, B, A y
   D, después películas y luego series. Vuelve, ve 15 s de D y sal: D es el primer canal, una vez.
2. Zapea 10 canales seguidos, 15 s cada uno, sin salir del reproductor, y sal al Inicio: la fila
   cambia una vez al salir (no parpadea diez veces) y empieza por los 3 últimos. En Diagnóstico,
   `lastRowsSync.at` es de la salida.
3. Apaga «Incluir TV en vivo»: desaparecen los canales y las películas suben. Enciéndelo: vuelven.
4. Candado a un canal que esté en la fila y **mata la app antes de 2 s** (Inicio › forzar
   detención o quitarla de recientes): el canal ya no está en la fila. Repite ocultando otro.
5. Incógnito, dos variantes, mirando la fila nada más salir:
   a) pon un canal nuevo y enciende incógnito **antes** de 10 s: no aparece;
   b) pon otro, espera **20 s** (ya está en la fila si sales a mirar), vuelve, enciende incógnito
      y sal: ha desaparecido, y sigue sin estar tras apagar y encender la TV.
   Repite b) con una película ya empezada: desaparece de la fila y de «Seguir viendo» de Google,
   pero dentro de Rensi sigue en «Continuar viendo».
6. Pulsa en el Inicio la tarjeta de un canal: abre ese canal. Pulsa la de la película a medias:
   sigue donde la dejaste. Ponle candado a un canal de la fila y pulsa su tarjeta enseguida, si
   el Inicio aún la enseña (lo normal es que ya no esté): debe pedir el PIN antes de sonar.
7. Activa «pedir el PIN al abrir Rensi»: la fila desaparece y en **«Seguir viendo» del sistema**
   (la fila de Google, no la de Rensi) no queda ningún título de Rensi. Desactívalo: vuelven.
8. Con ese PIN activo, **instala encima la versión nueva sin abrir Rensi** y reinicia la TV: la
   fila sigue vacía tras la actualización, tras el reinicio y pasadas 6 h. (Viniendo de una
   versión anterior a esta: la fila debe vaciarse sola al actualizar, sin abrir la app.)
9. Borra el historial: se van las tarjetas de «seguir viendo» y los canales vistos; quedan los
   favoritos. Apaga y enciende la TV sin abrir Rensi: la fila sigue igual.
10. Con una lista M3U grande (decenas de miles de canales), ve un canal y sal: la fila se
    actualiza en el tiempo de siempre y un canal repetido en la lista sale una sola vez. En
    Diagnóstico, `lastRowsSync.live` cuenta recientes y favoritos, sin ningún título.
