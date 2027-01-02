# Seguridad

Qué protege Rensi, de quién, y qué prueba lo comprueba. Se actualiza con cada cambio que toque credenciales, red o datos guardados.

## Qué hay que proteger

| Dato | Dónde vive |
|---|---|
| Cuenta del proveedor (servidor, usuario, clave) | Almacén seguro (`playlist.<id>.*`). Las direcciones de una lista M3U la llevan dentro, y esas están en la base de datos privada de la app |
| Sesiones de Trakt, Drive y OpenSubtitles, clave propia de TMDb | Almacén seguro |
| PIN parental | Almacén seguro: PBKDF2-HMAC-SHA256 con sal al azar y su coste, nunca el PIN |
| Emparejamientos y certificado de casting | Almacén seguro (`cast.*`) |

En IPTV la dirección de un vídeo **es** la cuenta (`/live/USUARIO/CLAVE/1.ts`). Cualquier texto que la cite es una fuga: por eso casi todo lo de abajo trata de textos.

## De quién

1. **Quien recibe un texto de la app**: un informe de diagnóstico, una captura, una incidencia pública, una copia «sin secretos».
2. **Otra app instalada** en la TV o el teléfono, sin permisos especiales.
3. **Alguien en la misma red** (invitado, aparato comprometido) o una página web abierta en casa que intenta hablar con la TV.
4. **Quien mira el tráfico** entre la casa e internet.
5. **Un niño con el mando**, frente al PIN.
6. **Quien lee este repositorio**, que es público.

Fuera de alcance: un aparato con root o con `adb` autorizado, el proveedor de IPTV, y el tráfico hacia paneles sin HTTPS, que es casi todos: la cuenta viaja en claro hasta ellos y la app no puede evitarlo.

## Hallazgos

| Gravedad | Hallazgo | Arreglo | Test |
|---|---|---|---|
| Alta | La sesión multimedia publicaba la dirección del vídeo (`extras`, identificador, carátula). El servicio de audio es público: **cualquier app instalada** podía leer usuario y clave | `publicMediaItem` limpia todo lo que entra en la sesión | `credential_trap_test` · sesión multimedia |
| Alta | El historial público del repositorio contiene una cuenta de demostración heredada del proyecto original (vista de iOS) y el nombre de un servidor de proveedor en un comentario | Fuera del código actual. Siguen en el historial: borrarlos exige reescribirlo | `secret_scan_test`; `--historial` |
| Media | Desde Android 12, `allowBackup="false"` no impide pasar los datos a un teléfono nuevo, y la base lleva las direcciones M3U | `data_extraction_rules.xml` lo excluye todo. **Pendiente de una línea en el manifiesto** | `android_rules_test` |
| Media | Una copia «sin secretos» llevaba las guías `xmltv.php?username=…` | `withoutEmbeddedCredentials` | `credential_trap_test` · copia |
| Media | El archivo que se envía a la TV se servía en `/f`, a cualquiera | Ruta al azar, nueva cada vez | `local_file_server_test` |
| Media | Los servidores locales respondían también a la red móvil, a una VPN o a una web con DNS cambiado | `lanOnly` en los ocho que abren su propio puerto, y la página para poner la clave del asistente por `LanListener` (solo en las direcciones privadas del aparato; solo la abre la pantalla de la clave, que es por donde se enciende el asistente; se cierra al salir de la pantalla, al caducar y al apagar el asistente o quitar la clave): solo direcciones de casa y cabecera `Host` numérica | `lan_guard_test`, `network_policy_test` |
| Media | Secretos sin una dirección completa alrededor (ruta suelta, URL codificada, mapa impreso, cabecera) pasaban el tachado | `redactLooseSecrets`, segunda pasada de `scrubCredentials` | `loose_redactor_test`, `credential_trap_test` · registro |
| Media | Con espera fija de 30 s, los 10.000 PIN se probaban en 17 h; varios intentos a la vez contaban como uno | Esperas de 30 s, 1, 5 y 15 min (unos 20 días); intentos de uno en uno | `parental_service_test` |
| Media | Cancelar el PIN justo cuando llegaba el acierto dejaba la sesión desbloqueada y cerraba la pantalla de debajo | Una comprobación cancelada se descarta (si falla, cuenta) | `tv_settings_focus_test`, `pin_hash_test` |
| Baja | Una lista M3U con la dirección como nombre enseñaba la cuenta en Inicio, avisos y descargas | `scrubTitle` al leer el elemento y al publicarlo: tacha direcciones, nunca palabras («Basic Instinct», «Token») | `scrub_title_test` |
| Baja | Una carátula con la cuenta de una lista que no es la activa pasaba a la sesión multimedia | Se compara con todas las listas leídas, también en base64 o dentro de otra dirección | `scrub_title_test` |
| Baja | Carátulas de TMDb pedidas en claro cuando el panel las da así: se ve qué títulos se miran | `upgradeSecureService` en las carátulas comunes y las tarjetas de Inicio | `network_policy_test` |
| Baja | La TV devolvía al teléfono emparejado el error con el mensaje entero | Solo el tipo de error | `credential_trap_test` · casting |
| Baja | Errores escritos o enseñados sin tachar, e informe de Inicio copiable en crudo | Tachado en origen | `log_guard_test`, `credential_trap_test` |

Ya estaba bien y ahora tiene test o se revisó: PIN con sal y comparación en tiempo constante, límite de intentos del código de casting por aparato, certificado fijado al emparejar, tarjetas de Inicio sin direcciones, notificaciones de descarga solo con el título, y «Abrir con Rensi», que pregunta antes, enseña solo el servidor y no lee los archivos privados de la app.

## Reglas para quien programa

- Un error que se escribe o se enseña: `scrubCredentials(e)` o `e.runtimeType`. Lo vigila `log_guard_test`.
- Un informe que sale de casa: además, `SensitiveMask` (servidores, IP, correos).
- **Desde el servicio de control, nadie abre puertos por su cuenta**: para escuchar en la red local se usa `LanListener` (`lib/services/local_hub/`, solo direcciones privadas, nunca «todas»), y para recibir un dato desde el teléfono, `LocalHub.publishOnce`. `lan_listener_guard_test` lo vigila; los servidores de abajo son los que quedan por migrar. Contrato y límites: `docs/dev/servicio-de-control.md`.
- Un servidor local: `HttpServer.bind` + `.lanOnly.listen`, ruta o código al azar, y añadirlo a la lista de `network_policy_test`.
- Un servicio de internet nuevo: `https`, y su dominio en `secureServiceDomains` y en `network_security_config.xml`. Android solo aplica ese archivo al código nativo; a `dart:io` y a libmpv no les afecta.
- Un secreto: `SecretPref`, nunca `SharedPreferences`.
- Una salida nueva (notificación, intent, portapapeles…): un caso en `credential_trap_test`.

## Antes de publicar

```
dart tool/secret_scan.dart                       # lo que se subiría (también corre con los tests)
dart tool/secret_scan.dart --historial           # lo que ya se subió alguna vez
dart tool/secret_scan.dart --privado ~/lista.txt # textos exactos propios, fuera del repositorio
RENSI_SECRET_LIST=$HOME/lista.txt flutter test test/security/secret_scan_test.dart # lo mismo, desde el test
```

Nunca escribe el secreto, solo dónde está. Un falso positivo se marca en su línea con el comentario `secret-scan:ignore` y el motivo.

## Reducción y ofuscación

R8 ya está activo en la versión publicada. `proguard-rules.pro` conserva lo que se busca por nombre desde fuera de Java: el ayudante de media_kit, el JNI propio y los modelos de `flutter_local_notifications`. La ofuscación de Dart (`--obfuscate`) está apagada; al activarla, `runtimeType` deja de ser legible en registros e informes, y hay que guardar los símbolos de cada versión para leer sus trazas.

## Lo que se acepta

- **La copia normal lleva las cuentas** (y el resumen del PIN), por decisión del proyecto: restaurar tiene que dejarlo todo igual. Sin contraseña va en claro; la app propone cifrarla si contiene cuentas. Un PIN de cuatro cifras se saca de su resumen en segundos o minutos, con cualquier coste que una TV aguante.
- **El coste del PIN se ajusta al aparato** (`lib/security/pin_hash.dart`): unos 300 ms, entre 10.000 y 60.000 vueltas, guardadas junto al resumen (`sal:resumen:vueltas`). Con 120.000 fijas una TV de 32 bits tardaba 6 s. Lo que protege el PIN es el almacén seguro y la espera entre intentos. Un PIN del formato antiguo (`sal:resumen`) se vuelve a guardar al primer acierto; una versión anterior de la app no entiende el nuevo y, al restaurar una copia que lo lleve, lo descarta.
- **«Abrir con» y «Copiar dirección»** entregan la dirección completa: es lo que se pide al pulsarlos.
- **El tráfico hacia el panel** va como lo ofrezca el panel.
- **Sin `FLAG_SECURE`**: impediría las capturas de las pruebas.

## Conectar a la TV por su nombre
La TV solo atiende peticiones dirigidas a una dirección numérica: un nombre en la cabecera `Host` puede ser una web de fuera que se hace pasar por ella (DNS rebinding). Si en «Conectar a una dirección» se escribe un nombre (`salon.lan`), es el teléfono quien lo resuelve y llama por la dirección (`castNumericHosts`). Un nombre que el teléfono no sabe resolver no conecta.

Un dominio de proveedor sin más señas no se distingue de una web normal: el escáner solo lo ve si está en la lista privada (uno por línea; `#` comenta).

## Datos de prueba
Las direcciones y dominios de los tests son siempre de ejemplo: `algo.example`, `algo.invalid` o `algo.test`, nunca un dominio que se pueda registrar (`x.org`).
Las IP, de documentación (`192.0.2.x`, `203.0.113.x`) o de `exampleAddresses` en `tool/secret_scan.dart`. Otra cosa hace fallar `secret_scan_test`.
