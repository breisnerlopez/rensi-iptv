# Grupos: guion de validación en aparatos (dos TV y un teléfono)

Lo que los tests de pantalla no pueden decir: cómo se ve a tres metros, cómo responde el mando de verdad, qué
lee TalkBack y qué pasa con una red real. Nada de esto se ha hecho todavía en un aparato.

Se apunta por cada paso: **bien / mal / dudoso**, con foto si es «mal». Un paso «mal» en las secciones 1–6 bloquea
la salida; en 7–9, se anota y se decide.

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

## Lo que este guion no cubre

- La página local «el móvil mete a la TV» (QR en «Unirme con un código» de la TV): no está conectada en esta
  versión; la TV solo ofrece el teclado.
- El bloqueo «solo en este aparato» de las pantallas delicadas (código de aparato, traspasar, quitar, borrar)
  frente al mando por la red: depende del servicio de control y se valida con él.
- «Ver a la vez» y las citas.
