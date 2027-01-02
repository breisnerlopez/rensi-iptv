# Página de invitación a un grupo

Lo que abre quien recibe una invitación («Compartir invitación» en «Mi grupo»). Es estática: se publica tal cual
(GitHub Pages u otro alojamiento de archivos) y no necesita servidor propio.

## Qué hace

- Lee el código del **fragmento** de la dirección (`…/invitar/#K7QM2XRD9ABC`, con o sin guion). El fragmento no se
  envía al servidor: el código no sale del navegador.
- Lo enseña en grande (`K7QM-2XRD-9ABC`) para teclearlo en la tele, con los pasos («Ajustes», «Mi grupo», «Unirme con
  un código», con los nombres de la app) y la caducidad (48 h).
- «Abrir en Rensi» → `rensi://grupo?c=K7QM2XRD9ABC`. La app abre «Unirme con un código» con el código puesto; **nunca
  se une sola** y pide el PIN parental si lo hay.
- «Copiar el código».
- Avisa de que solo la use quien la recibió de alguien que conoce.
- Sin código, o con algo que no lo es, lo dice y no ofrece abrir nada.
- Diez idiomas (los de la app), según el navegador; inglés si no hay ninguno. Árabe de derecha a izquierda.

## Qué no hace, a propósito

- Ninguna petición, ni cookies, ni almacenamiento, ni nada de terceros. La política de contenido
  (`default-src 'none'; script-src 'self'; style-src 'self'`) lo impide además.
- No escribe en la página nada de la dirección salvo un código ya comprobado (doce símbolos del alfabeto de la
  app), y siempre como texto.
- No se deja meter en un marco de otra web.
- No quita el código de la barra de direcciones: si se recarga la página, la invitación sigue ahí. El enlace ya
  está en el mensaje con el que llegó y caduca a las 48 h.

## Publicarla

1. Publicar esta carpeta (sin `prueba/` ni este archivo, aunque no estorban) en una dirección `https`.
2. Compilar la app con `--dart-define GRUPOS_INVITE_URL=https://…/invitar/`. La app añade `#CÓDIGO`. Sin ese
   valor la app comparte solo el código y la tele no pinta el QR al invitar.

## Por qué un esquema propio y no un enlace https verificado

Un «App Link» verificado (que el propio `https://…/invitar/` abra la app sin pasar por el botón) exige
`/.well-known/assetlinks.json` en la **raíz del dominio**. En GitHub Pages, un sitio de proyecto vive en
`https://<usuario>.github.io/<repo>/`, y la raíz `https://<usuario>.github.io/` solo la sirve el repositorio
`<usuario>.github.io`: desde este repositorio no se puede. Sería viable con ese repositorio raíz o con un dominio
propio, añadiendo el archivo (huellas SHA-256 de las firmas de `info.breisner.rensi.iptv` y de la variante `.qa`)
y un `intent-filter` `android:autoVerify="true"` para `https`; la página no cambiaría. Mientras tanto,
`rensi://grupo` funciona sin servidor. Cualquier web puede lanzar ese enlace: por eso la app solo rellena el
código y es la persona quien pulsa «Unirme».

## Pruebas

```
node --test docs/invitar/prueba/
```

`logica.test.mjs` (lectura del código, idiomas, textos: las mismas claves en los diez idiomas y los nombres de
pantalla iguales a los de `lib/l10n/src`) y `pagina.test.mjs` (la página entera contra un documento simulado:
recorridos, copia, marco ajeno, política de contenido). No sustituyen a abrirla en un teléfono.

`textos.js` se generó con los nombres de pantalla de los ARB; si cambian en la app, la prueba falla y hay que
cambiarlos aquí también.

## En la app

- `android/app/src/main/AndroidManifest.xml`: `intent-filter` de `rensi://grupo`.
- `android/…/GroupInviteLinkPlugin.kt`: entrega a Dart solo el código, una vez.
- `lib/screens/groups/group_invite_opener.dart`: abre «Mi grupo» → «Unirme con un código».
