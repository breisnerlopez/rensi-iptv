# Grupos: guion de validación en aparatos (dos TV y un teléfono)

Lo que los tests de pantalla no pueden decir: cómo se ve a tres metros, cómo responde el mando de verdad, qué
lee TalkBack y qué pasa con una red real. Nada de esto se ha hecho todavía en un aparato.

Se apunta por cada paso: **bien / mal / dudoso**, con foto si es «mal». Un paso «mal» en las secciones 1–6 y
10–15 bloquea la salida; en 7–9, se anota y se decide.

## Antes de empezar

- **Aparatos:** TV-A (la que lleva el grupo), TV-B (otra persona), Teléfono (primero como otro aparato de la
  persona de TV-A; después, como tercera persona).
- **App:** la misma compilación QA en los tres, con el servicio de grupos configurado (`GRUPOS_PROJECT_ID`,
  `GRUPOS_API_KEY`) y, para la sección 5, `GRUPOS_INVITE_URL` apuntando a la página `docs/invitar/` publicada.
  Sin `GRUPOS_INVITE_URL`, la sección 5 se salta y se anota.
- Cada aparato con **su propia lista** cargada y al menos una película que esté en las dos TV y otra que solo
  esté en TV-A (para «No está en tu proveedor»).
- Ningún aparato en un grupo: Ajustes → Cuentas → «Mi grupo» debe decir «Crea un grupo o únete con un código».
- Un reloj a mano (para las caducidades) y la forma de cortar la red de cada aparato (modo avión en el teléfono;
  en la TV, apagar la Wi-Fi desde sus ajustes o desenchufar el cable).
- PIN parental **sin poner** al empezar; se pone en la sección 8.

## 1. Crear e invitar (TV-A, solo mando)

1. Ajustes → Cuentas → «Mi grupo». *Se ve qué es, «Crear un grupo», «Unirme con un código» y «Qué ven los demás
   de ti». El foco está en «Crear un grupo».*
2. OK en «Crear un grupo». *El nombre propuesto es «Mi grupo» y «Tu nombre» es el modelo de la TV. La casilla
   «Compartir lo que veo» está marcada y su texto dice qué verán los demás. El foco está en «Crear».*
3. Cambiar el nombre con el teclado de la TV: OK sobre el campo abre el teclado; ATRÁS lo cierra sin salir de la
   pantalla. *El contador «n de 30» avanza. No se puede pasar de 30.*
4. OK en «Crear». *Aviso «Grupo creado». Se vuelve a «Mi grupo», ya con el grupo: «Invitar», «Lista del grupo»,
   «Actividad del grupo», «Personas: 1 de 8», «Tú · Lleva el grupo».*
5. OK en «Invitar». *Código de 12 caracteres en tres bloques de cuatro, legible desde el sofá (a 3 m, sin levantarse).
   Debajo, «Caduca en 48 horas» y «Personas: 1 de 8». Si hay página de invitación, un QR.* **Apuntar el código.**
6. ATRÁS. *Se vuelve a «Mi grupo» con el foco en «Invitar».*

## 2. Unirse con el teclado de 32 teclas (TV-B, solo mando)

1. «Mi grupo» → «Unirme con un código». *Teclado de 4 filas de 8 teclas, sin I, L, O ni U. El foco está en la
   primera tecla. Arriba, los doce huecos del código.*
2. Escribir el código de TV-A con la cruceta. *Cada pulsación rellena un hueco. Al duodécimo carácter pasa sola a la
   pantalla de repaso con el foco en «Unirme».*
3. ATRÁS. *Vuelve al teclado con el código intacto.* Borrar el último carácter y poner uno equivocado; OK en
   «Unirme». *«Ese código no es correcto…»; vuelve al teclado y el código sigue escrito.* Corregirlo.
4. Desmarcar «Compartir lo que veo» y OK en «Unirme». *Aviso de que ya está en el grupo; se ve «Mi grupo» con dos
   personas.*
5. En TV-A, con «Mi grupo» abierto, esperar o salir y volver a entrar. *«Personas: 2 de 8» (si estaba abierto,
   además el aviso «… se ha unido»). La persona de
   TV-B aparece con su aparato y «Ha pausado lo que comparte» (entró sin compartir).*
6. En TV-B, «Pausar lo que comparto» → apagarlo. *En TV-A, tras volver a entrar, ya no dice que está en pausa.*

## 3. El teléfono como otro aparato mío (TV-A + Teléfono)

1. En TV-A: «Mi grupo» → «Añadir otro aparato mío». *Código grande, «Caduca en 9:00» bajando al segundo, y el
   aviso «Solo para tus aparatos… No lo envíes a nadie». No hay «Compartir», «Copiar» ni QR.*
2. Dejar pasar un minuto mirando. *La cuenta baja sin saltos ni parpadeos; al llegar a 1:00 cambia de color.*
3. En el Teléfono: «Mi grupo» → «Unirme con un código» → escribir ese código → «Unirme». *Entra con el mismo
   nombre que TV-A, aunque se haya escrito otro.*
4. En TV-A. *La pantalla del código se cierra sola con «… ya está en el grupo». «Mi grupo» sigue con 2
   personas, y la propia dice «2 aparatos».*
5. En TV-A, OK sobre la fila propia. *«Mis aparatos»: la TV («Este aparato · Lleva el grupo») y el teléfono
   («Quitar aparato»).*
6. Repetir el paso 1 y **no** usar el código; esperar los 9 minutos. *«Este código ha caducado…» con «Nuevo
   código» y «Volver»; el foco no se pierde.* Intentar unirse con el caducado desde otro aparato. *Se rechaza.*

## 4. Quitar un aparato, traspasar, quitar a alguien, salir y borrar

1. TV-A → fila propia → el teléfono → «Quitar aparato». *Confirmación con el foco en «Cancelar».* Cancelar.
   *No cambia nada.* Repetir y confirmar. *«Aparato quitado»; vuelve a «1 aparato». En el Teléfono, al abrir
   «Mi grupo», ya no está en el grupo.*
2. Volver a meter el Teléfono, ahora **como tercera persona**: código de «Invitar» de TV-A. *«Personas: 3 de 8».*
3. TV-A → ficha de la persona de TV-B → «Traspasar el grupo a …». *Confirmación que dice quién invitará y
   quitará desde ahora; foco en «Cancelar».* Confirmar. *Aviso «… lleva ahora el grupo». En TV-A desaparecen
   «Invitar» y «Borrar el grupo»; aparece «Salir del grupo» y «Solo … puede invitar».*
4. TV-B: salir y volver a entrar en «Mi grupo». *Ahora tiene «Invitar» y «Borrar el grupo».*
5. TV-B → ficha de la persona del Teléfono → «Quitar del grupo» → confirmar. *«… ya no está en el grupo». En el
   Teléfono, al abrir: «Ya no estás en este grupo.»* Intentar volver con un código nuevo de TV-B. *«No puedes
   volver a este grupo desde este aparato…».*
6. TV-A → «Salir del grupo» → confirmar. *Sale; «Mi grupo» vuelve a la pantalla de crear/unirse.*
7. TV-B → «Borrar el grupo» → confirmar. *Mientras borra hay un rótulo de espera; al acabar, «Grupo borrado».*

## 5. Invitar por enlace (necesita `GRUPOS_INVITE_URL`)

Rehacer un grupo en TV-A.

1. En el Teléfono (dentro del grupo como quien lo lleva; si no, hacerlo desde un teléfono que lo lleve):
   «Invitar» → «Compartir invitación». *La hoja del sistema lleva el enlace, el código y la caducidad.*
2. Abrir ese enlace en el navegador de otro teléfono con la app. *Página en el idioma del teléfono, el código en
   grande, aviso de usarla solo si viene de alguien conocido.* Tocar «Abrir en Rensi». *Se abre la app en
   «Unirme con un código» con el código puesto. **No se une sola.***
3. Abrir el mismo enlace en un teléfono **sin** la app. *«Abrir en Rensi» no hace nada y la página lo explica; el
   código se puede copiar.*
4. En TV-A, «Invitar». *Hay QR; la cámara del teléfono lo abre en esa misma página.*

## 6. Sin red y límites

1. TV-B sin red → abrir «Mi grupo». *Se ve lo último que se supo, con «Sin conexión · datos de hace …».*
   Cambiar «Pausar lo que comparto». *Se añade «Tus cambios se enviarán cuando vuelva la conexión…».* Volver a
   dar red y reabrir. *El aviso desaparece.*
2. TV-B sin red → «Unirme con un código» (fuera de un grupo). *Error de conexión con «Reintentar»; el código
   sigue escrito.*
3. TV-A sin red → «Invitar» / «Añadir otro aparato mío». *Error de conexión con «Reintentar» y «Volver»; el foco
   nunca se pierde.* Dar red y «Reintentar». *Sale el código.*
4. TV-A sin red → traspasar o quitar a alguien. *Lo dice arriba de «Mi grupo» y nada cambia.*
5. Grupo lleno (si se dispone de 8 aparatos; si no, se anota «no probado»). *Al noveno: «El grupo está lleno
   (8).»*

## 7. Lista, actividad y «No compartir este título»

1. TV-A: en la ficha de una película que esté en las dos TV, «Más» → «Recomendar al grupo».
2. TV-B: «Mi grupo» → «Lista del grupo». *Está la película; OK abre sus acciones.* ATRÁS. *Vuelve a «Mi grupo»
   con el foco en «Lista del grupo».*
3. TV-A: ver unos minutos de una película. TV-B: «Actividad del grupo» → la persona de TV-A. *Sale el título con
   su avance.*
4. TV-A: «Actividad del grupo» → «Tú» → ese título → «No compartir este título». *Desaparece de la lista propia y
   aparece «No compartes 1 título · … todos a la vez…».* TV-B, tras reabrir: *ya no lo ve.*
5. TV-A: OK en «No compartes 1 título» → confirmar. *Vuelve a compartirse.*

## 8. PIN parental

1. Poner un PIN parental en TV-A. Entrar en «Mi grupo» desde Ajustes. *Pide el PIN.* Cancelar. *No entra.*
2. Con el PIN dado, «Actividad del grupo». *Pide el PIN (si no se dio ya en esta sesión).* Cancelar. *No se ve la
   actividad de nadie, y hay salida con el mando.*
3. **Lo que no tiene vuelta pide el PIN siempre**, aunque se acabe de dar (sin periodo de gracia). Recién dado el
   PIN, en TV-A: ficha de la persona de TV-B → «Quitar del grupo» → confirmar. *Pide el PIN otra vez.* Cancelar.
   *No se quita a nadie y el foco vuelve a la pantalla.* Repetir con «Traspasar el grupo», con quitar un aparato
   (sección 4), con «Borrar el grupo» y con «Salir del grupo». *Todos piden el PIN después de confirmar; cancelar
   el diálogo de confirmación no llega a pedirlo.* También lo piden, antes de enseñar ningún código: «Invitar»
   (haya o no un código vivo: la pantalla lo enseña), «Nuevo código» y «Anular código» dentro de «Invitar», y
   «Añadir otro aparato mío».
4. **«Lista del grupo» desde fuera de «Mi grupo».** Con el PIN sin dar en esta sesión (cerrar y abrir la app):
   Inicio → fila «De tu grupo» → «Ver la lista», y también desde la ficha de un título → «Recomendar al grupo» →
   «Ver la lista». *Las dos piden el PIN; sin darlo se lee «La lista del grupo está protegida por el PIN
   parental» y no se ve ni un título.*
5. **Fila «De tu grupo» con el PIN cerrado.** TV-B recomienda un título que en TV-A está en una categoría
   **bloqueada**, otro de una categoría **oculta** y uno normal. En TV-A, recién abierta la app (PIN sin dar):
   *en la fila de Inicio solo asoma el normal.* Dar el PIN (entrando en una categoría bloqueada) y volver a
   Inicio: *el de la oculta no aparece nunca; se anota si el de la bloqueada aparece ahora (es lo esperado: es lo mismo
   que hace el resto de Inicio con el PIN dado).*
6. **Lo que no está en mi catálogo, con el PIN cerrado.** TV-B recomienda un título que TV-A no tiene. En TV-A,
   abrir «Lista del grupo» dando el PIN, con el periodo de gracia del PIN puesto a «pedir siempre»: *bajo «No
   está en tu proveedor» la fila dice «Un título que no está en tu lista», sin carátula ni año, y su panel no
   ofrece «Buscar».* Con el periodo de gracia normal y el PIN recién dado: *se lee su título.*

## 9. Accesibilidad e idiomas

1. **TalkBack** en el Teléfono, recorriendo «Mi grupo», «Invitar» y «Añadir otro aparato mío»: *el código se lee
   carácter a carácter; la cuenta atrás se anuncia por minutos, no cada segundo; cada botón tiene nombre; los
   avisos de error se leen solos.*
2. **TalkBack en una TV** (si la TV lo tiene), mismo recorrido con el mando.
3. Tamaño de letra del sistema al máximo en el Teléfono: *nada cortado ni montado en «Mi grupo», «Invitar»,
   «Unirme» y la ficha de una persona.*
4. Cambiar el idioma de la app a **árabe**: *todo de derecha a izquierda salvo el código, que sigue de izquierda
   a derecha.* Y a **alemán** y **ruso** (los textos más largos): *nada cortado en la TV.*
5. En la TV, recorrer «Mi grupo» de arriba abajo solo con ABAJO y volver con ARRIBA: *se pasa por todo, el foco
   siempre se ve, y ATRÁS sale a Ajustes.*

## 10. La compilación sin el servicio (una TV)

Instalar una compilación hecha **sin** `GRUPOS_PROJECT_ID` ni `GRUPOS_API_KEY` (y, en la app de pruebas, sin
`qa_base_grupos`).

1. Ajustes → Cuentas. *No hay tarjeta «Mi grupo».* Buscar «grupo» en el buscador de Ajustes. *No sale nada.*
2. Inicio. *No hay fila «De tu grupo», ni hueco donde iría.*
3. Ficha de una película y de una serie. *No hay «Recomendar al grupo» ni ninguna otra entrada de grupos.*
4. Abrir `rensi://grupo?c=K7QM-2XRD-9ABC` (desde la página de invitación o con `adb shell am start -a
   android.intent.action.VIEW -d`). *La app se abre en Inicio y no pasa nada más.*
5. `adb logcat` durante el arranque: *ni una línea que empiece por «grupos:».*

## 11. Memoria y arranque (la TV de 2,4 GB)

Cada medida, tres veces; se apunta la mediana. La TV recién reiniciada y con su lista ya cargada.

1. **Arranque.** Tiempo desde pulsar el icono hasta poder mover el foco en Inicio (`adb shell am start -W` da
   `TotalTime`; el resto, con cronómetro): (a) compilación sin el servicio, (b) con el servicio y **sin** grupo,
   (c) con grupo de 3 personas y la lista con 30 títulos. *(b) no se distingue de (a); (c) no añade más de
   medio segundo, y la fila «De tu grupo» aparece después sin mover el foco.*
2. **Memoria.** `adb shell dumpsys meminfo info.breisner.rensi.iptv` (línea `TOTAL PSS`) en Inicio tras un
   minuto quieto, en los mismos tres casos. *(b) ≈ (a); (c) no añade más de unos pocos MB.* Repetir tras abrir y
   cerrar «Mi grupo», «Lista del grupo» y «Actividad del grupo» diez veces. *No crece de una vuelta a otra.*
3. **Reproducción larga sin peticiones.** Con grupo, reproducir una película 90 minutos sin tocar nada. Con el
   servicio simulado (`dart tool/fake_grupos/serve.dart`, `/fake/stats` antes y después) o, con el servicio
   real, mirando el uso del día en la consola. *Ni una petición del grupo mientras se reproduce. Al salir del
   reproductor sube el avance una vez, pasada la calma.* Sin cortes ni saltos achacables al grupo.
4. **En reposo.** Con grupo, la app en Inicio una hora. *Una consulta cada cuarto de hora, no más.* Con la app en
   segundo plano otra hora: *ninguna.*

## 12. Privacidad de verdad (TV-A comparte, se mira en TV-B)

Cada paso se comprueba **en TV-B**, en «Actividad del grupo» → la persona de TV-A, tras reabrir la pantalla
(y esperar a que TV-A haya subido: medio minuto después de salir del reproductor).

1. **Oculto.** TV-A ve 5 minutos de un título de una categoría que tiene **oculta** (entrando por el buscador o
   por «Seguir viendo» antes de ocultarla). *TV-B no lo ve.*
2. **Candado.** Lo mismo con una categoría **bloqueada** con PIN. *TV-B no lo ve, con el PIN de TV-A dado o sin
   dar.*
3. **Adultos.** Lo mismo con un título de una categoría de adultos y con uno cuyo nombre lo delata. *TV-B no ve
   ninguno.*
4. **Directo y diferido.** TV-A ve un canal en directo y un programa en diferido. *TV-B no ve ninguno.*
5. **Incógnito desde el principio.** TV-A abre una película, activa incógnito en los primeros segundos y ve 10
   minutos. *TV-B no la ve.*
6. **Incógnito a mitad.** TV-A ve 10 minutos de una película **que no ha visto antes**, sale, espera un minuto.
   *TV-B la ve.* TV-A la reanuda, ve 2 minutos, **activa incógnito**, ve 10 minutos más, sale. *En TV-B
   desaparece de la actividad de TV-A: lo que ya se había subido se retira.* En TV-A, «Seguir viendo» sigue
   ofreciéndola donde se quedó antes del incógnito.
7. **Incógnito quitado antes de salir.** Como el 6, pero desactivando incógnito un minuto antes de salir.
   *Tampoco aparece en TV-B: el título entero de esa sesión queda fuera.*
8. **Apagar la TV en plena sesión privada.** Como el 6, pero en vez de salir del reproductor, apagar la TV (o
   forzar el cierre de la app) con la película puesta en incógnito. Encenderla y abrir la app. *En medio minuto,
   sin tocar nada, desaparece de TV-B.*
9. **Mi otro aparato.** Con el Teléfono como otro aparato de la persona de TV-A y la sincronización entre
   aparatos activada: repetir el 6 en TV-A y esperar a que el Teléfono reciba el historial. *En el Teléfono el
   título sale en «Seguir viendo»; en TV-B sigue sin aparecer.* Límite conocido: si el Teléfono ya tenía la fila
   de antes del incógnito, puede tardar en retirarla hasta su siguiente pasada (45 s en primer plano, 5 min en
   segundo plano, más si está apagado); se anota cuánto tarda, no es un fallo. Lo mismo recargando la lista en TV-A
   (Ajustes → actualizar la lista) y restaurando una copia de TV-A en otro aparato: *sigue sin aparecer.*
10. **Otro día, a la vista.** TV-A vuelve a ver ese título sin incógnito. *Vuelve a aparecer en TV-B, con el
   avance nuevo.*
11. **«No compartir este título»** (sección 7, pasos 4 y 5) y **«Compartir lo que veo» apagado**: *en TV-B, «No
   comparte lo que ve», sin un solo título.*
12. **Lo que nunca viaja.** En TV-B, en ninguna pantalla del grupo: *ni el nombre del proveedor de TV-A, ni sus
    categorías, ni carátulas de su proveedor, ni a qué hora se conectó.*

## 13. El enlace con la app bloqueada y con algo reproduciéndose (Teléfono y una TV)

`rensi://grupo?c=CÓDIGO` con un código vigente; en la TV, con `adb shell am start -a android.intent.action.VIEW -d`.

1. **«Pedir el PIN al abrir» activado, app cerrada.** Abrir el enlace. *Se ve el bloqueo de la app y nada más:
   ningún diálogo detrás, el foco en el bloqueo.* Dar el PIN. *Entonces aparece «Unirme con un código» con el
   código puesto (y antes, el PIN parental si protege «Mi grupo»).* No se ha unido sola.
2. Lo mismo, y en el bloqueo pulsar ATRÁS / salir. Volver a abrir la app a mano. *No aparece «Unirme»: el enlace
   se descartó.*
3. **App en segundo plano y bloqueada.** Abrir el enlace. *Igual que el 1.*
4. **Con una película reproduciéndose.** Abrir el enlace. *Se anota qué pasa: la reproducción no debe cortarse
   de golpe ni quedar sonando detrás de «Unirme».* (Este paso decide si hace falta más trabajo; hoy la pantalla
   se abre encima.)
5. **Girar el teléfono / cambiar el tamaño de letra del sistema con «Unirme» abierta desde un enlace**, y
   **«No mantener actividades»** (opciones de desarrollo) saliendo y volviendo. *No se abre un segundo
   «Unirme», ni reaparece tras cerrarla.*
6. Abrir la app desde **Recientes** después de haber entrado por un enlace. *No vuelve a abrir «Unirme».*
7. Un enlace con algo que no es un código (`rensi://grupo?c=hola`). *La app se abre y no pasa nada.*
8. Con la app bloqueada, abrir un enlace y, sin desbloquear, abrir otro con **otro** código. Desbloquear.
   *«Unirme» se abre una vez, con el segundo código.*

## 14. Me quitan con la pantalla abierta (TV-A lleva el grupo, TV-B mira)

1. TV-B con «Mi grupo» abierta. TV-A quita a la persona de TV-B. *En TV-B, en la siguiente consulta (hasta cinco
   minutos, o al salir y volver a entrar), la pantalla dice que ya no está en el grupo, sin quedarse a medias
   ni perder el foco; ATRÁS sale.*
2. Lo mismo con TV-B en «Lista del grupo», en «Actividad del grupo» y en la ficha de una persona abierta.
   *Ninguna se queda enseñando datos del grupo; todas tienen salida con el mando.*
3. TV-B con el diálogo de «Salir del grupo» abierto mientras la quitan; confirmar. *Mensaje claro, sin error
   técnico.*
4. TV-A **borra** el grupo con TV-B en «Mi grupo». *TV-B dice que el grupo ya no existe.*
5. Tras 1 o 4, en TV-B: *la fila «De tu grupo» de Inicio desaparece y «Recomendar al grupo» deja de salir en las
   fichas.* Unirse a otro grupo funciona.

## 15. Cuota agotada (con el servicio simulado)

App de pruebas con `qa_base_grupos` apuntando a `dart tool/fake_grupos/serve.dart` (en una TV, con
`adb reverse`). Agotar con `/fake/exhaust`, renovar con `/fake/renew`, contar con `/fake/stats`.

1. Con grupo, agotar la cuota y abrir «Mi grupo». *Dice que el servicio llegó a su límite de hoy y **a qué hora
   vuelve** (hora local); no ofrece «Reintentar» en bucle.*
2. Anotar `/fake/stats`, moverse diez minutos por «Mi grupo», «Lista», «Actividad», Inicio y una ficha. *El
   contador de peticiones no sube: con la cuota agotada no se pide nada.*
3. Recomendar un título y marcar «La vi» con la cuota agotada. *Se anota qué dice la app; nada se pierde: tras
   renovar (paso 5) lo ve TV-B.*
4. «Invitar», «Añadir otro aparato mío» y «Unirme» con la cuota agotada. *Lo explican y solo ofrecen «Volver».*
5. Renovar. *En la siguiente consulta (o al reabrir «Mi grupo») sube lo pendiente y todo vuelve a la normalidad
   sin tocar nada.*

## Condiciones con las que sale esta versión

- **«Solo en este aparato» sin conectar.** `GroupSensitive` marca el código de aparato y las confirmaciones de
  traspasar, quitar y borrar, pero no está unido al servicio de control (`TvOnlyPrompts`) hasta que entre esa
  rama. Hasta entonces, un mando por la red podría pulsar en esas pantallas. El PIN parental «siempre» de la
  sección 8.3 sí está.
- **La página «el móvil mete a la TV» sin conectar.** `GroupJoinPage.current` queda sin adaptador hasta que
  entre la base (`LocalHub.publishOnce`): la TV ofrece solo el teclado.
- **La página de invitación sin publicar.** `docs/invitar/` no se publica hasta que el motor esté aprobado; sin
  `GRUPOS_INVITE_URL` se comparte el código a secas y la sección 5 se salta.

## Lo que este guion no cubre

- La página local «el móvil mete a la TV» (QR en «Unirme con un código» de la TV): no está conectada en esta
  versión; la TV solo ofrece el teclado.
- El bloqueo «solo en este aparato» de las pantallas delicadas (código de aparato, traspasar, quitar, borrar)
  frente al mando por la red: depende del servicio de control y se valida con él.
- «Ver a la vez» y las citas.
