# Rensi IPTV: política de privacidad

Última actualización: 31 de diciembre de 2026 · [English](../PRIVACY_POLICY.md)

Esta política describe Rensi IPTV 2.24 y posteriores. Trakt, Google Drive y cualquier otra cuenta son opcionales y están apagados hasta que los conectas.

Rensi IPTV es un reproductor de código abierto para Android TV, Google TV y Android.
Reproduce las listas que tú añades; no incluye contenido.

## En resumen

- Rensi no tiene servidores ni cuentas de usuario propias. Su desarrollador no recibe
  tus datos.
- No hay analítica, ni publicidad, ni envío automático de errores.
- Tus datos se guardan en tu aparato. Solo salen de él hacia los servicios que se
  describen abajo.
- Google Drive y Trakt son opcionales y están apagados hasta que los conectas.

## Qué se guarda en tu aparato

- **Tus listas**: direcciones, usuarios y contraseñas, el catálogo descargado y la guía
  de TV.
- **Tu actividad**: historial y por dónde vas, favoritos, Mi lista, recordatorios,
  búsquedas recientes y ajustes. «Tu año» y las sorpresas se calculan en el aparato
  con ese historial cada vez que los abres: no guardan nada más y nada sale de él.
- **Las cuentas y claves que añades**: sesiones de Trakt y de Google, y tu propia clave
  de TMDB o de OpenSubtitles.
- **Archivos**: vídeos y subtítulos descargados, imágenes, copias de seguridad y un
  registro de diagnóstico de hasta 2 MB.

Los usuarios, las contraseñas, las sesiones, las claves y el PIN parental van en el
almacén seguro del sistema, igual que la dirección de cada lista. Las direcciones de las
guías de TV, y las de los vídeos de una lista M3U, también pueden llevar dentro tus
credenciales: esas están en el almacenamiento privado de la app, que otras apps no pueden
leer pero que Rensi no cifra. Rensi queda fuera de la copia en la nube y del paso de datos
entre aparatos de Android.

## Qué sale de tu aparato, a quién y cuándo

Todo servidor al que se conecta la app puede ver tu dirección IP, como en cualquier
conexión a internet. Cada servicio aplica su propia política de privacidad.

### El proveedor de tu lista

Rensi se conecta directamente a los servidores que tú pones (listas, guías y copias que
restauras desde una dirección web) para descargar el catálogo, la guía y las carátulas,
y para reproducir. El proveedor recibe tus credenciales y las peticiones de lo que ves.
Las listas también pueden apuntar a imágenes o vídeos de otros servidores. Muchos
proveedores no ofrecen HTTPS: con ellos ese tráfico, credenciales incluidas, va sin
cifrar.

### TMDB (carátulas y fichas)

Para enseñar carátulas, sinopsis, reparto y recomendaciones, Rensi envía a
[TMDB](https://www.themoviedb.org/privacy-policy) títulos, años o identificadores de
películas y series de tus listas, de tu actividad o de los vídeos que importas, lo que
escribes al buscar y el idioma de la app. No envía tu nombre, tus credenciales ni la
dirección de tus listas. Si eliges vídeos de Google Drive, también se buscan los títulos
que salen del nombre de esos archivos. Es parte del funcionamiento de la app y hoy no
hay un ajuste para apagarlo.

### GitHub (actualizaciones)

De fábrica, una vez al día, Rensi pregunta a GitHub si hay una versión nueva. Puedes
cambiarlo a cada semana o a nunca. La versión nueva solo se descarga si tú lo pides.

### Trakt (opcional)

Solo si conectas tu cuenta:

- **Se envía a Trakt**: qué películas y episodios empiezas, pausas y terminas, con el
  avance y la fecha; lo que marcas como visto o no visto; y lo que añades o quitas de Mi
  lista. Antes de subir lo que ya había en el aparato, Rensi te lo enseña y te pregunta.
- **Se lee de Trakt**: tu nombre de usuario, lo visto, por dónde vas y tu lista de
  seguimiento.
- **No se envía nunca**: la TV en vivo, lo que ves en modo incógnito y los títulos de
  categorías ocultas, bloqueadas o de adultos.

Si apagas «Enviar a Trakt lo que veo» en Ajustes → Trakt, Rensi solo recibe: no envía
actividad a tu cuenta, y lo que veas mientras tanto no se envía después. Si ya tenías la
cuenta conectada en la 2.24.0 con «Registrar lo que veo» apagado, al actualizar a la
2.24.1 o posterior Rensi se queda en solo recibir. Cada tipo de sincronización se puede
apagar también por separado. «Desconectar» borra la
sesión del aparato y pide a Trakt que la anule. Lo ya enviado sigue en tu cuenta de
Trakt, donde puedes borrarlo. Consulta la
[política de privacidad de Trakt](https://trakt.tv/privacy).

### Google Drive (opcional)

Solo si conectas tu cuenta. Son dos permisos distintos:

1. **Copias de seguridad** (`drive.file`): Rensi solo puede ver y gestionar los archivos
   que ella misma crea. Guarda las copias, con el nombre de tu aparato, en una carpeta
   «Rensi IPTV» de tu Drive. La copia automática en Drive está apagada hasta que la
   enciendes. Una función opcional en vista previa sincroniza favoritos, Mi lista,
   historial y ajustes entre tus aparatos con un archivo de esa carpeta. Ese archivo va
   sin cifrar y no lleva credenciales ni direcciones de listas.
2. **Tus vídeos**: `drive.file`, limitado a los vídeos y carpetas que eliges en el
   selector de Google, o, si lo prefieres, `drive.readonly`, que permite a Rensi leer todo
   tu Drive. Se usa para listar y reproducir tus vídeos y sus subtítulos. Nunca los
   cambia ni los borra, aunque el permiso `drive.file` de Google lo permitiría
   técnicamente con lo que eliges. Ver carpetas enteras
   requiere el permiso de lectura de todo tu Drive (`drive.readonly`), que solo se pide
   si lo eliges.

Rensi también lee el correo o el nombre de la cuenta conectada para enseñarte cuál está
en uso.

**Uso de los datos de Google.** Los datos de Google se usan solo para esas funciones. Se
guardan en tu aparato y no se envían al desarrollador, no se venden, no se usan para
publicidad ni para entrenar modelos de inteligencia artificial, y ninguna persona los
lee. Lo único derivado de ellos que llega a terceros es el título de un vídeo, sacado del
nombre de su archivo: a TMDB para buscar su carátula y, solo si los usas, a Trakt (lo que
ves) y a OpenSubtitles (búsqueda de subtítulos).

El uso que hace Rensi IPTV de la información recibida de las API de Google, y su
transferencia a cualquier otra app, cumplirá la
[Política de Datos de Usuario de los Servicios de API de Google](https://developers.google.com/terms/api-services-user-data-policy),
incluidos los requisitos de Uso Limitado.

«Desvincular» quita el permiso de ese aparato. Para retirarlo en todos, usa «Desconectar
todos» en Rensi o [tu cuenta de Google](https://myaccount.google.com/permissions). Tus
archivos siguen en tu Drive hasta que los borres.

### OpenSubtitles (opcional)

Si la búsqueda de subtítulos en línea está disponible y la usas, OpenSubtitles.com recibe
el título o el identificador, la temporada, el episodio y los idiomas de subtítulos.

### El asistente (opcional)

Está apagado hasta que pones tu propia clave de DeepSeek o de ChatGPT (OpenAI) en
Ajustes → Cuentas → Asistente. Cuando le pides algo, Rensi envía al servicio que elegiste
solo lo que hace falta para contestar esa petición, de esta lista:

- tu petición, tal como la dices o la escribes;
- de tu catálogo: títulos, géneros, años, notas, idioma y duración, y la ficha de un
  título cuando se consulta (sinopsis, reparto, director y fecha de estreno);
- nombres de categorías de tu lista, hasta 60. Los pone tu proveedor;
- lo que has visto y por dónde vas, el último episodio visto de una serie, lo guardado en
  Mi lista y los títulos de tu lista de deseos;
- el nombre y el valor de tus ajustes, salvo los del control parental, que no se envían;
- cuántas listas tienes y de qué tipo, nunca su nombre;
- el idioma de la app, si es una TV o un teléfono, y la fecha.

Lo que has ocultado o protegido con PIN (categorías, canales y sus títulos) no se envía
nunca, tampoco después de dar el PIN: el PIN deja verlo en la pantalla, no mandarlo
fuera. No se envían la dirección de tu lista, tu usuario, tu contraseña, el nombre de la
lista, las direcciones de los vídeos ni tu PIN. Tus últimas peticiones (hasta 6) se
guardan solo en el aparato para repetirlas, no van en la copia de seguridad y se borran
con «Borrar conversación»; las respuestas no se guardan. Al poner la clave con el
teléfono, va a la TV por la red de tu casa sin cifrar dentro de esa red. El contador de peticiones del día se queda
en el aparato. La clave se guarda solo en ese aparato, no va en las copias de seguridad
ni en el diagnóstico, y puedes quitarla cuando quieras. El servicio cobra su uso aparte y trata
lo recibido según su propia política:
[DeepSeek](https://www.deepseek.com/privacy) u [OpenAI](https://openai.com/policies/privacy-policy).

### La red de tu casa

- **Enviar a la TV**: el teléfono encuentra y maneja tu TV directamente por la red local,
  sin pasar por internet. Una TV que acepta envíos anuncia en esa red su nombre, un
  identificador y su dirección local. El teléfono le manda qué reproducir, incluida la
  dirección del vídeo, que puede llevar tus credenciales. La conexión de control va
  cifrada; un archivo de vídeo que se envía desde el propio teléfono, no.
- **Historial entre tus aparatos**: cuando se conectan un teléfono y una TV emparejados,
  se pasan por esa conexión cifrada qué películas y episodios has empezado y por dónde
  vas, para seguir en cualquiera de los dos. Desde la versión 2.24.2, ni el teléfono ni la
  TV incluyen los títulos de categorías ocultas, bloqueadas o de adultos. En la 2.24.1 y
  anteriores el teléfono sí los incluye. Lo que una TV recibió antes sigue en ella hasta
  que lo borres, por ejemplo borrando el historial en esa TV.
- **Seguir viendo sin el teléfono**: apagado de fábrica. Si lo enciendes y lo aceptas para
  una TV, esa TV guarda las credenciales de tu proveedor en su almacén seguro. Puedes
  hacer que las olvide; la TV las borra la próxima vez que el teléfono se conecte.
- **Configurar, pasar copias y sacar informes con un código QR**: la app abre una página
  temporal en tu red local mientras la pantalla está abierta. Esa página va sin cifrar:
  úsala en una red de confianza.

### El sistema de tu aparato y otras apps

- En Android TV, Rensi puede publicar en la pantalla de inicio títulos y carátulas de tus
  listas y lo que estabas viendo. Se apaga en Ajustes. Los títulos también aparecen en la
  búsqueda del sistema. Lo oculto y lo bloqueado queda fuera.
- La búsqueda por voz pide el permiso del micrófono solo cuando la inicias; si no la usas,
  no se pide. Quien escucha y pasa tu voz a texto es el servicio de voz de tu aparato
  (normalmente el de Google), según su propia política, y puede enviar el audio a sus
  servidores. Rensi no recibe, graba ni guarda el audio: recibe solo el texto y lo trata
  como el que escribes en la búsqueda.
- Al pulsar Tráiler, Rensi pregunta a YouTube (Google) si el vídeo sigue existiendo,
  enviando solo el identificador del vídeo, y después abre YouTube con ese vídeo o con
  una búsqueda del título y el año.
- Al abrir un tráiler, compartir algo o reproducir en otra app, esa app recibe lo que
  necesita; un reproductor externo recibe la dirección del vídeo, que puede llevar tus
  credenciales.
- El permiso del estado del teléfono solo sirve para pausar el envío durante una llamada.
  Rensi no lee números ni el registro de llamadas.

## Copias de seguridad

| Copia | Qué lleva |
|---|---|
| Con contraseña (en el aparato o en Drive) | Listas con sus credenciales, ajustes, favoritos, historial, recordatorios, la sesión de Trakt, tus claves y un resumen del PIN. Cifrada con AES-256. Sin la contraseña no se puede restaurar |
| En el aparato, sin contraseña | Lo mismo, **sin cifrar**. La app te avisa. Quien abra el archivo puede leer tus credenciales |
| La que sale del aparato sin contraseña (Google Drive, tu teléfono, otra app) | Nombres de las listas, ajustes, favoritos, historial y recordatorios, sin cifrar. No lleva credenciales, sesiones ni PIN |
| «Enviar mi configuración a la TV», del teléfono a una TV emparejada | Lo mismo que una copia con contraseña: listas con sus credenciales, ajustes, favoritos, historial, recordatorios, la sesión de Trakt, tus claves de TMDB y de OpenSubtitles y un resumen del PIN. No pide contraseña: viaja por tu red local cifrada con AES-256, solo cuando tú lo pides, y se guarda en la TV cuando se acepta allí |

El permiso de Google Drive no va en ninguna copia.

Rensi hace cada semana una copia automática en el aparato, sin contraseña, y conserva las
cinco últimas. Viene encendida y se puede apagar. En móviles y TV va a la carpeta
Descargas, salvo que elijas otro sitio, así que **sigue ahí al desinstalar la app** y
pueden leerla otras apps con acceso a esa carpeta. Si Android no deja escribir ahí, va a la
carpeta de la app, que se borra al desinstalar. En algunos aparatos, sobre todo TV, cada
copia de Descargas tiene otra igual, acabada en `.srt`, en la subcarpeta «Para reinstalar»,
para poder encontrarla al volver a instalar.

## Diagnóstico

El registro de diagnóstico se queda en el aparato. Rensi quita de él las credenciales,
servidores y direcciones que conoce al escribirlo. Un informe solo sale si tú lo exportas
o lo abres en GitHub, donde las incidencias son públicas: léelo antes de publicarlo.

## Control parental y menores

El PIN bloquea categorías y ajustes en el aparato. Se guarda como un resumen con sal,
nunca el número. Es una barrera para casa, no un cifrado fuerte. Si lo olvidas, la salida
es borrar los datos de la app.

Rensi no está dirigida a menores de 13 años. El desarrollador no recoge a sabiendas datos
de menores ni de nadie.

## Cómo borrar tus datos

- **Una lista**: al borrarla se borran también sus credenciales, catálogo, historial,
  favoritos y descargas.
- **El historial**: Ajustes → Borrar todo el historial.
- **Trakt y Google Drive**: desconéctalos en Ajustes. Lo que ya esté en esos servicios se
  borra en ellos.
- **Todo lo del aparato**: borra los datos de la app en los ajustes de Android o
  desinstala Rensi. Después borra las copias e informes que guardaste fuera de la app,
  también la carpeta «Rensi» de Descargas.

El desarrollador no tiene datos tuyos, así que por ese lado no hay nada que pedir ni que
borrar.

## Cambios y contacto

Los cambios se publican en este archivo con su fecha; su
[historial](https://github.com/breisnerlopez/rensi-iptv/commits/main/docs/PRIVACIDAD.md)
es público. Para dudas, [abre una incidencia](https://github.com/breisnerlopez/rensi-iptv/issues).
Las incidencias son públicas: no pongas contraseñas ni direcciones de listas.

## Avisos de terceros

Los avisos legales van en inglés, tal como los piden estos servicios:

This product uses the TMDB API but is not endorsed or certified by TMDB.

Rensi IPTV uses Trakt but is not endorsed or certified by Trakt.
