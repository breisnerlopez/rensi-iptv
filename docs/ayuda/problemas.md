# Si algo no se ve bien

- **Imagen negra, verde o a saltos:** deja el decodificador de vídeo en
  «Automático» (Ajustes → Reproducción). Si sigue igual con un título, prueba
  «Software» para ese caso: consume más, pero sirve para saber de dónde viene.
- **Una película o un episodio se corta:** Rensi avisa «Se perdió la conexión.
  Reintentando…» y vuelve sola al mismo punto: reintenta a los 2, 4, 8, 15 y
  30 s, luego cada 30 s durante cinco minutos y después cada 2 minutos, mientras
  sigas en el reproductor (en una caída de un día entero, unas 960 peticiones
  al proveedor, contando las comprobaciones de por qué no abre). Pasado medio minuto sale el aviso grande con
  «Intentar de nuevo», que reintenta en el acto; también lo hace al volver la
  red. Solo se para, con la pantalla de error, si el proveedor contesta que no
  deja o que ya no lo tiene. Límites que conviene saber:
  - Un título que **no llega a abrir** se reintenta cuatro veces y queda la
    pantalla de error con «Intentar de nuevo».
  - Si a mitad el servidor contesta algo que no es vídeo (por ejemplo la página
    de un portal wifi), sale el error sin más reintentos.
  - En el teléfono, con Rensi en segundo plano, no se reintenta: lo hace al
    volver a la app.
  - En el teléfono, mientras la red está caída, el reproductor puede abrir un
    instante una segunda conexión al reenganchar; en la TV nunca hay más de una.
  - Un corte en los últimos cinco segundos se toma por el final.
- **No carga nada de una lista:** comprueba en la ficha de la lista que no haya
  caducado y que no se use a la vez en más aparatos de los que permite.
- **Faltan carátulas:** se piden a TMDb por el título; si el nombre de la lista es
  raro, Rensi pinta una carátula con el título.
- **Los botones del mando no hacen lo que esperas:** Ajustes → Mando enseña cada
  botón y permite cambiarlo.

Si nada funciona, [abre una incidencia](https://github.com/breisnerlopez/rensi-iptv/issues)
con el modelo del aparato y la versión (Acerca de). Sin direcciones ni contraseñas.
