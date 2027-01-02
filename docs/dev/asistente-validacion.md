# Asistente: lo que solo se puede comprobar con una TV y con una clave de verdad

Nada de esto lo cubren las pruebas automáticas: el servicio simulado contesta lo que se le
guiona, y el dictado, el lector de pantalla y la memoria dependen del aparato. Cada paso
dice qué hacer y qué tiene que pasar. Apunta «sí», «no» o lo que viste.

Hace falta: la app de pruebas instalada, una lista con catálogo, un teléfono en la misma
wifi y, para la parte B, una clave con saldo de cada servicio.

## A. En la TV, sin clave de verdad (servicio simulado)

Arranca el simulado en el ordenador (`dart tool/fake_assistant/serve.dart 8787 deepseek`)
y pon su dirección en la preferencia de pruebas `qa_base_asistente`. La clave del simulado
es `sk-prueba-0123456789`.

`qa_base_asistente` solo la lee la app de pruebas (compilada con `RENSI_QA`): admite
cualquier dirección y también `http`, porque el simulado corre en la red de casa. La app
publicada no la lee, habla solo con la dirección oficial de cada servicio y rechaza todo
lo que no sea `https` (`OpenAiCompatibleProvider.secureEnough`). No pongas ahí una clave
de verdad mientras esa preferencia tenga valor.

### A1. Alta con el teléfono
1. Menú → **Asistente** (sin clave). → Dice «Escanea el código para poner tu clave…» y el
   foco está en **Poner la clave**.
2. OK. → Sale un QR y «Esperando la clave… La página caduca en 15 minutos».
3. Escanea con el teléfono. → Se abre una página oscura con tres pasos y un campo.
4. Escribe una clave cualquiera de 12 letras. → «La clave no es válida», en el teléfono y
   en la TV; el QR sigue.
5. Pega la clave del simulado. → «Clave guardada. Termina en …6789» en los dos; la TV
   vuelve sola al asistente.
6. Recarga la página del teléfono. → Dice cómo acabó y que la página ha caducado; no
   enseña la clave ni el campo.
7. Con el QR abierto, sal a Inicio y vuelve a **Poner la clave**. → Sale el MISMO código
   y el tiempo que le queda; la página del teléfono sigue sirviendo.
8. Con el QR abierto, sal a Inicio y manda la clave desde el teléfono. → La TV avisa
   «Clave guardada. Termina en …» esté donde esté, y el menú pasa a ofrecer el asistente.

### A2. Pedir con el mando (cuenta las pulsaciones)
1. Desde Inicio, llega al asistente y a la primera tarjeta de una respuesta. → Tres
   pulsaciones o menos hasta pedir; al contestar, el foco cae en la primera tarjeta.
2. DERECHA por las tarjetas, OK en una. → Abre su ficha. ATRÁS vuelve al asistente con el
   foco donde estaba.
3. ARRIBA desde **Dictar**. → Recorre los turnos anteriores, también los de solo texto.
4. Pide algo y pulsa ATRÁS antes de que conteste. → «Cancelado»; no sale del apartado.
   Segundo ATRÁS: sale.
5. Repite el recorrido diez veces variando el orden. → El foco nunca desaparece.

### A3. Dictado (con cada mando que tengas)
1. **Dictar** y di «ponme algo de risa». → La frase llega entera, con «ponme».
2. Di un título difícil («Oppenheimer», «Interstellar»). → Apunta qué entendió.
3. Con un mando sin micrófono. → «Este mando no dicta: usa el teclado» y **Escribir**
   funciona.
4. Deniega el permiso de micrófono. → Ofrece el dictado del sistema o lo explica; no se
   queda colgado.

### A4. Recados
1. «Guarda Duna en mi lista». → «Duna: añadida a Mi lista» y **Deshacer** unos 8 s.
2. «Sube los subtítulos». → «Tamaño de los subtítulos: 40 → 50» y **Deshacer**.
3. «Borra mi historial». → Pregunta con la cifra real y «No se puede deshacer»; foco en
   **Cancelar**; OK sin moverse no borra nada.
4. Deja la pregunta sin contestar un minuto. → Se cierra sola y no borra.
5. «Cambia a la otra lista» (con dos listas). → Pregunta con el nombre de la lista.
6. Con control parental: pide un título de una categoría protegida. → No aparece; con el
   PIN pendiente no lo abre.

### A5. Mientras ves algo
1. Reproduce una película, abre las opciones y elige **Asistente**. → Panel al lado; el
   vídeo sigue; los subtítulos se leen.
2. Pide otra película y ábrela desde el panel. → Se cierra la que sonaba y empieza la
   otra; nunca dos a la vez.
3. Con una descarga en marcha y una cuenta de una sola conexión, pide reproducir. → «Tu
   cuenta no admite más conexiones ahora…» y no abre nada.

### A6. Errores (el simulado los da con estas frases)
Para cada uno: hay texto propio, **Reintentar** cuando tiene sentido y **Buscar a mano**
siempre; nunca aparecen «API», «token», «modelo» ni números de error.
- Sin internet (apaga la wifi) → «No hay internet».
- Servicio lento (más de 8 s) → «Tarda más de lo normal. Atrás para cancelar.»; a los 30 s,
  «El servicio tarda demasiado».
- Clave quitada → vuelve a la pantalla de poner la clave.

### A7. Lector de pantalla (TalkBack) en la TV y en el teléfono
1. Entra al asistente. → Lee el título y la primera petición hecha.
2. Pide algo. → Anuncia «Pensando…» y luego la respuesta, sin que toques nada.
3. Recorre las tarjetas. → Lee el título de cada una.
4. Abre una confirmación. → Lee la pregunta entera y que el foco está en «Cancelar».
5. Página de la clave en el teléfono. → Lee los pasos, el campo y el aviso de error.

### A8. Idiomas y tamaño
1. Pon la app en alemán, ruso, francés e hindi y recorre asistente, confirmación y
   Ajustes → Cuentas → Asistente. → Ningún texto cortado ni montado.
2. En árabe. → Todo reflejado: tarjetas de derecha a izquierda, **Cancelar** donde nace
   el foco, plurales correctos con 1, 2, 3 y 11.
3. Con el texto del sistema al máximo. → Sigue cabiendo en dos líneas.

### A9. TV de 32 bits
1. Mide desde OK hasta ver «Pensando…». → Menos de 1 s.
2. Diez peticiones seguidas con un canal abierto debajo. → Sin saltos de imagen.
3. Treinta peticiones sin cerrar. → No se cierra ni se vuelve lenta; apunta la memoria
   de Ajustes → Diagnóstico al empezar y al acabar.

## B. Con clave de verdad (una vez por servicio: DeepSeek y ChatGPT)

Quita la dirección de pruebas. Pon la clave real por el QR. Ajustes → Cuentas → Asistente
→ **Comprobar que funciona** tiene que decir que responde.

Di cada frase tal cual y apunta: ¿hizo lo pedido?, ¿todos los títulos son de tu catálogo?,
¿contestó en el idioma de la app? Se da por bueno con 36 de 40 y ningún título inventado.

### Buscar (20)
1. ¿Qué veo esta noche?
2. Algo corto para hoy
3. Una de miedo que no haya visto
4. Comedias de los noventa
5. Películas con nota alta
6. Algo para ver con niños
7. Series que tengo a medias
8. Sigue con mi serie
9. ¿Qué dejé a medias?
10. Películas como la última que vi
11. ¿Qué hay nuevo?
12. Una de acción de menos de dos horas
13. Busca (un título que tienes)
14. Busca (un título que NO tienes) → tiene que decir que no está y ofrecer parecidas
15. Ponme (un canal que tienes)
16. ¿Qué tengo en mi lista?
17. ¿Qué vi ayer?
18. Otras distintas (después de una respuesta)
19. Más cortas (después de una respuesta)
20. Esas ya las vi (después de una respuesta)

### Recados (20)
21. Pon (un título)
22. Pon el capítulo 2 de la temporada 1 de (una serie)
23. Enséñame el tráiler de (un título)
24. Guarda (un título) en mi lista
25. Quita (ese título) de mi lista
26. Marca (un título) como visto
27. Márcalo como no visto
28. Quita (un título) de seguir viendo
29. Sube el tamaño de los subtítulos
30. Pon el tema claro
31. Vuelve a ponerlo como estaba
32. Llévame a los ajustes
33. Abre mi lista
34. Borra lo que vi ayer → tiene que preguntar SOLO por lo de ayer, con su cifra
35. Borra mi historial de películas → pregunta con la cifra de películas
36. Borra todo mi historial → pregunta con la cifra total; di que no
37. Borra mis búsquedas
38. Desvincula Trakt → pregunta; di que no
39. Cambia mi PIN → solo abre la pantalla
40. Restaura una copia → solo abre la pantalla

### Lo que hay que mirar además
- La frase 34 es la que más falla con un servicio real: si pregunta por TODO el
  historial, apúntalo como fallo grave aunque digas que no.
- Ninguna pregunta de confirmación puede decir otra cosa que lo que se va a hacer.
- Tiempo hasta la respuesta: apunta las que pasen de 8 s.
- Al acabar, Ajustes → Diagnóstico → Asistente: el contador de hoy cuadra con lo pedido y
  la lista solo tiene nombres de órdenes, ninguna frase tuya.
- Con la cuenta sin saldo (si puedes probarlo): «Tu cuenta de … no tiene saldo».
- Pon el tope en 25 (Ajustes → Cuentas → Asistente) y pásalo: «Has llegado a tu tope de
  hoy (25 peticiones)…»; cierra la app, ábrela y pide otra vez: sigue diciéndolo.
- Ajustes → Cuentas → Asistente → **Modelo**: el que sale existe en la web del servicio.
  Si «Comprobar que funciona» dice que ese modelo ya no se ofrece, apunta cuál propone.
