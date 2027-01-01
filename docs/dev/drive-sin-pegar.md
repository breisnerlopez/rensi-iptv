# Vincular Google Drive sin copiar ni pegar

Estado: código, página y pruebas contra un Google simulado. **Nada se ha probado
contra el Google real con el proyecto de Rensi**: lo marcado «[sin probar]» pide
un ensayo con los datos del dueño antes de darlo por bueno (ver «Ensayo real»).

## Qué ve la persona

1. En la TV: «Vídeos de Google Drive → Vincular con el teléfono». Sale un
   **código corto**, un **QR** y el estado («Esperando…», con cuenta atrás).
2. Escanea el QR. Se abre nuestra página (`…/vincular/`), que ya trae el código.
3. Toca «Conectar la tele»: se abre la página de Google **con el código ya
   puesto**; elige su cuenta y acepta. La TV pasa sola a «Vinculada».
4. Vuelve a nuestra página y toca «Elegir mis vídeos»: sale el selector de
   Google (Picker), marca sus vídeos (varios a la vez) y pulsa «Seleccionar».
5. La TV, que sigue mirando, enseña «N vídeos encontrados». «Listo».

No se teclea ni se pega nada, ni en la TV ni en el teléfono. El teléfono puede
estar con datos móviles: no hace falta la misma wifi.

## Diseño elegido

Dos piezas de Google, unidas solo por el **proyecto de Google Cloud**:

| Pieza | Dónde corre | Cliente OAuth | Qué obtiene |
|---|---|---|---|
| Flujo de dispositivo | TV | «TVs y dispositivos de entrada limitada» (el que ya usa la copia) | Token de renovación duradero, permiso `drive.file`. No sale de la TV |
| Selector (Picker) | Página estática HTTPS | «Aplicación web» (nuevo) | Token de acceso de ~1 h, en memoria del navegador, `drive.file`. Solo sirve para abrir el selector |

Lo que la persona marca en el selector queda concedido **a la app** (el
proyecto), no al cliente que abrió el selector. Por eso el token de la TV, de
otro cliente del mismo proyecto, ve esos archivos. **[sin probar]** — es el
punto del que depende todo; ver «Ensayo real».

**Página estática, sin backend.** La página no recibe ni guarda nada: no hay
servidor nuestro. La TV y la página no se hablan; las dos hablan con Google.

### Por qué así

- El flujo de dispositivo es el único de Google pensado para una TV y no
  necesita redirecciones (lo que hoy obliga a copiar y pegar la dirección
  `127.0.0.1`).
- El flujo de dispositivo **sí admite `drive.file`** (lista cerrada de Google:
  `email`, `openid`, `profile`, `drive.appdata`, `drive.file`, `youtube`,
  `youtube.readonly`). No admite `drive.readonly` ni `drive`.
  <https://developers.google.com/identity/protocols/oauth2/limited-input-device#allowedscopes>
  (El comentario de `drive_endpoints.dart` anota que, contra el servicio real,
  el cliente de TV rechazó `drive.appdata`; `drive.file` es el que se usa.)
- `drive.file` es permiso **no sensible**: sin pantalla de «app no verificada»,
  sin tope de 100 cuentas, sin revisión de seguridad.
  <https://developers.google.com/workspace/drive/api/guides/api-specific-auth>
- El selector solo existe en dos formas: la de web (biblioteca JavaScript, en una
  página nuestra) y la de escritorio/móvil (`trigger_onepick`, que exige
  redirección a `127.0.0.1`: el copiar y pegar de hoy). Una TV no puede abrir
  ninguna de las dos; por eso hace falta la página.
  <https://developers.google.com/workspace/drive/picker/guides/overview>

### El código ya viene puesto (comprobado)

Google no documenta un `verification_url_complete`, pero su página acepta el
código en la dirección: `https://www.google.com/device?user_code=XXXX-XXXX`
redirige a `accounts.google.com/o/oauth2/device/usercode?user_code=…` y la
página llega con `data-is-prefill="true" data-prefill-code="XXXX-XXXX"` y el
campo relleno. Comprobado el 01-01-2027 con `curl`, sin iniciar sesión y con un
código inventado. Al no estar documentado puede cambiar: por eso la TV y la
página **siempre muestran también el código**, para teclearlo si un día Google
deja de rellenarlo (8 letras, en el teléfono).

La misma mejora se aplica a la pantalla de la copia de seguridad: su QR lleva
ahora el código.

## El límite real de `drive.file` con carpetas

- `drive.file` da acceso **archivo a archivo**: a lo que la app crea y a lo que
  la persona abre o marca para la app.
- Si en el selector se marca una **carpeta**, la app recibe **la carpeta, no lo
  que hay dentro**: listar sus hijos devuelve vacío (salvo archivos que ya
  estuvieran concedidos uno a uno). Google no documenta lo contrario, su guía
  de permisos habla solo de acceso «por archivo», y todos los informes públicos
  recientes lo confirman (Uppy, nov. 2026:
  <https://github.com/transloadit/uppy/pull/6385>; foro de Google AI:
  <https://discuss.ai.google.dev/t/200194>).
- Los vídeos que se suban **después** a esa carpeta tampoco aparecen: hay que
  volver a la página y marcarlos.
- Leer carpetas enteras exige `drive.readonly` (o `drive`), que es permiso
  **restringido** y **no está permitido en el flujo de dispositivo**.

Por eso la página **no deja marcar carpetas**: se entra en ellas y se marcan
los vídeos (selección múltiple; en el selector, dentro de una carpeta, se pueden
marcar varios de una vez). Es menos cómodo con cientos de archivos: ese es el
coste del camino sin avisos ni revisión.

**Carpetas enteras** siguen disponibles por el camino antiguo («Otras formas de
conectar» → lectura de todo el Drive, con el aviso de «app no verificada» y el
tope de 100 cuentas) y por los **enlaces de carpeta compartida** (clave de API),
que no cambian.

## Qué viaja por el QR y la dirección

`https://<sitio>/vincular/#c=XXXX-XXXX&l=es`

- `c`: el **código de usuario** del flujo de dispositivo. Es lo mismo que la TV
  enseña en grande; no es un token. Caduca a los 30 min (lo fija Google) y se
  gasta al aceptarlo. Por sí solo no da acceso a nada: quien lo tenga solo
  podría vincular la TV a **su propia** cuenta, igual que quien mira la pantalla.
- `l`: idioma de la app (dos letras).
- Van en el **fragmento** (`#`): no llegan al servidor de la página ni a sus
  registros. La página borra el fragmento de la barra en cuanto lo lee.
- **Nunca** viajan: `device_code`, tokens de acceso o de renovación, secreto del
  cliente, cuenta, ni nombres de archivos.

Sin `c` la página solo ofrece «Elegir mis vídeos»: es lo que usa la TV ya
vinculada para «Elegir más vídeos».

### Suplantación con el código (phishing) y marcos

El flujo de dispositivo tiene un abuso conocido: un atacante pide un código,
manda a la víctima un enlace y, si esta acepta, el atacante queda vinculado a la
cuenta de la víctima. Nuestra página, al estar en el dominio del proyecto,
haría el enlace más creíble. Medidas:

- La página enseña el código **en grande** y, entre el código y el botón, el
  aviso «Continúa solo si este código es el que ves ahora mismo en tu tele. Si
  el enlace te llegó por un mensaje o no estás delante de tu tele, cierra esta
  página.» (10 idiomas).
- El daño posible es acotado pero no nulo: el permiso es `drive.file`, que
  recién concedido alcanza a los archivos que **creó la propia app** en esa
  cuenta —las copias de seguridad de Rensi y el archivo de sincronización, si
  la víctima los usa— y a lo que ya hubiera marcado antes para Rensi. No alcanza
  al resto del Drive: para eso la víctima tendría además que marcar archivos en
  el selector. Una copia con contraseña va cifrada; la que se sube sin
  contraseña no lleva credenciales ni sesiones.
- **Límite:** no se puede impedir del todo; es inherente al flujo de
  dispositivo de Google (su página acepta el código en la dirección con o sin
  la nuestra).
- **Marcos:** GitHub Pages no deja mandar cabeceras, y `frame-ancestors` no
  vale dentro de `<meta>`. La página se defiende por código: si se ve dentro de
  un marco, se oculta, intenta salir de él y no hace nada más. **Límite:** un
  marco con `sandbox` puede impedir la salida; en ese caso queda en blanco. Con
  un alojamiento propio se añadiría `Content-Security-Policy: frame-ancestors
  'none'`.

### Por dónde entra cada uno

- TV, sin carpetas enteras elegidas antes → código y QR (lo nuevo).
- **Quien ya tenía carpetas enteras** (lectura de todo el Drive) y reconecta →
  el camino anterior: el código solo da `drive.file` y con él no se abren.
  Si aun así acaba con el permiso de «solo lo elegido» (eligió «Elegir vídeos
  en Google» en el camino anterior, o la compilación no trae cliente de
  escritorio), la biblioteca guarda «lo elegido» **junto a** sus carpetas: los
  vídeos marcados aparecen, las carpetas se recuerdan y la pantalla dice cuáles
  no se pueden abrir («Con el permiso actual no se pueden abrir: …») con la
  salida al lado: «Dar lectura de todo mi Drive» o, si la compilación no puede
  pedirla, «Elegir más en Google» y la explicación de que esa versión no lee
  carpetas enteras. Al dar lectura completa, las carpetas vuelven solas.
- «Dar lectura de todo el Drive» → siempre el camino anterior.
- Móvil → su navegador (ya vuelve solo), salvo que no haya cliente de escritorio.
- Permiso de «solo lo elegido» ya existente (del código o del camino anterior) →
  la pantalla abre ya vinculada, para elegir más, sin pedir otro código.

### La tele comprueba la página

Al abrir la pantalla, la TV pide a la página su `index` y su `config.js` (dos
GET sin datos ni credenciales) para saber si está publicada **y configurada**
(`clientId` relleno). Si no, el QR va directo a Google. Está dicho en las dos
políticas de privacidad (apartado de GitHub).

## Pantalla de consentimiento: verificación y modo «Prueba»

- **En «Prueba»** (Testing): solo pueden aceptar las cuentas apuntadas como
  usuarios de prueba (máx. 100) y **los permisos caducan a los 7 días** (la
  excepción es solo para nombre/correo/perfil; `drive.file` no entra). **Sí
  afecta al dueño**: su TV se desvincularía cada semana y pediría reconectar.
  Hay que pasar a «En producción».
  <https://support.google.com/cloud/answer/15549945>
- **«En producción» sin verificar**: con solo `drive.file` (no sensible) no hay
  aviso ni tope de cuentas; los permisos no caducan. El tope de 100 cuentas y el
  aviso solo saltan al pedir permisos sensibles o restringidos sin aprobar: hoy,
  el camino antiguo de «lectura de todo el Drive» (`drive.readonly`). Eso sigue
  igual que está.
- **Verificación de marca** (opcional): sirve para que Google enseñe el nombre
  y el logotipo. Pide página principal, política de privacidad enlazable y
  dominio autorizado. La política ya está publicada (`privacy.html`) y la página
  nueva trae la suya (`vincular/privacidad.html`).

## Riesgos y lo que no está probado

1. **[sin probar] Que lo marcado en la página lo vea el token de la TV.**
   Indicios a favor: el selector identifica la app por el número de proyecto
   (`setAppId`), y Google retira el acceso de golpe para todos los clientes del
   proyecto (lo hace hoy `revokeEverywhere`). No hay frase literal de Google.
   Si fallara, ver «Alternativas».
2. **[sin probar] Misma cuenta.** Si en la página se elige con otra cuenta que
   la aceptada para la TV, la TV no ve nada. La página lo avisa y la TV, si tras
   elegir sigue en 0 vídeos, lo sugiere. La TV enseña qué cuenta quedó vinculada.
3. **[sin probar] Ventana de Google y selector en Chrome de Android y Safari de
   iPhone** (ventanas emergentes, cookies de terceros). El botón abre Google
   dentro del toque del usuario para que el navegador no bloquee la ventana.
4. La **clave de API** de la página es visible para cualquiera que la abra (es
   así por naturaleza): se limita a nuestro sitio y a la API del selector.
5. El relleno del código en `google.com/device` no está documentado (hay reserva:
   el código siempre se ve).
6. **[sin probar] La política de contenido (CSP) de la página** contra las
   bibliotecas reales de Google. Está escrita con los orígenes que Google
   documenta; si bloqueara algo, el selector no abriría (paso 5 del guion).

### Ensayo real (15 min, con los valores del dueño; lo hace el coordinador)

Decide si el diseño sin backend vale. Google no dice literalmente que lo
marcado con un cliente lo vea otro cliente del mismo proyecto; lo que sí dice es
que `drive.file` se concede **por app** y que el selector identifica la app por
el **número de proyecto** (`setAppId`). Apuntar ✔/✘ y los segundos.

Preparación (antes del cronómetro): página publicada con `config.js` relleno;
app compilada con `DRIVE_LINK_PAGE_URL`; consentimiento **«En producción»**
(Google Auth Platform → Público); una cuenta A con vídeos propios, alguno en una
unidad compartida y alguno en «Compartido conmigo»; una cuenta B.

1. **Vincular** (cuenta A). QR → «Conectar la tele» → Google con el código
   puesto → aceptar. ¿«Tele vinculada»? ¿Segundos desde aceptar?
2. **Dos vídeos.** «Elegir mis vídeos» → marcar 2 de «Mi unidad». ¿La tele pasa a
   «Vídeos encontrados: 2»? **¿En cuántos segundos?** (esperado ≤ 10). **Si se
   queda en 0 a los 60 s con la misma cuenta, el diseño sin backend NO vale.**
3. **Unidad compartida.** Pestaña de unidades compartidas → marcar 1. ¿Sube a 3?
4. **Compartido conmigo.** Marcar 1 archivo que otra persona compartió con A.
   ¿Sube a 4? (Si el selector no lo enseña o la tele no lo ve, apuntarlo: es un
   límite a documentar, no un bloqueo.)
5. **Reproducir.** «Listo» → abrir uno de «Mi unidad» y el de la unidad
   compartida: ¿arrancan (descarga `alt=media` con el token de la TV)?
6. **CSP en Chrome de Android.** Con el teléfono por USB, `chrome://inspect` →
   consola de la página durante los pasos 1-2: ¿algún «Refused to … Content
   Security Policy»? Copiar la línea.
7. **Safari de iPhone.** Repetir 1-2. ¿Se abre la ventana de Google al tocar
   «Elegir mis vídeos»? ¿Sale el selector? (Consola: Mac → Safari → Desarrollo.)
8. **Cuentas distintas.** «Vincular otra cuenta» → aceptar con B. En la página
   elegir con A. ¿La tele sigue en «Aún no has elegido ningún vídeo» y enseña la
   pista de la misma cuenta? (Debe ser 0.)
9. **Restaurar en otra tele.** Copia con contraseña en la tele 1 (vinculada con
   A y 2+ vídeos) → restaurar en la tele 2 → «Reconectar» → aceptar con A.
   ¿Aparecen los vídeos **sin volver a marcarlos**?
10. **Al día siguiente.** Abrir la app y reproducir: ¿sigue vinculada (renovación
    con el cliente de TV)? **A los 8 días** otra vez: si pide reconectar, el
    consentimiento seguía en «Prueba».

Si 2 falla: ver «Alternativas» (backend mínimo). Si 6 o 7 fallan por CSP:
ampliar la cabecera `Content-Security-Policy` de `index.html` con el origen que
nombre el error y repetir.

## Alternativas si algo no es posible

- **Si el token de la TV no ve lo elegido en la página** (riesgo 1): hace falta
  un backend mínimo. La página pediría permiso con el flujo web normal y un
  servidor canjearía el código por el token de renovación (necesita el secreto
  del cliente web, que no puede vivir en una página) y se lo entregaría a la TV,
  emparejadas por un código de un solo uso y cifrado de extremo a extremo para
  que el servidor no pueda leer el token. El dueño ofreció su servidor. No está
  hecho: es otro encargo.
- **Si se quieren carpetas enteras sin el camino antiguo**: mismo backend +
  `drive.readonly` → permiso restringido: verificación de Google con evaluación
  de seguridad anual, o aviso de «app no verificada» y tope de 100 cuentas.
- **Sin página publicada o sin `DRIVE_LINK_PAGE_URL`**: la opción no aparece y
  todo queda como hoy.

## Estados de la pantalla

| Situación | Qué se ve | Qué puede hacer la persona |
|---|---|---|
| Pidiendo el código | «Pidiendo un código a Google…» | ATRÁS |
| Esperando | Pasos 1-2-3, código grande, QR, «caduca en mm:ss» | Cancelar · Generar otro código · Otras formas de conectar |
| Sin red al pedir el código | «Sin conexión con Google. Revisa la red.» | Generar otro código · Cancelar |
| Sin red mientras espera | El código sigue en pantalla + «Sin conexión a internet. Rensi lo sigue intentando sola.» Se quita solo al volver la red | Lo mismo que esperando |
| Google pide ir más despacio (`slow_down`) | Nada: se alarga 5 s la espera entre sondeos | — |
| Código caducado (30 min) | «El código caducó. Pide otro.» | Generar otro código · Cancelar |
| Permiso denegado | «No se dio permiso en Google.» | Generar otro código · Cancelar |
| Aceptó sin la casilla de Drive | Mensaje de permiso incompleto | Generar otro código · Cancelar |
| Demasiados códigos pedidos | Mensaje de límite de Google | Generar otro código · Cancelar |
| Página del selector no disponible (sin publicar, caída) | El QR va derecho a Google con el código puesto; aviso «La página para elegir los vídeos no responde ahora…»; sin paso 3 | Conecta la cuenta igual; elige los vídeos más tarde |
| Vinculada | «Tele vinculada», la cuenta, «Vídeos encontrados: N» o «Aún no has elegido ningún vídeo», QR para elegir (sin código) | Listo · Vincular otra cuenta |
| Vinculada, página no disponible | Aviso y sin QR | Reintentar · Listo |
| Vinculada, sin red | Conserva el último número + aviso de sin conexión; reintenta sola | Listo |
| Cuenta equivocada (0 vídeos tras elegir) | La cuenta vinculada a la vista + «¿No aparecen? Elige en el teléfono con la misma cuenta de Google.» | Vincular otra cuenta |
| Permiso retirado en Google mientras se elige | Mensaje de reconectar | Generar otro código |
| Tele y teléfono en redes distintas | Funciona igual: nada pasa por la red local. El paso 1 lo dice («Sirve cualquier conexión…») | — |

ATRÁS cancela siempre: deja de sondear en el acto. Si la tele ya estaba
vinculada, ATRÁS vale como «Listo».

El recuento de vídeos se pide cada 4 s y, mientras no cambie, cada vez más
despacio (×1,5) hasta una vez cada 30 s; cualquier cambio lo devuelve a 4 s.

**Qué no puede saber la tele:** si el teléfono llegó a abrir la página, ni con
qué cuenta se eligió allí. Por eso la comprobación de la página la hace la tele
por su cuenta (una petición a la propia página; solo una respuesta de error la
da por caída) y por eso la pista de «misma cuenta» sale cuando hay 0 vídeos.

## Accesibilidad

- **Foco:** al abrir, en «Cancelar» (TV) o «Abrir en este teléfono» (móvil);
  al vincular, en «Listo»; en un error, en «Generar otro código». Todo se
  alcanza con el mando; no hay ningún campo de texto.
- **Lector de pantalla:** el código se lee letra a letra; el QR tiene
  descripción; la cuenta atrás, el aviso de red y el recuento son regiones
  vivas (se anuncian al cambiar).
- **A tres metros:** código a 44 pt, pasos en el cuerpo grande, QR de 260.
- **Derecha a izquierda:** en árabe el QR pasa a la izquierda; el código
  siempre se escribe de izquierda a derecha (también en la página).
- **Página:** botones de 52 px de alto, `lang`/`dir` según idioma, estados con
  `role="status"`, contraste alto, sin animaciones.

## Copia y restauración

| Dato | ¿Viaja en la copia? |
|---|---|
| Permiso de Google (`drive.tokens.*`, incluido el de vídeos vinculado por código) | **No, en ninguna.** Es de cada aparato |
| Nombre de la cuenta (`drive_account_label`) | Sí, en la copia con contraseña: sirve para ofrecer «Reconectar» |
| Qué se eligió (`drive_folders`; aquí, «lo elegido en Google») | Sí, igual |
| Dirección de la página e identificadores | No: van en la compilación |

Tras restaurar en otra tele sale «Reconectar»: es un código y un QR nuevos. Al
aceptar con la **misma cuenta**, los vídeos que ya estaban elegidos aparecen sin
volver a marcarlos (el permiso sobre esos archivos lo guarda Google, por cuenta
y proyecto) **[sin probar contra Google real]**.

Un permiso guardado por una versión anterior (sin la marca `device`) se sigue
renovando con su cliente de siempre.

## Guion de validación en la TV

Requisitos: página publicada, app compilada con `DRIVE_LINK_PAGE_URL`, un
teléfono Android y, si se puede, un iPhone. Apuntar en cada paso ✔/✘.

1. **Entrada.** Ajustes → Google Drive → vídeos → conectar. Sale «Vincular
   Google Drive» con pasos, código, QR y cuenta atrás. El foco está en
   «Cancelar». No hay ningún campo para escribir.
2. **Mando.** Derecha/izquierda recorren Cancelar → Generar otro código →
   Otras formas de conectar. OK en «Generar otro código» cambia el código y el QR.
3. **Redes distintas.** Quitar la wifi del teléfono (datos móviles). Escanear el
   QR: la página abre, en el idioma de la tele, con el mismo código que la tele.
4. **Sin teclear.** «Conectar la tele» abre Google **con el código ya puesto**.
   Elegir cuenta y aceptar. En ≤10 s la tele dice «Tele vinculada» y enseña la
   cuenta correcta.
5. **Elegir.** Volver a la página → «Elegir mis vídeos» → misma cuenta → entrar
   en una carpeta, marcar 2 vídeos y un subtítulo → «Seleccionar». La página
   dice «Archivos compartidos con Rensi: 3»; la tele, en ≤10 s, «Vídeos
   encontrados: 2». **(Decide el riesgo principal.)**
6. **Carpetas.** En el selector, una carpeta no se puede marcar; sí abrir.
7. **Listo.** OK en «Listo»: la biblioteca enseña los 2 vídeos. Reproducir uno
   10 s, con su subtítulo.
8. **Elegir más.** En la biblioteca, «Elegir más en Google»: sale la pantalla
   ya vinculada, con QR sin código. Elegir 1 vídeo más: el número sube.
9. **ATRÁS.** Pedir un código y pulsar ATRÁS: vuelve a la pantalla anterior.
   Aceptar después ese código en Google no vincula nada.
10. **Denegado.** Pedir código, en Google pulsar «Cancelar»: la tele dice «No
    se dio permiso en Google.»; OK da otro código.
11. **Sin red.** Con el código en pantalla, desconectar la tele de la red 20 s:
    sale el aviso de sin conexión y se quita solo al volver. Aceptar: vincula.
12. **Caducado.** Dejar un código 30 min: «El código caducó. Pide otro.»
13. **Cuenta equivocada.** Vincular con la cuenta A y elegir en la página con la
    B: la tele sigue en «Aún no has elegido ningún vídeo» y enseña la pista de
    la misma cuenta. «Vincular otra cuenta» da un código nuevo.
14. **Reinicio.** Cerrar la app y abrirla al día siguiente: sigue vinculada y
    reproduce (renovación del permiso con el cliente de TV).
15. **Una semana.** Repetir el paso 14 a los 8 días: si pidiera reconectar, el
    proyecto sigue en «Prueba».
16. **Restaurar.** Copia con contraseña en la tele A, restaurar en la B: sale
    «Reconectar»; tras vincular con la misma cuenta aparecen los vídeos sin
    volver a elegirlos.
17. **Idiomas.** Poner la app en árabe: QR a la izquierda, página de derecha a
    izquierda. Probar otro idioma más.
18. **Lector de pantalla.** Con TalkBack en la tele: lee los pasos, el código
    letra a letra y anuncia «Tele vinculada».
19. **iPhone.** Repetir 3-5 en Safari. Si «Elegir mis vídeos» no abre la ventana
    de Google, apuntar el mensaje que sale.
20. **Reserva.** «Otras formas de conectar» lleva al camino anterior, que sigue
    funcionando. Compilada sin `DRIVE_LINK_PAGE_URL`, la pantalla nueva no existe.
21. **Copia de seguridad.** Ajustes → copia en Drive → conectar: el QR abre
    Google con el código ya puesto.

22. **Carpetas enteras.** En una tele que ya leía carpetas enteras, retirar el
    permiso en Google y pulsar «Reconectar»: debe salir el camino anterior (no
    el código) y, al terminar, las carpetas siguen ahí.
23. **Aviso.** En la página, entre el código y «Conectar la tele», se lee el
    aviso de comprobar el código en la tele.

Los pasos 4-5, 13, 14-16 y 19 coinciden con el «Ensayo real»: si ya se hizo,
basta apuntar su resultado.

## Qué hay en el repo

- App: `lib/screens/drive/drive_pair_screen.dart` (pantalla),
  `DriveAuth.requestDeviceCode/waitForDevice(grant:)` (el flujo de dispositivo
  sirve ahora a los dos permisos), `DriveTokens.viaDevice` (con qué cliente
  renovar), `DriveConfig.linkPage` + `DrivePairLink` (dirección del QR).
- Página: `docs/vincular/` (`index.html`, `app.js`, `textos.js`, `config.js`,
  `logica.js`, `privacidad.html`, `estilo.css`). Sin dependencias salvo las dos bibliotecas de
  Google (`accounts.google.com/gsi/client`, `apis.google.com/js/api.js`).
- Pruebas: `test/services/drive/drive_pair_test.dart` (servicio),
  `test/screens/drive/drive_screens_test.dart`, grupo «vincular con código y
  QR, sin pegar» (pantalla, mando, estados, idiomas, restauración),
  `docs/vincular/prueba/*.test.mjs` (`node --test docs/vincular/prueba/`; la
  suite las corre desde `test/services/drive/drive_pair_page_test.dart`).
- Google simulado: `tool/fake_drive/fake_google_drive.dart` (dispositivo
  pendiente / lento / denegado / caducado; selector con archivos y carpetas).

## Configuración

| Valor | Dónde va | ¿Secreto? |
|---|---|---|
| ID y secreto del cliente de TV | Ya están: `--dart-define=GOOGLE_OAUTH_TV_CLIENT_ID=…` y `…_SECRET=…`, en el entorno privado de compilación. **Nunca en el repo** | El secreto sí |
| Dirección de la página | `--dart-define=DRIVE_LINK_PAGE_URL=https://<sitio>/vincular/`. Vacía → la opción no aparece | No |
| ID del cliente web | `config.js` de la página publicada (`clientId`) | No |
| Clave de API del selector | `config.js` de la página publicada (`apiKey`) | No, pero restringida; en el repo de código va vacía para no disparar los avisos de claves de GitHub |
| Número de proyecto | `config.js` de la página publicada (`appId`) | No |

`docs/vincular/config.js` se guarda en el repo **con los valores vacíos**; se
rellenan al publicar (rama `gh-pages`). Con valores vacíos la página dice «aún
no está configurada» y no carga nada de Google.

## Pasos del dueño en Google Cloud (solo él puede hacerlos)

Consola: <https://console.cloud.google.com/>. Arriba, en el selector de
proyectos, elegir **el mismo proyecto** donde ya está el cliente «TVs y
dispositivos de entrada limitada» de Rensi. Si se hace en otro proyecto, no
funciona.

1. **Habilitar el selector.** Menú → «APIs y servicios» → «Biblioteca» → buscar
   `Google Picker API` → «Habilitar». (La «Google Drive API» ya debe figurar
   como habilitada; si no, habilitarla igual.)
2. **Crear el cliente web.** Menú → «Google Auth Platform» → «Clientes» →
   «Crear cliente».
   - Tipo de aplicación: `Aplicación web`
   - Nombre: `Rensi vincular (web)`
   - Orígenes autorizados de JavaScript → «Agregar URI»:
     `https://breisnerlopez.github.io` (sin barra final y sin ruta)
   - URIs de redireccionamiento autorizados: **dejar vacío**
   - «Crear». Copiar el **ID de cliente** (acaba en
     `.apps.googleusercontent.com`). El «secreto» que aparece **no se usa ni se
     entrega**.
3. **Crear la clave del selector.** Menú → «APIs y servicios» → «Credenciales» →
   «Crear credenciales» → «Clave de API».
   - Nombre: `Rensi selector web`
   - Restricciones de aplicación: `Sitios web`, y añadir estas dos:
     `https://breisnerlopez.github.io/rensi-iptv/*` y `https://docs.google.com/*`
     (la segunda la pide Google; sin ella el selector dice «clave no válida»)
   - Restricciones de API: `Restringir clave` → marcar solo `Google Picker API`
   - «Guardar». Copiar la clave.
4. **Comprobar el permiso.** «Google Auth Platform» → «Acceso a los datos»: debe
   figurar `https://www.googleapis.com/auth/drive.file` (en «permisos no
   sensibles»). Si no está: «Agregar o quitar permisos» → marcarlo →
   «Actualizar» → «Guardar». No añadir ninguno más.
5. **Datos de la marca.** «Google Auth Platform» → «Información de la marca»:
   - Nombre de la aplicación: `Rensi IPTV`
   - Correo electrónico de asistencia del usuario: el suyo
   - Página principal de la aplicación: `https://breisnerlopez.github.io/rensi-iptv/`
   - Vínculo a la Política de Privacidad de la aplicación:
     `https://breisnerlopez.github.io/rensi-iptv/privacy.html`
   - Dominios autorizados: `breisnerlopez.github.io`
   - «Guardar».
6. **Salir del modo de prueba.** «Google Auth Platform» → «Público». Si «Estado
   de publicación» dice `Prueba`: «Publicar aplicación» → «Confirmar». Debe
   quedar `En producción`. (Tipo de usuario: `Externo`.) No hace falta pulsar
   «Enviar para verificación».
7. **Apuntar el número de proyecto.** Menú → «Descripción general de Cloud» →
   «Panel» → tarjeta «Información del proyecto» → **Número del proyecto** (solo
   cifras; no es el «ID del proyecto»).
8. **Entregar tres valores** (ninguno es secreto, pero mejor por el canal de
   siempre):
   - ID de cliente web (paso 2)
   - Clave de API del selector (paso 3)
   - Número del proyecto (paso 7)

   Y confirmar dos cosas: que el estado quedó «En producción» y que el cliente
   de TV de siempre sigue en ese mismo proyecto.
9. **Dar el visto bueno a publicar** la carpeta `vincular/` en GitHub Pages
   (rama `gh-pages`, junto a `index.html` y `privacy.html`).

## Publicar (lo hace el coordinador tras la revisión)

1. En la rama `gh-pages`: copiar `docs/vincular/*` (sin `prueba/`) a `vincular/`.
2. Rellenar `vincular/config.js` con los tres valores del paso 8.
3. Regenerar `privacy.html` desde `docs/PRIVACIDAD.md` (ya menciona la página)
   y añadirle un enlace a `vincular/privacidad.html`.
4. Empujar `gh-pages`. Abrir `https://breisnerlopez.github.io/rensi-iptv/vincular/`
   en un teléfono: debe salir «Elegir mis vídeos».
5. Compilar la app con
   `--dart-define=DRIVE_LINK_PAGE_URL=https://breisnerlopez.github.io/rensi-iptv/vincular/`
   (en el script de compilación privado, junto a los otros). Para las
   compilaciones de GitHub: crear la **variable** del repositorio
   `DRIVE_LINK_PAGE_URL` con ese valor (Settings → Secrets and variables →
   Actions → Variables); `scripts/ci/opciones_entrega.py` ya la pasa.
6. Hacer el «Ensayo».

## Prueba manual de la página (sin Google real)

`node --test docs/vincular/prueba/` cubre la lógica (lectura del fragmento,
idioma, dirección de Google, filtro de lo elegido, estados). Lo que solo se ve
en un navegador:

1. `cd docs/vincular && python3 -m http.server 8080`; abrir
   `http://localhost:8080/#c=ABCD-EFGH&l=es`.
2. Con `config.js` vacío: aviso «aún no está configurada»; el paso 1 (abrir
   Google con el código) funciona igual; no se carga ningún script de Google.
3. El fragmento desaparece de la barra de direcciones; el código se ve en grande.
4. Cambiar `l=` por cada uno de los 10 idiomas; con `ar` la página va de derecha
   a izquierda.
5. Sin `#c=`: solo aparece «Elegir mis vídeos».
6. Enlace «Privacidad» abre `privacidad.html`.
