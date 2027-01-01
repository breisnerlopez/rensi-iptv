# Vincular Google Drive sin copiar ni pegar

Estado: código, página y pruebas contra un Google simulado. **Nada se ha probado
contra el Google real con el proyecto de Rensi**: lo marcado «[sin probar]» pide
un ensayo con los datos del dueño antes de darlo por bueno (ver «Ensayo»).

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
punto del que depende todo; ver «Ensayo».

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
  <https://discuss.ai.google.dev/t/remote-agents-attached-google-drive-folders-appear-empty-no-access-to-files-inside/200194>).
- Los vídeos que se suban **después** a esa carpeta tampoco aparecen: hay que
  volver a la página y marcarlos.
- Leer carpetas enteras exige `drive.readonly` (o `drive`), que es permiso
  **restringido** y **no está permitido en el flujo de dispositivo**.

Por eso la página **no deja marcar carpetas**: se entra en ellas y se marcan
los vídeos (selección múltiple; en el selector, dentro de una carpeta, se pueden
marcar todos de una vez). Es menos cómodo con cientos de archivos: ese es el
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

### Ensayo (1–2 h, con los valores del dueño; lo hace el coordinador)

1. Publicar la página con `config.js` relleno. Compilar con `DRIVE_LINK_PAGE_URL`.
2. Vincular desde una TV. Comprobar: código relleno en Google; TV «Vinculada».
3. Elegir 2 vídeos en la página; la TV debe pasar a «2 vídeos encontrados».
   **Este paso decide el riesgo 1.**
4. Repetir el paso 3 en un iPhone.
5. Marcar una carpeta no debe ser posible; entrar en ella y marcar varios, sí.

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

## Qué hay en el repo

- App: `lib/screens/drive/drive_pair_screen.dart` (pantalla),
  `DriveAuth.requestDeviceCode/waitForDevice(grant:)` (el flujo de dispositivo
  sirve ahora a los dos permisos), `DriveTokens.viaDevice` (con qué cliente
  renovar), `DriveConfig.linkPage` + `DrivePairLink` (dirección del QR).
- Página: `docs/vincular/` (`index.html`, `app.js`, `textos.js`, `config.js`,
  `privacidad.html`, `estilo.css`). Sin dependencias salvo las dos bibliotecas de
  Google (`accounts.google.com/gsi/client`, `apis.google.com/js/api.js`).
- Pruebas: `test/services/drive/drive_pair_test.dart`,
  `test/screens/drive/drive_pair_screen_test.dart`,
  `docs/vincular/prueba/*.test.mjs` (`node --test docs/vincular/prueba/`).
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
3. Añadir a `privacy.html` un enlace a `vincular/privacidad.html` (opcional).
4. Empujar `gh-pages`. Abrir `https://breisnerlopez.github.io/rensi-iptv/vincular/`
   en un teléfono: debe salir «Elegir mis vídeos».
5. Compilar la app con
   `--dart-define=DRIVE_LINK_PAGE_URL=https://breisnerlopez.github.io/rensi-iptv/vincular/`
   (en `env.sh`/el script de compilación privado, junto a los otros).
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
