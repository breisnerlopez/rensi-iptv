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
- lo que ya no está en la lista (su tarjeta no se podría abrir).

**Con «pedir el PIN al abrir Rensi» activo no se publica nada**: ni tarjetas ni Watch Next, y se
olvida lo que hubiera. No hay versión «sin título»: la carátula dice lo mismo que el título. Las
filas se vacían, no se borran, para no perder su sitio; al quitar la protección vuelven en la
siguiente publicación. Vale con la sesión desbloqueada: lo que protege es la app, no la sesión.

Las tarjetas llevan solo identificadores (`rensi://open?p=…&t=…&id=…`), nunca la dirección del
canal, y las carátulas las sirve un proveedor propio.

## Cuándo se escribe

- Solo con **datos locales**: historial, recientes, favoritos y la copia del catálogo en la base
  de datos. Construir la fila no pide nada al proveedor de IPTV.
- Cada cambio espera 2 s y los que llegan juntos se escriben de una vez.
- Con el reproductor abierto, como mucho una escritura cada 5 minutos (el avance se guarda cada
  pocos segundos y cada cambio de canal apunta un reciente); al salir del reproductor o de la
  app se escribe enseguida.
- Ocultar, bloquear, borrar historial o borrar la lista retira las tarjetas en el momento.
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

Con una lista con directo, películas y series, y la app instalada y abierta al menos una vez:

1. Ve 15 s de tres canales (A, B y C, en ese orden), marca como favorito un cuarto (D) y deja una
   película a medias. Pulsa Inicio y busca la fila de Rensi: debe empezar por la película (con
   su barra de avance), seguir con C, B, A y D, y después películas y luego series.
2. Vuelve a Rensi, ve 15 s del canal D y sal: D pasa a ser el primer canal y sale una sola vez.
3. En Ajustes › Pantalla de inicio de Google TV apaga «Incluir TV en vivo»: en el Inicio
   desaparecen los canales y las películas suben. Enciéndelo: vuelven.
4. Oculta el canal C y ponle candado al B: ninguno de los dos queda en el Inicio, aunque el PIN
   se acabe de dar.
5. Pon un canal en incógnito (menú del reproductor) durante 30 s y sal: ese canal no aparece.
6. Pulsa en el Inicio la tarjeta de un canal: abre ese canal, no otro. Pulsa la de la película
   a medias: sigue donde la dejaste.
7. Activa «pedir el PIN al abrir Rensi»: la fila de Rensi desaparece del Inicio y de «Seguir
   viendo». Desactívalo: vuelve con lo mismo.
8. Borra el historial: desaparecen las tarjetas de «seguir viendo» y los canales vistos; quedan
   los favoritos.
9. Apaga y enciende la TV sin abrir Rensi: la fila sigue igual que la dejaste.
10. Ajustes › Pantalla de inicio › Diagnóstico: en `lastRowsSync` debe verse `live` con cuántos
    recientes y favoritos se publicaron, sin ningún título.
