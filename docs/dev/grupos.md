# Grupos con otras personas

Estado: **motor hecho y probado contra un servicio en memoria; sin pantallas**. Servicio decidido por el
dueño: Firebase, plan gratuito (proyecto creado; ver `docs/dev/grupos-pasos-del-dueno.md`). El alcance es el
de `estado/ideas/grupos-produccion.md`; el apartado 1 de este documento es la propuesta inicial y se conserva
como referencia del modelo, no del alcance. La función está apagada de fábrica: sin los dos valores del
servicio al compilar, no existe.

Relación con «Mis aparatos» (`feat/sincronia-aparatos`): aquella une los aparatos de **una** persona a través
de **su** Google Drive. Esta une a **varias** personas, cada una con su proveedor. Comparten el formato de
registro y las reglas de fusión (`lib/services/sync/merge_rules.dart`); no comparten transporte ni claves.

## 1. Producto mínimo

| Qué | Cómo queda |
|---|---|
| Crear grupo | Ajustes › Cuentas › Grupo › «Crear grupo». Se pide un nombre de grupo y un apodo. |
| Invitar | Pantalla con un **código de 8 caracteres** (`K7QM-2XRD`) y su **QR**. Caduca a las 48 h; se puede generar otro o anularlo. |
| Unirse desde la TV | «Unirme a un grupo» → teclado de 32 teclas con el mando (sin O, I, L ni U) → apodo. En el móvil, el mismo teclado o pegar el código. |
| Miembros | Lista con apodo, aparato y «visto por última vez». Cada instalación que se une es un miembro. Máximo 8 (lo hacen cumplir las reglas del servicio). |
| Actividad del grupo | Qué está viendo y qué ha visto cada miembro, con su avance. «Abrir» lo busca en **mi** catálogo. |
| Seguir donde lo dejó otro | Opción por aparato, apagada: «Adoptar los avances del grupo». Pensada para una casa con varias TV y varias cuentas: el avance más reciente de cualquier miembro pasa a mi «Continuar viendo». |
| Lista común | Una lista de películas y series (fichas de TMDb) que cualquiera añade o quita. «Recomendar al grupo» desde una ficha = añadirla, con el apodo de quien la puso. |
| Salir | Borra mi documento del servicio y lo local. Lo que los demás ya adoptaron se queda en sus aparatos. |
| Expulsar | Solo el creador. Borra el documento del miembro, lo veta y anula las invitaciones vivas. |
| Borrar grupo | Solo el creador. Borra todo en el servicio. El creador no puede «salir» sin borrar (MVP sin traspaso). |

Pendiente de la síntesis de producto (se planifica entero, no se recorta): «ver juntos» en tiempo real,
recomendar a una persona concreta, un aparato en varios grupos, traspaso de creador, rotación de clave al
expulsar, y una persona con varios aparatos como un solo miembro.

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
- película sin id: `mt:<título normalizado>:<año>` (`TraktMatch.normalize` + `yearOf`). Sin año en el nombre
  **no se comparte**: el título solo produce falsos positivos. Por lo mismo, un episodio solo se comparte si
  su serie tiene id de TMDb (la app lo aprende al abrir la ficha).

Al recibir, `m:`/`e:` se localizan con `TraktLibrary.locate` (una copia por título, la de mi lista activa si
la tiene) y `mt:` por título normalizado idéntico y mismo año. Lo que no está en mi catálogo se muestra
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
- Límites: 500 avances (los más recientes) y 500 títulos de lista; comprimido y cifrado ronda 20 kB. Las reglas
  rechazan más de 200 kB.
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
vive en la app. Por eso cambiar de proveedor es reescribir una clase. La interfaz está en
`lib/services/groups/group_backend.dart`: identidad anónima, hora del servicio, crear grupo, invitación
(poner, borrar, buscar), unirse, leer documentos (todos o solo los escritos después de una hora), escribir el
mío, salir o expulsar, borrar grupo.

Implementaciones: `MemoryGroupBackend` (`tool/fake_grupos`, en memoria, con las mismas condiciones que las
reglas; varios sobre un mismo `MemoryGroupServer` son varios aparatos) y `FirestoreGroupBackend` (REST, sin
SDK), que se prueba contra un servidor local en 127.0.0.1 que imita las rutas de Firestore.

### API pública de `GroupService` (congelada para las pantallas)

`lib/services/groups/group_service.dart`. Es un `ChangeNotifier`: las pantallas escuchan y leen. Todo lo que
falla lanza `GroupException(GroupError)`; cada `GroupError` tiene su texto en pantalla.

```dart
// Estado
bool get isConfigured;            // false = la función no existe en esta compilación
bool get hasGroup;
bool get isRunning;               // hay una sincronización en curso
GroupMembership? get membership;  // .name (grupo) .nick .isOwner .share
GroupError? get error;            // por qué falló el último intento (offline, quota…)
GroupError? ended;                // expelled | gone: se enseña una vez y se pone a null
DateTime? get lastAt;             // última sincronización buena, para «datos de hace 2 h»
Future<void> load();

// Crear, invitar, unirse
Future<void> create({required String name, required String nick});
Future<GroupInviteCode> invite();          // .code (8 caracteres) .expires; anula la anterior
GroupInviteCode? get liveInvite;
Future<void> revokeInvite();
Future<void> join({required String code, required String nick});   // acepta guion, minúsculas y el texto del QR
// GroupCode.format(code) → «K7QM-2XRD»; GroupCode.parse(texto); GroupCode.alphabet (32 teclas);
// GroupCode.qrPrefix. Constantes: GroupService.maxMembers (8), maxNick (20), maxName (30).

// Personas
List<GroupMember> get members;   // yo primero; .id .name .devices .isMe .isOwner .share .state
Future<void> setNick(String nick);
Future<void> setShare(bool on);  // «Pausar lo que comparto»
Future<void> leave();            // quien creó el grupo no sale: deleteGroup()
Future<void> expel(String memberId);
Future<void> deleteGroup();

// Actividad y «Seguir donde lo dejó Ana»
List<GroupActivity> activityOf(String memberId, {int limit = 50});  // .key .title .year .position .duration .watched
Future<GroupFollow?> follow(String memberId, String key);  // null = no está en mi proveedor
GroupFollow? followOf(String key);                         // .from = de quién; hay deshacer
Future<void> undoFollow(String key);

// Lista del grupo y «Recomendar al grupo»
List<GroupListItem> get list;    // .key .isShow .tmdb .title .year .poster .by .mine .seenBy .joining
Future<void> addToList({required bool isShow, required int tmdb, required String title, int? year, String poster});
Future<void> removeFromList(String key);                   // también es el «Deshacer» de recomendar
Future<void> setMark(String key, GroupMark? mark);         // «La vi» / «Me apunto» / quitar
Future<Set<String>> openable();                            // claves de la lista que están en MI proveedor

// Sincronizar
Future<bool> sync({bool full = false});
```

Lo que se añadirá sin cambiar lo anterior: contadores y estado de cuota (`usage`, `quotaUntil`), traspaso de
creador, «Ver a la vez», «No compartir este título». Para probar pantallas sin red:
`MemoryGroupBackend` y el arnés `test/services/groups/group_harness.dart`.

## 4. Opciones de alojamiento

Comparación hecha para 1–50 grupos. La cuenta fina con el plan elegido está en el apartado 6.

| | (a) Firebase: Firestore + Auth anónima | (b) Supabase | (c) Cloudflare Workers + D1 | (d) Carpeta compartida de Drive |
|---|---|---|---|---|
| Coste a esta escala | **0 €** (plan Spark) | 0 € con pausas, o **25 $/mes** | **0 €** | 0 € |
| Límites gratis | 50 000 lecturas, 20 000 escrituras y 20 000 borrados al día; 1 GiB. Ver apartado 6 | 500 MB, 2 proyectos, 50 000 usuarios/mes | 100 000 peticiones/día; D1: 5 GB, 5 M filas leídas y 100 000 escritas al día. Uso previsto: ~15 % | Cuota de cada usuario |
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
  servicio sin cuota ese día (molestia, no fuga). Ver apartado 6.
- Plan B si un día hace falta tiempo real o limitar por IP: **(c) Cloudflare**. Como el servicio solo guarda
  bloques cifrados, portar `GroupBackend` es ~1 día y los grupos se vuelven a crear (no hay migración de
  claves que hacer en el servidor).

### Documentos en Firestore

```
owners/{uid}                       g: el grupo que creó esta identidad (uno a la vez)
invites/{inviteId}                 g: id del grupo · k: clave envuelta (bytes) · exp: fecha · by: uid
groups/{groupId}                   owner: uid · meta: bytes cifrados (nombre) · n: nº de miembros · created
groups/{groupId}/members/{uid}     blob: bytes cifrados · at: hora del servidor · inv: invitación usada · v
groups/{groupId}/banned/{uid}      at
```

`groupId` e `inviteId` son aleatorios de 128 bits: no se pueden enumerar (las reglas no dejan listar
`groups` ni `invites`).

### Reglas de seguridad

El archivo listo para pegar es `docs/dev/grupos.rules`. En claro:

1. Nada sin identidad.
2. `owners`: una identidad solo puede tener **un grupo creado**; se libera al borrarlo.
3. `invites`: leer **una** por su id, nunca listar. Crear solo quien creó el grupo, con caducidad de 7 días
   como mucho. Borrar, quien la creó.
4. `groups/{g}`: crear con `n = 1` junto a mi documento de miembro. Después solo cambia `n`, de uno en uno
   y en la misma escritura en que alguien entra o sale. **Máximo 8.** Borrar, solo quien lo creó.
5. `members/{uid}`: leer si soy miembro. **Crear** solo el mío, con una invitación viva de este grupo, sin
   veto y sumando uno al contador. **Actualizar** solo el mío. **Borrar** el mío o, quien creó el grupo,
   cualquiera, restando uno.
6. Cada documento: `blob` ≤ 200 kB y `at` = hora del servidor.
7. `banned`: solo quien creó el grupo.

Las reglas no pueden limitar por IP ni por ritmo. Lo que sí acotan: tamaño, miembros, grupos por identidad
y vida de las invitaciones. Google limita por su cuenta las identidades nuevas a 100 por hora y por IP.

## 6. Cuota: la cuenta y el diseño a prueba de cuota

Límites del plan gratuito (documentación oficial, enero de 2027): 50 000 lecturas, 20 000 escrituras y
20 000 borrados al día; 1 GiB guardado; 10 GiB de salida de red al mes; documento de 1 MiB. Se renuevan
hacia la medianoche del Pacífico (02:00–03:00 en Lima). Una consulta vacía cuesta 1 lectura y una regla que
consulta otro documento, 1 más.

### Lo que gasta un miembro activo al día

App abierta 3 h, 6 pausas o finales, grupo de 5:

| | Lecturas | Escrituras |
|---|---|---|
| Al abrir (grupo entero + regla + grupo) | 7 | — |
| Relectura completa cada hora | 14 | — |
| Consulta de novedades cada 5 min (2 lecturas cada una) | 72 | — |
| Cambios de los otros 4 | 24 | — |
| Subir mi documento al pausar o terminar, más un latido | — | 8 |
| **Total** | **≈ 117** | **≈ 8** |

El plan gratuito aguanta así unos **400 miembros activos al día** (550 en grupos de 2, 300 en grupos de 10).
El cuello de botella son las lecturas de la consulta periódica y la salida de red (cada cambio de otro baja
su documento entero, ~20 kB). Escrituras (2 500 activos) y almacenamiento (50 000 miembros) sobran. No hay
conexiones abiertas: 400 a la vez son ~1,3 peticiones por segundo.

### Ahorro, de serie

- **Lecturas por cambio:** la consulta pide solo los documentos escritos después del último visto.
- **Ritmo adaptativo:** cada 5 min con la pantalla del grupo abierta; cada 15 min en el resto de la app;
  nada con la app en segundo plano ni mientras se reproduce (al pausar o salir, sí).
- **Documento partido:** `members/{uid}` lleva lo reciente (30 títulos, ~2 kB) y cambia a menudo; el resto
  va en un segundo documento que casi nunca cambia. Divide por diez la salida de red.
- **Escrituras agrupadas:** un cambio espera unos segundos de calma (30 s con el reproductor abierto) y como
  mucho una subida por minuto; sin cambios no se sube.
- **Caché local:** lo último conocido de cada miembro está en el aparato; las pantallas no leen del servicio.

Con esto, la misma cuota da para unos **1 000 miembros activos al día**.

### Presupuesto y contadores

- La app cuenta sus propias lecturas y escrituras del día (día del Pacífico, como la cuota) y las enseña en
  Ajustes › Diagnóstico: hoy, ayer y el máximo de la semana.
- **Presupuesto por aparato:** 150 lecturas y 40 escrituras al día. Al 80 % la consulta periódica baja a una
  por hora; al 100 % solo se sincroniza al abrir la pantalla del grupo y al pausar o terminar un título.
  Ningún aparato, ni uno con un fallo, puede gastar la cuota de todos.
- **Por grupo** no hace falta más tope: son 8 miembros como mucho, cada uno con su presupuesto.

### Al agotarse la cuota del servicio

- El servicio rechaza la petición (la documentación dice que «bloquea el acceso»; el código exacto no lo
  precisa, la app trata igual un 429 y un `RESOURCE_EXHAUSTED`).
- La app deja de intentarlo hasta la renovación (medianoche del Pacífico más un margen al azar de hasta
  20 min, para no llegar todos a la vez) y lo reintenta sola.
- El usuario ve, solo en las pantallas del grupo: «Se alcanzó el límite diario de sincronización; seguirá
  mañana». Todo lo demás funciona igual.
- **No se pierde nada:** lo local manda y se sube después; la fusión no depende del orden.
- Crear, invitar, unirse y expulsar dicen lo mismo y se pueden repetir al día siguiente.

### Pasar al plan de pago

No exige cambiar la app ni publicar versión: mismo proyecto, misma clave, mismas reglas. Al activar Blaze la
cuota diaria deja de cortar y se paga lo que la exceda (precio por defecto verificado: 0,03 $ por 100 000
lecturas, 0,09 $ por 100 000 escrituras, 0,12 $ por GiB de salida pasados 10). Con el diseño de ahorro:
~4 000 activos al día ≈ 5 $/mes; ~40 000 ≈ 65 $/mes. Las alertas de presupuesto de Google avisan, no cortan.

### Abuso en un producto público

- Acotado por las reglas: tamaño de cada documento, 8 miembros, un grupo creado por identidad,
  invitaciones de 7 días. Acotado por Google: 100 identidades nuevas por hora y por IP.
- **No acotado:** alguien con la clave pública puede gastar lecturas a propósito y dejar el servicio sin
  cuota ese día. No puede leer ni borrar nada de nadie.
- **App Check no es viable sin SDK:** sus proveedores (Play Integrity) viven en el SDK de Firebase y en los
  servicios de Google Play, y el proveedor propio exige un servidor con el Admin SDK, que no tenemos.
- Si el abuso llegara a darse: Blaze con alerta (el coste de un ataque de lecturas es de céntimos por
  millón) o el porte a Cloudflare, donde el límite por IP es código nuestro.

## Pasos del dueño y región

En `docs/dev/grupos-pasos-del-dueno.md`: guía para el teléfono, reglas listas para pegar, los dos valores
que hay que mandar, cómo comprobarlo y cómo ver el uso. Región recomendada para Perú: `us-east1`.

## 7. Qué falta para lo real

- Los pasos del dueño y compilar con los dos valores.
- Probar `FirestoreGroupBackend` contra el proyecto real (aquí solo contra el simulado): sobre todo que las
  reglas publicadas se comportan como el simulado dice, con el simulador de reglas de la consola.
- Prueba en dos aparatos reales con proveedores distintos.
- Texto de privacidad (`docs/PRIVACIDAD.md`) cuando se encienda de verdad.
