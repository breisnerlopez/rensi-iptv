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
| Invitar | Pantalla con un **código de 12 caracteres** (`K7QM-2XRD-9ABC`) y su **QR**. Caduca a las 48 h; se puede generar otro o anularlo. |
| Unirse desde la TV | «Unirme a un grupo» → teclado de 32 teclas con el mando (sin O, I, L ni U) → apodo. En el móvil, el mismo teclado o pegar el código. |
| Miembros | Lista con apodo, aparato y «visto por última vez». Cada instalación que se une es un miembro. Máximo 8 (lo hacen cumplir las reglas del servicio). |
| Actividad del grupo | Qué está viendo y qué ha visto cada miembro, con su avance. «Abrir» lo busca en **mi** catálogo. |
| Seguir donde lo dejó otro | Opción por aparato, apagada: «Adoptar los avances del grupo». Pensada para una casa con varias TV y varias cuentas: el avance más reciente de cualquier miembro pasa a mi «Continuar viendo». |
| Lista común | Una lista de películas y series (fichas de TMDb) que cualquiera añade o quita. «Recomendar al grupo» desde una ficha = añadirla, con el apodo de quien la puso. |
| Salir | Borra mi documento del servicio y lo local. Lo que los demás ya adoptaron se queda en sus aparatos. |
| Expulsar | Solo quien lleva el grupo. Anula primero la invitación viva, cambia la clave, quita todos los aparatos de esa persona y los veta. Si se corta a medias, se termina solo en la siguiente sincronización. |
| Borrar grupo | Solo quien lleva el grupo. Saca a todos y borra todo en el servicio. Quien lo lleva no «sale»: lo traspasa o lo borra. |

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

**Incógnito.** Lo que se abre ya en incógnito no deja fila de historial, así que no hay nada que compartir. Si el
incógnito se activa **a mitad** de un título, la fila guardada antes sigue en el historial (para poder continuar
donde se iba), pero deja de compartirse: `GroupPrivateWatch` (lo arranca `GroupScheduler`) apunta esa fila en
`GroupPrivateSessions` y `GroupProgress.read` la salta. Decisiones:

- Vale para el título entero de esa sesión, aunque el incógnito se quite antes de cerrar (igual que Trakt).
- **Lo que ya se había subido de ese título se retira** en la siguiente puesta al día: los demás dejan de verlo.
  No queda rastro en el servicio (no hay lápida: mi parte se reescribe sin él). Si la app se cierra antes de
  subirlo, queda apuntado (`grupos_por_subir`) y sube al volver a abrirla.
- **Retirar no deshace lo que otro ya hizo con ello.** Quien lo vio en mi actividad mientras estuvo subido lo
  vio; y si pulsó «Seguir donde va…», ese avance quedó en SU historial y ahí sigue. Solo deja de verse en mi
  actividad desde entonces.
- Si otro día se vuelve a ver a la vista, la fila nueva es posterior a la marca: se comparte como cualquier
  otro y la marca se borra.
- La marca guarda `lista|id del proveedor` y una fecha, en las preferencias (`grupos_privado`); nunca el
  título, y nunca va al servicio de grupos. Dice algo que el historial no decía (que ese título se vio en parte
  en incógnito), así que solo sale del aparato junto al historial y hacia aparatos míos:
  - en la **copia de seguridad** (sin ella, al restaurar, esas filas volverían a compartirse);
  - en la **sincronización entre mis aparatos** viaja como marca de su fila (`GroupPrivateSync` sobre
    `HistoryMarksSync`): el otro aparato recibe la fila, para seguir viendo, y la marca, para no compartirla. La
    marca va aparte y no toca la fecha de la fila, así que no pisa lo que otro aparato vio después: si allí la
    fila ya es posterior (se siguió viendo a la vista), la marca no se entrega y eso sí se comparte.
    **Un aparato mío con una versión anterior de la app no entiende la marca y compartirá la fila**: no tiene
    arreglo desde aquí, hay que actualizarlo. La app no sabe qué versión llevan los demás aparatos, así que no
    puede avisarlo en pantalla; queda dicho aquí y en el guion de validación;
  - al **otro extremo del casting** esas filas no se le cuentan (`CastPrivacy.shareable`).
- **Límite conocido: la retirada en mi otro aparato puede tardar.** Si la fila ya había llegado a otro aparato
  mío ANTES de activar el incógnito, ese aparato la tiene sin marca hasta su siguiente pasada de sincronización
  (hasta 45 s con la app en primer plano, 5 min en segundo plano; más si está apagado o reproduciendo, que
  entonces solo sube). Mientras tanto puede seguir compartiéndola. No es algo nuevo que se filtre: es la fila de
  antes del incógnito, que ya era compartible; al llegar la marca, ese aparato la retira igual que este.
  Cerrarlo sería retrasar en grupos el compartir de filas recién recibidas de otro aparato (no está hecho).
- La marca solo se olvida cuando la fila del historial es posterior a ella. Nunca porque el catálogo no sepa
  resolver la fila (lista recargándose, copia recién restaurada) ni porque la fila aún no esté.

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

Igual que «Mis aparatos»: **cada miembro escribe solo sus documentos** y lee los de los demás. No hay
escrituras concurrentes sobre el mismo documento, una sincronización cortada se completa en la siguiente y
nadie puede pisar a otro.

Lo de cada miembro va en **tres documentos**, para que un cambio pequeño no obligue a los demás a bajarlo
todo. Antes de cifrar:

```json
cabecera   {"v":1,"member":{"name":"Ana","device":"Chromecast","share":true}}
avances    {"v":1,"records":{"m:603":{"a":1767200000000,"d":{"n":"Matrix","y":1999,"p":3600000,"d":8160000}}}}
lista      {"v":1,"records":{"movie|603":{"a":1767200000000,"d":{"n":"Matrix","y":1999,"i":"/abc.jpg","by":"Ana"}},
                             "tv|1399":{"x":1767300000000}},
            "marks":{"movie|603":{"a":1767200500000,"d":{"m":"s"}}}}
```

- Cada registro es un `SyncRecord` (`a` fecha, `d` contenido, `x` borrado, `r` reaparición) de
  `lib/services/sync/merge_rules.dart`, y se fusiona con `mergeRecord`/`mergeRecords` tal cual.
- **Avances: por miembro, nunca se mezclan.** Mi documento sale de `observeLocal` sobre mi historial. Lo de
  los demás se enseña aparte, y solo pasa a mi historial título a título y cuando lo pido («Seguir donde lo
  dejó Ana», con deshacer). Nada ajeno llega solo a mi «Seguir viendo», a Trakt ni a Drive.
- **Lista: común, siempre se fusiona.** Quitar algo es una lápida (`x`), con la misma vida de 180 días.
- **Marcas** («La vi» `s`, «Me apunto» `i`): de cada uno, sobre los títulos de la lista.
- Límites: 100 avances (los más recientes) y 500 títulos de lista. Las reglas rechazan más de 200 kB.
- Las fechas van en la hora del servicio, con el desfase medido como hace Drive.
- Versión posterior, documento dañado o campo desconocido: se ignora sin borrar lo que ya se sabía.

### Cifrado de extremo a extremo

El **contenido** (apodos, nombre del grupo, títulos, avances, lista, citas) va cifrado en el aparato con una
clave que el servicio no recibe. No es una promesa absoluta frente a quien lo aloja (el dueño del proyecto,
y Google por debajo); lo que sí ve y lo que podría hacer:

- **Metadatos, en claro:** qué identidades anónimas forman cada grupo y cuántas son, qué aparatos son de la
  misma persona (una etiqueta opaca), quién lo lleva, cuándo escribe cada aparato y cuánto ocupa lo que
  sube, la dirección IP de cada petición, y cuándo hay alguien «viendo a la vez». No ve qué se ve.
- **El código de invitación** protege la clave mientras la invitación existe; quien tenga la base de datos
  puede intentar adivinarlo (abajo, con su coste).
- **Disponibilidad:** el servicio es gratuito y su cuota diaria la puede agotar un tercero a propósito (ver
  «Abuso»); ese día no se sincroniza. No se pierde ni se expone nada.

Cómo va cifrado:

- Al crear el grupo el aparato genera una clave de 256 bits. Los documentos van comprimidos y cifrados con
  AES-256-GCM (`package:cryptography`, ya en la app), con el id del grupo y del miembro como datos asociados.
- El código de invitación (12 caracteres, 60 bits) pasa por PBKDF2-HMAC-SHA256 con 300 000 vueltas
  (`BackupKdf`, nativo en Android) y una sal fija. De ahí salen el **identificador de la invitación** en el
  servicio y la clave que **envuelve la del grupo**.
- El servicio guarda `invitación → grupo + clave envuelta`. Ni el código ni la clave pasan por él.
- El QR y el enlace llevan el mismo código (`rensi-grupo:K7QM2XRD9ABC`, `…#K7QM-2XRD-9ABC`), no la clave.

Lo que esto protege y lo que no, sin adornos:

- **Frente a cualquiera de fuera** (incluido otro usuario de la app): no puede listar invitaciones; solo
  pedir una por su identificador, así que adivinar un código es probar en línea, uno a uno, a 300 000
  vueltas y una lectura de cuota cada intento, contra invitaciones que caducan (48 h la general, 10 min la
  de aparato, de un solo uso). No es viable.
- **Frente a quien tenga la base de datos** (Google, o quien entrara en la cuenta del dueño): puede probar
  códigos contra los identificadores guardados, y al ser la sal fija un mismo barrido sirve para **todas**
  las invitaciones vivas a la vez. La sal no puede ser de cada invitación, porque el identificador con el
  que se busca sale del propio código. Con 60 bits y 300 000 vueltas el barrido completo son del orden de
  un millón de años de GPU (con los 40 bits de antes, alrededor de uno): no es un ataque realista. Además
  solo sirve mientras la invitación exista (48 h la general; se anula al quitar a alguien; conviene activar
  su caducidad en el servicio, ver «Qué falta»), y la clave cambia al quitar a alguien.
- **Títeres:** el identificador de la invitación con la que entró cada aparato va en su cabecera, que leen
  los miembros. Un miembro con un cliente modificado puede, mientras la invitación general siga viva, meter
  identidades nuevas con ese identificador sin conocer el código. No les da nada que él no tenga (no
  reciben la clave: quien lleva el grupo solo se la da a quien publica una cabecera que se abre con ella),
  ocupan sitio hasta los topes (8 personas, 16 aparatos) y quien lleva el grupo los ve y los quita. Quien
  fue quitado no puede hacerlo: la invitación se anula antes de quitarle y ya no lee cabeceras.
- Lo que sube un miembro no se da por bueno: se descomprime con tope (4 MB), se descartan fechas que aún no
  han llegado, registros de más y contenidos desmesurados. Un miembro malintencionado puede llenar la lista
  común de títulos (es miembro), no dejarla inservible ni tumbar la app de los demás.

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
Future<GroupInviteCode> invite();          // .code (12 caracteres) .expires; anula la anterior
GroupInviteCode? get liveInvite;
Future<void> revokeInvite();
Future<void> join({required String code, required String nick});   // acepta guion, minúsculas y el texto del QR
// GroupCode.format(code) → «K7QM-2XRD-9ABC»; GroupCode.parse(texto); GroupCode.alphabet (32 teclas);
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

Añadido después de congelar, sin cambiar lo anterior:

```dart
Future<void> create({..., bool share = true});   // con share: false mi actividad no sube nunca
Future<void> join({..., bool share = true});
GroupUsage get usage;            // .reads .writes .day: lo gastado HOY por este aparato
DateTime? get quotaUntil;        // cuota del servicio agotada hasta esa hora (de aquí); null si no
bool get hasPending;             // hay cambios míos sin subir
Future<bool> sync({bool full, bool auto, bool push});
// GroupError.quota · GroupError.banned (me quitaron: no puedo volver) · GroupError.alreadyOwner
```

Quién sincroniza: `GroupScheduler` (`group_scheduler.dart`). Las pantallas solo llaman `sync()` al abrirse;
después de `addToList`, `removeFromList`, `setMark`, `setShare` o `setNick` no hay que llamar a nada.
Con la pantalla del grupo abierta: `scheduler.attentive = true`.

Personas, aparatos y privacidad (aditivo; `GroupMember.id` es ahora el de la **persona**):

```dart
static Future<GroupService> instance();
Future<GroupInviteCode> inviteDevice();        // cualquier miembro: código para OTRO APARATO MÍO (≈9 min, un uso)
List<GroupMemberDevice> devicesOf(String memberId);   // .id .name .isThis .isOwner
Future<void> removeDevice(String deviceId);    // otro aparato mío, o cualquiera si llevo el grupo; no es un veto
Future<void> transferOwnership(String memberId);
Future<void> setHidden(String key, bool hide); // «No compartir este título» (key = GroupActivity.key)
bool isHidden(String key);  Set<String> get hidden;
// GroupError.tooManyDevices (4 por persona) · GroupService.maxDevicesPerMember
```

- `join()` con un código de aparato entra como la misma persona y conserva su apodo (el `nick` que se pase se
  ignora). Con el código general, si la copia restaurada trae mi persona, vuelvo a mi sitio.
- `membership.isOwner` es de **este aparato**; `GroupMember.isOwner`, de la persona. Las acciones de quien
  lleva el grupo (`invite`, `expel`, `deleteGroup`, `transferOwnership`) se ofrecen con el primero.
- `leave()` de quien lleva el grupo sigue fallando con `notOwner`: antes `transferOwnership` o `deleteGroup`.
- `follow(miId, key)` sirve para seguir en este aparato donde lo dejé en otro mío.
- `expel(memberId)` quita todos sus aparatos y cambia la clave.

«Ver a la vez» (aditivo):

```dart
// La cita: viaja con la lista, no cuesta lecturas de más.
List<GroupDate> get dates;       // .key .title .year .at .by — las que vienen, la más cercana primero
Future<void> proposeDate({required String key, required String title, required DateTime at, int? year});
Future<void> cancelDate(String key);
// La cuenta atrás es local: date.at.difference(DateTime.now()). `at` ya viene corregida con la hora del
// servicio, así que termina a la vez en todos aunque un reloj vaya mal.

// Por dónde va cada uno mientras ve algo: lib/services/groups/group_watch.dart
final watch = GroupWatch(service);
await watch.report(key: …, position: …, playing: …);  // llamar a menudo; solo escribe si cambia algo
await watch.stop();                                    // al salir del reproductor
final who = await watch.watchers(key: …);              // a petición: UNA consulta
who.first.positionAt(DateTime.now());                  // «Ponerme donde va Ana», sin volver a preguntar
```

`GroupWatch` no toca el reproductor: quien lo integre le pasa lo que el reproductor ya sabe y hace el salto.
Respeta «Pausar lo que comparto» y «No compartir este título». Ver apartado «Ver a la vez». Para probar pantallas sin red:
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
- Pega honesta: las reglas no limitan intentos por IP. Adivinar un código vivo es 1 entre 2⁶⁰ por intento y
  cada intento gasta una lectura de la cuota: antes de acertar se agota el día. El daño posible es dejar el
  servicio sin cuota ese día (molestia, no fuga). Ver apartado 6.
- Plan B si un día hace falta tiempo real o limitar por IP: **(c) Cloudflare**. Como el servicio solo guarda
  bloques cifrados, portar `GroupBackend` es ~1 día y los grupos se vuelven a crear (no hay migración de
  claves que hacer en el servidor).

### Documentos en Firestore

```
owners/{uid}                       g: el grupo que lleva esta identidad (uno a la vez)
invites/{inviteId}                 g · k: clave envuelta · exp · by: uid · p: persona (solo la de aparato)
groups/{groupId}                   owner · meta: nombre cifrado · n: aparatos · pn: personas · gen: nº de altas y bajas · out: último aparato que salió · since: desde cuándo lo lleva quien lo lleva · created
groups/{groupId}/persons/{p}       n: aparatos de esa persona · h: candado de su sitio · i: veces abierto
groups/{groupId}/members/{uid}     cabecera: blob cifrado · at: hora del servidor · inv: invitación usada · p: persona · v
groups/{groupId}/members/{uid}.p   avances: blob cifrado · at · v
groups/{groupId}/members/{uid}.l   lista: blob cifrado · at · v
groups/{groupId}/members/{uid}.k   reparto de la clave nueva (solo vale el de quien lleva el grupo) · at · v
groups/{groupId}/watch/{uid}       «ver a la vez»: estado cifrado (≤ 2 kB) · at · v
groups/{groupId}/banned/{uid}      at
```

`groupId`, `inviteId` y la etiqueta de persona son aleatorios de 128 bits: no se pueden enumerar (las reglas
no dejan listar `groups`, `invites` ni `persons`).

### Personas y aparatos

- **`uid`** es un aparato (una instalación): su identidad anónima en el servicio. No sale de él.
- **Persona** es una semilla secreta de 32 bytes (`GroupPerson`). De ella salen la etiqueta `p` que el
  servicio ve y las pruebas de un solo uso de su sitio. **Viaja en la copia de seguridad** (`groups.person`);
  la clave del grupo y la identidad del aparato, nunca.
- Varias cabeceras con la misma `p` son **un miembro** con varios aparatos. Quién puede ponerse una `p` lo
  deciden las reglas, no la app:
  - con la **invitación general** (la crea quien lleva el grupo; 48 h) entra una persona **nueva**, o una que
    vuelve a su sitio abriendo su candado (`hashing.sha256(proof) == h`; al abrirlo deja puesto el siguiente);
  - con la **invitación de aparato** (la crea cualquier miembro, atada a su `p`; ≤ 10 min; se borra en la misma
    escritura en que se usa) entra otro aparato de esa misma persona. Lleva envuelta la semilla, además de la
    clave.
- Topes: 8 personas, 16 aparatos, 4 aparatos por persona.
- Un aparato puede quitar a otro de su misma persona (el que quedó tras reinstalar). No es un veto.
- Lo que se enseña de un miembro junta sus aparatos: actividad = de cada título lo más reciente
  (`mergeRecords`); apodo = el último que escribió; «la vi» cuenta una vez.

### Quién lleva el grupo

- Es **un aparato** (`owner`). Solo él crea la invitación general, quita a otros y cambia la clave.
- **Traspaso:** lo pasa a otro aparato miembro que no lleve ya otro grupo.
- **Sin dueño:** quien lo lleva reescribe su cabecera cada 7 días. Si su cabecera no existe, o lleva 45 días
  sin escribirse **y** hace al menos 45 días que el grupo es suyo (`since`, que el servicio apunta en cada
  traspaso o recogida), cualquier miembro puede recogerlo (lo hace solo, al comprobar quién está). Lo
  segundo evita que, recién traspasado, alguien se lo quede antes de que quien lo recibe llegue a
  enterarse. El que vuelve después es un miembro más.
- **Borrarlo** exige que solo quede un aparato: el cliente saca antes a los demás. Así un grupo borrado no
  deja dentro aparatos que luego no se contarían, y su identificador vuelve a valer solo para uno nuevo.
- **El nombre** va cifrado con la clave del grupo: al cambiar la clave, quien lo lleva lo vuelve a cifrar
  para que quien entre después pueda leerlo.
- Un grupo del que ya no queda nadie no lo borra nadie: ver «Qué falta».

### Clave nueva al quitar a alguien

Quien lleva el grupo genera otra clave y la publica en su `{uid}.k`, cifrada para cada aparato que queda
(X25519 efímero → HKDF → AES-GCM; la pública de cada aparato va en su cabecera). Cada aparato la toma en su
siguiente consulta, guarda las anteriores para leer lo que otros aún no han vuelto a subir, y vuelve a subir
lo suyo con la nueva. El quitado no recibe nada: aunque las reglas fallaran, lo nuevo no se abre con su clave.
Quien entra después con una invitación anterior al cambio la recibe en cuanto quien lleva el grupo lo ve.

### «Ver a la vez»

Versión ligera, sin pausa común: una **cita** con hora y la posibilidad de **ponerse donde va otro**.

- **La cita** es un registro más de la lista (`dates`, por clave de contenido, con la hora de inicio en la
  del servicio). Llega con la consulta de siempre. La cuenta atrás se calcula en cada aparato contra la hora
  del servicio: no hay nada que leer mientras corre.
- **Por dónde va cada uno** va en un canal aparte, `groups/{g}/watch/{uid}`, tras la interfaz
  `GroupWatchChannel` (tres operaciones; un servicio con tiempo real solo tendría que darlas). No entra en
  la consulta periódica: quien no está viendo nada a la vez no gasta nada.
- Cada aparato escribe su estado (`clave`, `posición`, `hora del servicio`, `reproduciendo`) **solo cuando
  cambia algo**: empezar, pausar, reanudar, o un salto de más de 5 s sobre lo esperado. Mientras se reproduce
  sin más, los demás calculan `posición + tiempo transcurrido`. El servicio no admite más de una escritura
  cada 5 s.
- **«Ponerme donde va Ana»** es una consulta a petición (1 + un documento por quien esté viendo). Una sesión
  de dos horas con cinco recolocaciones: menos de 20 lecturas (medido en `group_watch_test.dart`).
- Un estado «reproduciendo» de hace más de 6 h se ignora; al salir del reproductor o del grupo se borra.
- Es la única parte del grupo que habla con el servicio durante la reproducción, y solo en esos momentos.

### Reglas de seguridad

El archivo listo para pegar es `docs/dev/grupos.rules`. En claro:

1. Nada sin identidad.
2. `owners`: una identidad lleva **un grupo** como mucho; se libera al borrarlo, al traspasarlo o al
   perderlo.
3. `invites`: leer **una** por su id, nunca listar. La general, solo quien lleva el grupo y 7 días como
   mucho. La de aparato, cualquier miembro, con **su** persona y 10 min como mucho; la borra quien entra con
   ella. Una invitación de quien ya no es miembro no vale, y la general solo vale si es de quien lleva el
   grupo **ahora**: al traspasarlo deja de servir, y quien lo lleva ahora puede borrarla.
4. `groups/{g}`: después de crearlo solo cambian los contadores (en la misma escritura en que **un** aparato
   entra o sale, diciendo cuál sale), quién lo lleva (traspaso, o recogida si no da señal; se apunta
   cuándo) o el nombre cifrado (quien lo lleva, una vez por minuto). Al entrar no se puede tocar nada más
   que los contadores. Se borra solo cuando queda un aparato, y llevándose su cabecera.
5. `persons/{p}`: nace con su primer aparato; suma con invitación de aparato o abriendo el candado; resta
   cuando sale uno de sus aparatos; desaparece con el último. Máximo 4.
6. `members/{uid}`: leer si soy miembro. **Crear** solo el mío, por una de las tres vías de arriba y sin
   veto. **Actualizar** solo el mío, sin cambiar de persona. **Borrar**: el mío, otro de mi misma persona, o
   cualquiera si llevo el grupo.
7. Cada documento: `blob` ≤ 200 kB (4 kB la cabecera), `at` = hora del servidor y **una escritura por
   minuto** como mucho. Borrar lo propio para volver a crearlo espera lo mismo (salvo al salir).
8. `watch/{uid}`: leer si soy miembro; escribir solo el mío, como mucho cada 5 s, y retirarlo con la misma
   espera; se borra al salir.
9. `banned`: solo quien lleva el grupo; cada cual puede leer **su** veto, para saber por qué no entra.

Las reglas no pueden limitar por IP ni por ritmo. Google limita por su cuenta las identidades nuevas a 100
por hora y por IP.

## 6. Cuota: la cuenta y el diseño a prueba de cuota

Límites del plan gratuito (documentación oficial, enero de 2027): 50 000 lecturas, 20 000 escrituras y
20 000 borrados al día; 1 GiB guardado; 10 GiB de salida de red al mes; documento de 1 MiB. Se renuevan
hacia la medianoche del Pacífico (02:00–03:00 en Lima). Una consulta vacía cuesta 1 lectura y una regla que
consulta otro documento, 1 más.

### Lo que gasta un miembro activo al día

Objetivo del equipo: **≤ 50 lecturas y ≤ 8 escrituras**. Medido en
`test/services/groups/group_service_test.dart` («un día normal en un grupo de cinco») contra el servicio en
memoria, que cobra como cobra Firestore (una consulta vacía, 1; la regla que comprueba que soy miembro, 1 más
por petición):

| | Lecturas | Escrituras |
|---|---|---|
| Consulta de novedades sin nada nuevo | 2 | — |
| Cada documento que cambió otro miembro | 1 | — |
| Subir un cambio mío (pausar o terminar un título, recomendar) | 1 | 1 |
| Saber si alguien salió (cada 6 h, o al abrir «Miembros») | 1 | — |

### Ahorro, de serie

- **Lecturas por cambio:** la consulta pide solo los documentos escritos después del último visto.
- **Documento partido:** cabecera, avances y lista van aparte; un avance nuevo no obliga a bajar la lista.
- **Subir no es leer:** al pausar se sube lo mío; si se leyó hace menos de 10 min no se vuelve a preguntar.
- **Quién está:** el grupo lleva un número que cambia cuando alguien entra o sale. Mientras no cambie, no
  se relee a nadie.
- **Ritmo:** poco después de abrir la app; cada 5 min con la pantalla del grupo abierta y cada 15 min en el
  resto; **nunca mientras se reproduce** ni en segundo plano.
- **Escrituras agrupadas:** un cambio espera 5 s de calma (30 s con el reproductor abierto) y el mismo
  documento no sube dos veces en un minuto (también lo exigen las reglas); sin cambios no se sube.
- **Caché local:** lo último conocido de cada miembro está en el aparato; las pantallas no leen del servicio.

### Presupuesto y contadores

- La app cuenta sus propias lecturas y escrituras del día (día del Pacífico, como la cuota):
  `GroupService.usage`. Es el gasto de **este aparato**; el total solo se ve en la consola de Firebase.
- **Presupuesto por aparato:** 50 lecturas y 8 escrituras al día. Agotado, la app deja de consultar sola;
  lo que pide el usuario (abrir la pantalla, recomendar) sigue hasta un tope absoluto de 150 y 24. Ningún
  aparato, ni uno con un fallo, puede gastar la cuota de todos.
- **Por grupo** no hace falta más tope: son 16 aparatos como mucho, cada uno con su presupuesto.

### Al agotarse la cuota del servicio

- El servicio rechaza la petición (la documentación dice que «bloquea el acceso»; el código exacto no lo
  precisa: el cliente trata igual un 429 y un `RESOURCE_EXHAUSTED`).
- La app **no manda ni una petición más** hasta la renovación: medianoche del Pacífico más un margen al
  azar de 5 a 25 min, para no llegar todos a la vez. Entonces hace **un** intento; si sigue agotada, espera
  otro día. Se recuerda aunque se cierre la app. `GroupService.quotaUntil` da la hora para el aviso.
- El usuario ve, solo en las pantallas del grupo: «Se alcanzó el límite de hoy. Tu grupo se pondrá al día
  hacia las {hora}; no se pierde nada.» Todo lo demás funciona igual.
- **No se pierde nada:** lo local manda y sube después; la fusión no depende del orden.
- Crear, invitar y unirse dicen lo mismo sin gastar, y el mismo código sirve al día siguiente.

### Pasar al plan de pago

No exige cambiar la app ni publicar versión: mismo proyecto, misma clave, mismas reglas. Al activar Blaze la
cuota diaria deja de cortar y se paga lo que la exceda (precio por defecto verificado: 0,03 $ por 100 000
lecturas, 0,09 $ por 100 000 escrituras, 0,12 $ por GiB de salida pasados 10). A 50 lecturas y 8 escrituras por
miembro: ~4 000 activos al día ≈ 5 $/mes; ~40 000 ≈ 65 $/mes. Las alertas de presupuesto de Google avisan, no cortan.

### Abuso en un producto público

- Acotado por las reglas: tamaño de cada documento, 8 personas y 16 aparatos, un grupo por identidad,
  invitaciones de 7 días. Acotado por Google: 100 identidades nuevas por hora y por IP.
- **No acotado:** alguien con la clave pública puede gastar lecturas a propósito y dejar el servicio sin
  cuota ese día. No puede leer ni borrar nada de nadie.
- **Ritmos que las reglas no pueden imponer** (no guardan memoria de lo que ya no existe): crear y anular
  invitaciones, vetar y retirar vetos, crear y borrar un grupo, entrar y salir. Cada una de esas vueltas le
  cuesta a quien la da sus propias peticiones y solo gasta cuota de escrituras del día (20 000); no toca
  datos de otros. Lo que sí tiene ritmo: cada documento de un aparato (1 por minuto, también borrando y
  volviendo a crear), el estado de «ver a la vez» (cada 5 s) y el nombre del grupo (1 por minuto).
- **App Check no es viable sin SDK:** sus proveedores (Play Integrity) viven en el SDK de Firebase y en los
  servicios de Google Play, y el proveedor propio exige un servidor con el Admin SDK, que no tenemos.
- Si el abuso llegara a darse: Blaze con alerta (el coste de un ataque de lecturas es de céntimos por
  millón) o el porte a Cloudflare, donde el límite por IP es código nuestro.

## Pasos del dueño y región

En `docs/dev/grupos-pasos-del-dueno.md`: guía para el teléfono, reglas listas para pegar, los dos valores
que hay que mandar, cómo comprobarlo y cómo ver el uso. Región recomendada para Perú: `us-east1`.

## 7. Qué falta para lo real

- Compilar con los dos valores (`--dart-define=GRUPOS_PROJECT_ID`, `GRUPOS_API_KEY`).
- Prueba en dos aparatos reales con proveedores distintos.
- **Invitaciones caducadas:** se acumulan si nadie las retira. Política de caducidad (TTL) de Firestore en el
  grupo de colecciones `invites`, campo `exp` (ya es su fecha de caducidad). No toca código ni reglas. La
  activa el dueño (guía, §9).
- **Grupos abandonados del todo:** si todos desinstalan sin salir, sus documentos se quedan (unos 20–50 kB por
  grupo; caben más de 20 000 en el gigabyte gratuito). No se pueden borrar desde la app, y el TTL no sirve
  para esto: exige una fecha de caducidad en cada documento, no borra en cascada, y los documentos de un
  grupo vivo pasan meses sin reescribirse (renovarlos costaría escrituras de todos los aparatos, y un fallo
  borraría datos en uso). Se limpian a mano con la sesión de administración, cada 3–6 meses, con este
  criterio: **la cabecera de quien lleva el grupo (`groups/{g}/members/{owner}`, campo `at`) no existe o
  tiene más de 180 días.** Es inequívoco: quien lo lleva da señal cada 7 días y cualquier otro miembro
  activo recoge el grupo a los 46; 180 días sin señal es que ningún aparato sincroniza desde hace más de
  cuatro meses. Se borra `groups/{g}` con sus subcolecciones (`members`, `persons`, `watch`, `banned`) y
  `owners/{owner}`. Quien vuelva después ve «el grupo ya no existe» y conserva su historial local.
  No activar el borrado automático de cuentas anónimas de Authentication: borraría identidades en uso.
- Texto de privacidad (`docs/PRIVACIDAD.md`) cuando se encienda de verdad. Debe decir lo que dice el
  apartado «Cifrado» sin redondear: el contenido va cifrado, pero Google ve metadatos (quién está con quién,
  cuándo, desde qué IP) y el servicio puede quedarse sin cuota un día por abuso de terceros. Nada de
  «nadie más puede verlo» ni de cifrado «frente al operador» en términos absolutos.
- **Títeres, cierre pendiente:** no guardar en la cabecera el identificador de la invitación exige que las
  reglas lo lean de otro documento que los miembros no puedan leer (un documento más por aparato, y una
  escritura más al entrar y al salir). No es trivial y no está hecho; el riesgo que queda está en «Cifrado».

## Cómo se prueba

| Qué | Dónde | Cuándo corre |
|---|---|---|
| Lógica del grupo (fusión, seguir, lista, presupuesto, cuota, privacidad) con 2–5 aparatos | `test/services/groups/group_service_test.dart`, sobre `MemoryGroupBackend` | siempre |
| El contrato del servicio, idéntico para tres implementaciones: memoria, cliente REST contra Firestore simulado, y lo mismo por red en 127.0.0.1 | `group_backend_contract.dart`, `group_backend_test.dart` | siempre |
| Cuándo se sincroniza sola la app | `group_scheduler_test.dart` | siempre |
| Un miembro con un cliente modificado, cortes de red a medias, reloj del aparato | `group_hostile_test.dart` | siempre |
| **Las reglas de verdad** con el cliente de verdad | `group_real_rules_test.dart` | solo a mano |

`tool/fake_grupos/fake_firestore.dart` repite las reglas a mano. Para que no se aparte de las publicadas, el
guion de reglas (`group_rules_scenario.dart`: un grupo de principio a fin, lo que intentaría un cliente
modificado, los topes y la caducidad) es **uno solo** y corre en dos sitios: siempre, contra el simulador
(`group_backend_test.dart`), y a mano contra el emulador oficial y el proyecto real. Lo que depende de
que pasen semanas (recoger un grupo a los 45 días) también corre en el emulador: la prueba atrasa las fechas
con el acceso de administración del propio emulador. Si uno de los dos deja
de decir lo mismo, falla. Cada cambio en `grupos.rules` se pasa por el emulador oficial antes de publicarlo:

```sh
# Una vez, en una carpeta fuera del repositorio (no pide cuenta; necesita Node y Java 25):
npm install firebase-tools
cp <repo>/docs/dev/grupos.rules firestore.rules
echo '{"firestore":{"rules":"firestore.rules"},"emulators":{"auth":{"host":"127.0.0.1","port":9099},
  "firestore":{"host":"127.0.0.1","port":8080},"ui":{"enabled":false},"singleProjectMode":true}}' > firebase.json
node_modules/.bin/firebase emulators:start --only auth,firestore --project demo-rensi-grupos

# Y en el repositorio:
GRUPOS_EMULADOR=1 flutter test test/services/groups/group_real_rules_test.dart
```

Un proyecto `demo-*` no existe en Google: el emulador no sale de este equipo.

Contra el proyecto real, la misma prueba con `GRUPOS_REAL=1 GRUPOS_PROJECT_ID=… GRUPOS_API_KEY=…`: un grupo de
principio a fin y el guion del cliente modificado, con unas nueve identidades, y borra todo lo que crea
(documentos e identidades; falla si queda algo). Lo que gasta lo dice al terminar. De tarde en tarde y
nunca en la suite.

Para la app de pruebas: `dart tool/fake_grupos/serve.dart` y `qa_base_grupos` apuntando a él.
