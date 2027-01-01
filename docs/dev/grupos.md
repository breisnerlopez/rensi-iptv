# Grupos con otras personas

Estado: **diseño + cliente contra servicio simulado**. La función está apagada de fábrica y no aparece en la
app hasta que se compile con los datos de un servicio real (ver «Pasos del dueño»). Nada de esto se ha
desplegado en ningún sitio.

Relación con «Mis aparatos» (`feat/sincronia-aparatos`): aquella une los aparatos de **una** persona a través
de **su** Google Drive. Esta une a **varias** personas, cada una con su proveedor. Comparten el formato de
registro y las reglas de fusión (`lib/services/sync/merge_rules.dart`); no comparten transporte ni claves.

## 1. Producto mínimo

| Qué | Cómo queda |
|---|---|
| Crear grupo | Ajustes › Cuentas › Grupo › «Crear grupo». Se pide un nombre de grupo y un apodo. |
| Invitar | Pantalla con un **código de 8 caracteres** (`K7QM-2XRD`) y su **QR**. Caduca a las 48 h; se puede generar otro o anularlo. |
| Unirse desde la TV | «Unirme a un grupo» → teclado de 32 teclas con el mando (sin O, I, L ni U) → apodo. En el móvil, el mismo teclado o pegar el código. |
| Miembros | Lista con apodo, aparato y «visto por última vez». Cada instalación que se une es un miembro. Máximo 8. |
| Actividad del grupo | Qué está viendo y qué ha visto cada miembro, con su avance. «Abrir» lo busca en **mi** catálogo. |
| Seguir donde lo dejó otro | Opción por aparato, apagada: «Adoptar los avances del grupo». Pensada para una casa con varias TV y varias cuentas: el avance más reciente de cualquier miembro pasa a mi «Continuar viendo». |
| Lista común | Una lista de películas y series (fichas de TMDb) que cualquiera añade o quita. «Recomendar al grupo» desde una ficha = añadirla, con el apodo de quien la puso. |
| Salir | Borra mi documento del servicio y lo local. Lo que los demás ya adoptaron se queda en sus aparatos. |
| Expulsar | Solo el creador. Borra el documento del miembro, lo veta y anula las invitaciones vivas. |
| Borrar grupo | Solo el creador. Borra todo en el servicio. El creador no puede «salir» sin borrar (MVP sin traspaso). |

Fuera del MVP, a propósito:

- **«Ver juntos» en tiempo real** (misma película a la vez, pausa común). Necesita canal en directo y tocar el
  reproductor; se puede montar después sobre el mismo grupo.
- **Recomendar a una persona concreta** (hoy se recomienda al grupo entero).
- **Un aparato en varios grupos**, traspaso de creador, rotación de clave tras expulsar.
- **Una persona con varios aparatos como un solo miembro**: hoy cada aparato es un miembro; si usan el mismo
  apodo la pantalla los junta. Sus aparatos entre sí ya se igualan con «Mis aparatos».

### Qué se comparte y qué no

Se comparte, cifrado, y solo con los miembros:

- apodo y nombre comercial del aparato («Chromecast», «Pixel 8»);
- por título de cine o serie: identidad, posición, duración, fecha, y si se terminó;
- la lista común.

**Nunca sale del aparato:** credenciales y direcciones del proveedor, listas, identificadores del proveedor
(`stream_id`, categorías), carátulas del proveedor (su dirección delata al proveedor: solo viaja la ruta del
póster de TMDb), canales en directo, favoritos, ajustes, cuenta de Google o Trakt, el identificador de casting
del aparato, y todo lo que esté en categorías ocultas, bloqueadas o de adultos (la misma regla que Trakt,
`TraktPrivacy`). Compartir la actividad es una casilla al unirse y se puede apagar sin salir del grupo.

### Identidad del contenido (independiente del proveedor)

La clave es la de `TraktRef.key`, que la app ya usa:

- `m:<tmdb>` película, `e:<tmdb serie>:<temporada>:<episodio>` episodio, cuando el catálogo trae id de TMDb
  o el usuario lo enlazó a mano;
- si no hay id: `mt:<título normalizado>:<año>` y `et:<título normalizado>:<año o 0>:<t>:<e>`
  (`TraktMatch.normalize` + `yearOf`). Una película sin año en el nombre **no se comparte**: el título solo
  produce falsos positivos.

Al recibir, `m:`/`e:` se localizan con `TraktLibrary.locate` (una copia por título, la de mi lista activa si
la tiene) y `mt:`/`et:` por título normalizado idéntico y mismo año. Lo que no está en mi catálogo se muestra
igual en «Actividad», sin botón «Abrir», y queda pendiente por si aparece.

### Sin red

Todo es local primero. Sin red la app funciona igual y las pantallas del grupo enseñan lo último conocido con
«sin conexión · hace 2 h». Los cambios se fusionan al volver (reintentos 30 s → 15 min, como Drive). Crear,
invitar, unirse y expulsar sí necesitan red y lo dicen.

## 2. Modelo de datos

Igual que «Mis aparatos»: **cada miembro escribe UN documento, el suyo**, y lee los de los demás. No hay
escrituras concurrentes sobre el mismo documento, una sincronización cortada se completa en la siguiente y
nadie puede pisar a otro.

Documento de un miembro, antes de cifrar (mismo sobre que el archivo de Drive: `{"v":…,"records":{…}}`):

```json
{"v":1,
 "member":{"name":"Ana","device":"Chromecast","share":true},
 "records":{
   "progress":{"m:603":{"a":1767200000000,"d":{"n":"Matrix","y":1999,"p":3600000,"d":8160000,"w":0}}},
   "list":{"movie|603":{"a":1767200000000,"d":{"n":"Matrix","y":1999,"i":"/abc.jpg","by":"Ana"}},
           "tv|1399":{"x":1767300000000}}}}
```

- Cada registro es un `SyncRecord` (`a` fecha, `d` contenido, `x` borrado, `r` reaparición) y se fusiona con
  `mergeRecord`/`mergeRecords` tal cual.
- `progress` es **por miembro**: la pantalla de actividad enseña cada documento por separado. Solo con
  «Adoptar avances» se fusionan todos con lo mío (`observeLocal` → `mergeRecords` → `changesToApply` →
  `memoryAfter`, el mismo recorrido que Drive).
- `list` es **común**: siempre se fusiona. Quitar algo es una lápida (`x`), con la misma vida de 180 días.
- Límites: 1500 avances (los más recientes) y 500 títulos de lista; comprimido ronda 100 kB.
- Las fechas van en la hora del servicio (cabecera `Date`), con el desfase medido como hace Drive.

### Cifrado de extremo a extremo

Quien aloja el servicio (el dueño del proyecto, y Google o quien sea por debajo) **no puede leer** apodos,
títulos ni avances:

- Al crear el grupo el aparato genera una clave de 256 bits. Los documentos van comprimidos y cifrados con
  AES-256-GCM (`package:cryptography`, ya en la app), con el id del grupo y del miembro como datos asociados.
- El código de invitación (8 caracteres, 40 bits) pasa por PBKDF2-HMAC-SHA256 con 300 000 vueltas y el
  nombre del servicio como sal (`BackupKdf`, nativo en Android). Salen 64 bytes: la primera mitad es el
  **identificador de la invitación** en el servicio; la segunda **envuelve la clave del grupo**.
- El servicio guarda `invitación → grupo + clave envuelta`. Ni el código ni la clave pasan por él. Quien
  quisiera leer un grupo teniendo la base de datos tendría que probar 2⁴⁰ códigos a 300 000 vueltas cada
  uno (años de GPU por grupo), y solo mientras la invitación exista: caduca a las 48 h y el creador la borra.
- El QR lleva el mismo código (`rensi-grupo:K7QM2XRD`), no la clave.

Límite conocido: un expulsado conserva la clave, pero ya no puede bajar nada (lo impiden las reglas del
servicio). Rotar la clave al expulsar queda para después.

## 3. Interfaz `GroupBackend`

El servicio es un almacén tonto de documentos opacos; todo lo que tiene valor (fusión, identidad, cifrado)
vive en la app. Por eso cambiar de proveedor es reescribir una clase.

```dart
abstract class GroupBackend {
  Future<String> signIn();                                   // id anónimo de esta instalación
  Future<DateTime> now();                                    // hora del servicio
  Future<void> createGroup(String groupId, Uint8List meta);
  Future<void> putInvite(String groupId, GroupInvite invite);
  Future<void> revokeInvites(String groupId);
  Future<GroupInvite?> findInvite(String inviteId);
  Future<void> join(String groupId, String inviteId, Uint8List blob);
  Future<GroupSnapshot> read(String groupId, {int since});   // meta + documentos cambiados + ids vivos
  Future<void> put(String groupId, Uint8List blob);          // mi documento
  Future<void> remove(String groupId, String memberId);      // salir (yo) o expulsar (creador)
  Future<void> deleteGroup(String groupId);
}
```

Implementaciones: `FakeGroupBackend` (memoria, para tests; varios «miembros» comparten un
`FakeGroupServer`), `FirestoreGroupBackend` (REST, sin SDK; probada contra `tool/fake_grupos`, un servidor
local en 127.0.0.1 que imita las rutas y las reglas).

## 4. Opciones de alojamiento

Escala pedida: 1–50 grupos, ~4 miembros por grupo, ~200 instalaciones. Carga estimada con la TV encendida
4 h al día: una consulta cada 5 min en primer plano (≈10 000 lecturas/día en total) y una subida al pausar o
salir de un título (≈4 000 escrituras/día); almacenamiento < 50 MB.

| | (a) Firebase: Firestore + Auth anónima | (b) Supabase | (c) Cloudflare Workers + D1 | (d) Carpeta compartida de Drive |
|---|---|---|---|---|
| Coste a esta escala | **0 €** (plan Spark) | 0 € con pausas, o **25 $/mes** | **0 €** | 0 € |
| Límites gratis | 50 000 lecturas, 20 000 escrituras y 20 000 borrados al día; 1 GiB. Uso previsto: ~20 % | 500 MB, 2 proyectos, 50 000 usuarios/mes | 100 000 peticiones/día; D1: 5 GB, 5 M filas leídas y 100 000 escritas al día. Uso previsto: ~15 % | Cuota de cada usuario |
| Si se supera | El servicio se corta hasta medianoche (hora del Pacífico). Nunca cobra sin pasar a Blaze (tarjeta): ahí ~0,06 $/100 000 lecturas | Pro, 25 $/mes | Error hasta medianoche UTC, o 5 $/mes | — |
| Fiabilidad | Alta; sin pausas por inactividad | **El plan gratis pausa el proyecto tras una semana sin actividad** y hay que reactivarlo a mano | Alta; sin pausas | Mala para esto (ver abajo) |
| Esfuerzo nuestro | Reglas de seguridad (40 líneas) + cliente REST | Esquema SQL + políticas RLS + funciones + cliente | **Servidor propio** (~300 líneas JS) + esquema + cliente. La seguridad es código nuestro | Alto y frágil |
| Qué hay que mantener | Nada que desplegar: las reglas se pegan en la consola | Migraciones | Código en producción: cada cambio hay que volver a publicarlo | — |
| Bloqueo | Medio: reglas y consultas son de Firestore. Mitigado: solo guarda bloques cifrados tras `GroupBackend` | Bajo (Postgres) | **Bajo**: HTTP nuestro, portable a cualquier servidor | Alto (Google) |
| Privacidad | Google ve IP, horas y tamaños; el contenido va cifrado. Sin correo ni cuenta: identidad anónima | Igual, con Supabase | Igual, con Cloudflare. Permite limitar intentos por IP | Los miembros ven el **correo de Google** de los demás |
| Tiempo real | Consulta periódica (el canal en directo exige el SDK) | Sí (websocket) | Sí con Durable Objects | No |
| Pasos solo del dueño | Proyecto (vale su cuenta de Google), 4 clics, pegar reglas. Sin tarjeta ni dominio | Cuenta, proyecto, pegar SQL. Sin tarjeta | Cuenta (correo), pegar el código, crear D1 y enlazarla. Sin tarjeta ni dominio (`*.workers.dev`) | Cada miembro: cuenta de Google vinculada y compartir por correo |

Precios y cuotas consultados en la documentación pública en enero de 2027 (Firestore «Quotas and limits»,
Cloudflare «Workers limits/pricing», Supabase «Pricing» y «Project pausing»). Conviene volver a mirarlos el día
de crear la cuenta: las de D1 y la de 500 MB de Supabase las tomo de memoria y de guías de terceros.

### Por qué no (d), la carpeta compartida de Drive

Con el permiso `drive.file` la app solo ve los archivos que **ella creó con esa misma cuenta** o que la
persona eligió en el selector de Google. Un archivo que otro miembro creó en una carpeta compartida no es ni
lo uno ni lo otro: la app del segundo miembro no lo ve aunque la carpeta sea suya también. El selector solo
se abre desde el cliente de escritorio, y el flujo de la TV («dispositivos de entrada limitada») no admite
otro permiso de Drive (`lib/services/drive/drive_endpoints.dart`, comprobado contra Google). Un permiso más
amplio (`drive`) es «restringido»: exige verificación de seguridad anual de pago. Además obligaría a cada
miembro a vincular Google, a compartir por correo (se ven los correos entre sí) y no hay forma de unirse con
un código. **No es viable con el mando.** Sirve solo para «la misma cuenta en todos los aparatos», que es
justo lo que ya hace «Mis aparatos».

### Por qué no (b), Supabase

Es un buen producto, pero su plan gratis pausa el proyecto si pasa una semana sin actividad, que es lo normal
con pocos grupos (vacaciones). Evitarlo cuesta 25 $/mes o un «latido» artificial. Más piezas para lo mismo.

## 5. Recomendación: (a) Firebase, plan Spark

**Firestore + autenticación anónima, hablando REST desde la app (sin SDK de Firebase).** 0 €/mes, sin
tarjeta, sin dominio y sin nada que desplegar ni mantener: lo único «de servidor» son 40 líneas de reglas que
se pegan en una consola. El dueño ya tiene cuenta y proyecto de Google por Drive.

- Sin SDK: dos servicios REST (`identitytoolkit` para la identidad anónima, `firestore` para los documentos).
  No añade dependencias, ni `google-services.json`, ni exige los servicios de Google Play en el aparato, y se
  prueba entero contra un servidor local.
- El plan Spark no puede generar un cargo: si alguien abusa, el servicio se corta ese día y nada más.
- Pega honesta: las reglas no limitan intentos por IP. Adivinar un código vivo es 1 entre 2⁴⁰ por intento y
  cada intento gasta una lectura de la cuota: antes de acertar se agota el día. El daño posible es dejar el
  servicio sin cuota (molestia, no fuga).
- Plan B si un día hace falta tiempo real o limitar por IP: **(c) Cloudflare**. Como el servicio solo guarda
  bloques cifrados, portar `GroupBackend` es ~1 día y los grupos se vuelven a crear (no hay migración de
  claves que hacer en el servidor).

### Documentos en Firestore

```
invites/{inviteId}                 g: id del grupo · k: clave envuelta (bytes) · exp: fecha · by: uid
groups/{groupId}                   owner: uid · meta: bytes cifrados (nombre) · created: fecha
groups/{groupId}/members/{uid}     blob: bytes cifrados · at: hora del servidor · inv: inviteId usado · v: formato
groups/{groupId}/banned/{uid}      (vacío)
```

`groupId` e `inviteId` son aleatorios de 128 bits o más: no se pueden enumerar (las reglas no permiten
listar `groups` ni `invites`).

### Reglas de seguridad

El archivo listo para pegar es `docs/dev/grupos.rules`; `tool/fake_grupos` aplica las mismas condiciones y
sus tests las recorren una a una. En claro:

1. Nada sin identidad (`request.auth != null`).
2. `invites`: leer **uno** por su id (`get`), nunca listar. Crear y borrar, solo el creador del grupo.
3. `groups/{g}`: leer si soy miembro. Crear si `owner` soy yo. Borrar solo el creador.
4. `members/{uid}`: leer y listar si soy miembro. **Crear** solo el mío, y solo si presento un `inv` que
   existe, apunta a este grupo y no ha caducado, no estoy vetado y el grupo no está lleno (el creador entra
   sin invitación). **Actualizar** solo el mío, sin cambiar `inv`. **Borrar** el mío o, el creador, cualquiera.
5. `blob` ≤ 700 kB y `at` = hora del servidor, siempre.
6. `banned`: solo el creador escribe.

## 6. Pasos que solo puede dar el dueño

Unos 10 minutos, sin tarjeta ni dominio:

1. Entrar en <https://console.firebase.google.com> con su cuenta de Google → «Crear proyecto» (o «Añadir
   Firebase» al proyecto de Google Cloud que ya tiene por Drive). Analytics: no.
2. Compilación › **Firestore Database** › Crear base de datos › modo **producción** › región `eur3` (Europa)
   o la más cercana a sus usuarios. La región no se puede cambiar después.
3. Compilación › **Authentication** › Comenzar › Método de acceso › **Anónimo** › Habilitar.
4. Firestore › pestaña **Reglas** › pegar el contenido de `docs/dev/grupos.rules` › Publicar.
5. ⚙ Configuración del proyecto › General: copiar el **ID del proyecto** y la **clave de API web** y
   pasármelos. No son secretos (van dentro de cualquier app de Firebase), pero no se suben al repositorio:
   entran al compilar con `--dart-define=RENSI_GROUPS_PROJECT=… --dart-define=RENSI_GROUPS_KEY=…`.
6. Recomendado: Google Cloud › Credenciales › esa clave › restringirla a las API «Identity Toolkit»,
   «Token Service» y «Cloud Firestore».
7. Decidir si quiere un aviso de cuota (Firebase › Uso y facturación › alertas): gratis.

No tiene que: dar tarjeta, comprar dominio, instalar nada, ni tocar este servidor.

## 7. Qué falta para lo real

- Los pasos 1–5 y compilar con los dos valores.
- Probar `FirestoreGroupBackend` contra el proyecto real (aquí solo contra el simulado): sobre todo que las
  reglas publicadas se comportan como el simulado dice, con el simulador de reglas de la consola.
- Prueba en dos aparatos reales con proveedores distintos.
- Texto de privacidad (`docs/PRIVACIDAD.md`) cuando se encienda de verdad.
