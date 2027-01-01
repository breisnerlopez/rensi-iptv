# Página del móvil: lo que hay que validar con un teléfono de verdad

Las pruebas automáticas (`node --test test/companion_page/` y
`test/services/local_hub/pagina_*`) abren la página contra una TV simulada y
contra la puerta HTTP real en 127.0.0.1, pero **no dibujan nada**: no hay
navegador en la máquina de pruebas. Esto es lo que solo se ve en un teléfono.
Cada paso dice qué hacer y qué tiene que pasar. Hacerlo en Chrome (Android) y,
si hay iPhone en casa, en Safari.

Preparación: la TV con Rensi abierto, Ajustes › Conectar el móvil encendido,
un vídeo 4K disponible y el teléfono en la misma wifi.

## 1. Entrar
1. Escanear el QR a 3 m con la cámara → se abre la página y, sin tocar nada,
   aparece «Conectado a …» en menos de 3 s. La barra de direcciones NO enseña
   nada detrás de `#`.
2. En la TV aparece el aviso de móvil conectado con el nombre del teléfono
   («Móvil Android» o «iPhone»).
3. Cerrar la pestaña, abrir otra vez la misma dirección (sin escanear) → entra
   sola en menos de 3 s.
4. En un segundo teléfono, abrir la dirección a mano y escribir las 6 cifras →
   entra. Con un código equivocado: «Ese código no es…» y el campo en rojo.

## 2. Escribir y buscar
5. En la TV, abrir Buscar. En el móvil se abre sola la pestaña Escribir con
   «Escribiendo en «Buscar» de la TV». Teclear deprisa una palabra: en la TV
   aparece letra a letra, sin letras cambiadas de orden.
6. Usar el dictado del teclado del teléfono (micrófono del teclado) → el texto
   dictado llega a la TV.
7. Pestaña Buscar: escribir un título → resultados con carátula en menos de
   2 s. Tocar uno → «Ver en la TV» → el vídeo arranca. Contar: del QR a la
   película, 20 s y 4 toques como mucho.
8. Buscar una serie → «Elegir episodio» → temporadas y episodios → ver uno.

## 3. Manejar lo que se ve
9. Con el vídeo en marcha aparece abajo «En la TV» con el título. Pausa desde
   la barra: el vídeo se para en menos de medio segundo.
10. Abrir los controles: arrastrar la barra a la mitad y soltar → la TV salta
    ahí una sola vez. ±10 s funcionan. «Siguiente episodio» solo sale si hay.
11. Audio y Subtítulos: los nombres son legibles («Español · 5.1», no «spa»).
    Cambiar uno → cambia en la TV.
12. «Detener» pregunta antes; al confirmar, la TV cierra el vídeo.
13. Pestaña Mando: flechas, OK, Atrás y Menú mueven el foco de la TV; mantener
    pulsada una flecha la repite; «Atrás» con vídeo dice que no saca del vídeo.

## 4. Caídas (ningún botón muerto)
14. Bloquear el teléfono 30 minutos con un vídeo en marcha. Desbloquear y
    pulsar Pausa enseguida → o pausa, o dice «Reconectando…» y pausa al
    segundo intento en menos de 2 s. Nunca un botón que no hace nada.
15. Apagar la TV (o dormirla) con la página abierta → en 5 s «Reconectando…» y
    a los 10 s «No encuentro la TV…» con [Reintentar]. Encenderla → vuelve
    sola sin tocar.
16. Pasar el teléfono a datos móviles → «El móvil no está en la wifi» o «No
    encuentro la TV…». Volver a la wifi → vuelve sola.
17. En la TV, «Olvidar este móvil» → el móvil enseña «Vuelve a escanear» en
    1 s y ya no maneja nada.
18. Apagar el interruptor en la TV → «Está apagado en la TV». Encenderlo →
    vuelve sola (si el pase sigue) o pide escanear.
19. Actualizar Rensi en la TV con la página abierta → al volver, «Rensi se
    actualizó en la TV» y [Recargar] deja la página nueva funcionando.
20. TV recién despertada: abrir la página guardada → entra o lo dice en 5 s.

## 5. Visita y claves
21. En la TV, mostrar el QR de visita y escanear con otro teléfono → chapa
    «Visita», sin pestaña Mando, sin «Seguir viendo»; puede buscar, ver y
    pausar. En la TV no aparece su historial.
22. En la TV, abrir el campo de la clave del asistente. En el móvil: aviso
    «Lo que pegues aquí viaja sin cifrar…», pegar una clave de prueba →
    «Confirma en la TV» → OK con el mando → la clave queda en el campo. Repetir
    diciendo que no en la TV → «En la TV han dicho que no».

## 6. Accesibilidad (lo que no se puede automatizar aquí)
23. Letra del teléfono al máximo (Android: Ajustes › Accesibilidad › Tamaño
    de fuente y, en Chrome, Accesibilidad › Ajuste de texto al 200 %; iPhone:
    Ajustes › Safari › Zoom de página 200 %). Recorrer las tres pestañas, los
    controles del vídeo, una hoja de audio y la pantalla del código: nada se
    sale por la derecha (no hay desplazamiento horizontal), ningún texto
    cortado, la cruceta entera a la vista.
24. Lo mismo en **alemán** y **ruso** (menú ⋯ › Idioma): los rótulos largos se
    parten en dos líneas, no se cortan.
25. **Árabe**: todo va de derecha a izquierda, pero la cruceta NO se invierte
    (izquierda sigue a la izquierda), y el código de 6 cifras y los tiempos se
    leen de izquierda a derecha.
26. TalkBack (Android) y VoiceOver (iPhone), sin mirar: conectar con el
    código, escribir, buscar, «Ver en la TV», pausar. Cada botón dice su
    nombre; al abrir una hoja se lee su título; «Ya está en la TV», «La TV no
    responde» y «Reconectando…» se anuncian solos.
27. Con una mano, pulgar, teléfono de 6,5": pestañas, pausa y cruceta se
    alcanzan sin recolocar la mano.
28. Teléfono en horizontal: los controles del vídeo se pueden desplazar y el
    botón de cerrar sigue a la vista.

## 7. Red (con un portátil capturando, opcional)
29. Con las herramientas del navegador (pestaña Red): la página no pide nada
    fuera de la dirección de la TV salvo `image.tmdb.org`; en Almacenamiento
    solo hay `rensi.idioma` y `rensi.pase = 1`; ninguna respuesta lleva la
    dirección ni la cuenta del proveedor.
