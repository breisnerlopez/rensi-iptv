import 'pref_key.dart';

/// Opciones de más para el demuxer de mpv, para medir en una TV cuáles abren antes.
const qaLavf = PrefKey<String>(
  'qa_lavf',
  defaultValue: '',
  scope: PrefScope.device,
  reason: 'solo la app de pruebas: opciones que se están midiendo',
);

/// Con un canal entrelazado por copia (`InterlacedCopy`), qué sombreador quita
/// el peine: vacío (ninguno), `mezcla` o `campo`. Para comparar en una TV.
const qaEntrelazadoFiltro = PrefKey<String>(
  'qa_entrelazado_filtro',
  defaultValue: '',
  scope: PrefScope.device,
  reason: 'solo la app de pruebas: opciones que se están midiendo',
);

/// Espacio libre FINGIDO, en MB, para probar el retroceso en directo con poco
/// sitio en una TV o un emulador (`qa_pref 'qa_free_mb=900'`); negativo = el
/// de verdad. Solo lo lee la app de pruebas.
const qaFreeMb = PrefKey<int>(
  'qa_free_mb',
  defaultValue: -1,
  scope: PrefScope.device,
  reason: 'solo la app de pruebas: espacio libre fingido',
);

/// Remedio de la cadencia del directo (`live_cadence.dart`): vacío (el de
/// fábrica), `nada`, `copia`, `ritmo` o `retemporiza`.
const qaCadenceRemedy = PrefKey<String>(
  'qa_cadence_remedy',
  defaultValue: '',
  scope: PrefScope.device,
  reason: 'solo la app de pruebas: opciones que se están midiendo',
);

/// Almacén FINGIDO para probar «Dónde guardar el retroceso»
/// sin un USB (`qa_pref 'qa_store=s:presente+fat32'`). Palabras, separadas
/// por `+` (`qa_pref` parte por comas): `presente` (hay un «USB» de mentira, una carpeta de la app),
/// `ausente` (no hay ninguno, ni los de verdad), `lento` (la sonda de
/// velocidad lo da por lento), `sin_huecos` (no devuelve trozos, como
/// exFAT), `fat32` (sin trozos y 4 GB por archivo), `adoptado` (la app vive
/// en un USB adoptado). Vacío = lo de verdad. Solo lo lee la app de pruebas.
const qaStore = PrefKey<String>(
  'qa_store',
  defaultValue: '',
  scope: PrefScope.device,
  reason: 'solo la app de pruebas: almacén fingido',
);

/// Tope FINGIDO del archivo del retroceso, en MB, para ver el reinicio
/// controlado en minutos y no en horas (`qa_pref qa_store_cap_mb=60`); 0 = el
/// de verdad. Solo lo lee la app de pruebas.
const qaStoreCapMb = PrefKey<int>(
  'qa_store_cap_mb',
  defaultValue: 0,
  scope: PrefScope.device,
  reason: 'solo la app de pruebas: tope fingido del archivo',
);

/// Segundos que mpv lee por delante en cine y series (`VodCache`), para medir
/// 20/30/60 en una TV sin recompilar (`qa_pref qa_vod_cache_secs=30`); 0 = los
/// de fábrica. Vale desde el siguiente título. Solo lo lee la app de pruebas.
const qaVodCacheSecs = PrefKey<int>(
  'qa_vod_cache_secs',
  defaultValue: 0,
  scope: PrefScope.device,
  reason: 'solo la app de pruebas: opciones que se están midiendo',
);

/// Arranque retenido en cine y series (`qa_pref qa_vod_hold=1`): no pinta hasta
/// tener 3 s y, sin datos, para en vez de ir a tirones. Solo la app de pruebas.
const qaVodHold = PrefKey<int>(
  'qa_vod_hold',
  defaultValue: 0,
  scope: PrefScope.device,
  reason: 'solo la app de pruebas: opciones que se están midiendo',
);

/// Cine y series (`qa_pref qa_vod_donate=1`): mpv vuelve a prestar a lo ya
/// visto lo que no usa por delante, como antes, para comparar la memoria en
/// una TV. Solo la app de pruebas.
const qaVodDonate = PrefKey<int>(
  'qa_vod_donate',
  defaultValue: 0,
  scope: PrefScope.device,
  reason: 'solo la app de pruebas: opciones que se están midiendo',
);

/// Cine y series (`qa_pref qa_vod_resume_key=1`): al abrir retomando, la imagen
/// sale desde la imagen clave anterior al punto guardado (hasta unos 10 s antes)
/// en vez de en el punto exacto, que obliga a bajar y descodificar todo ese
/// tramo antes de pintar. Para medir en una TV cuánto se gana. Solo la app de
/// pruebas.
const qaVodResumeKey = PrefKey<int>(
  'qa_vod_resume_key',
  defaultValue: 0,
  scope: PrefScope.device,
  reason: 'solo la app de pruebas: opciones que se están midiendo',
);

/// Enciende «Grabar» (1) en la app de pruebas, para validarla en aparatos: la
/// función sale apagada de fábrica (`RecordingGate`).
const qaGrabar = PrefKey<int>(
  'qa_grabar',
  defaultValue: 0,
  scope: PrefScope.device,
  reason: 'solo la app de pruebas: enciende una función aún oculta',
);

/// Enciende el relevo HLS (1) en la app de pruebas, para validarlo en aparatos:
/// sale apagado de fábrica (`LiveRelay.hls`, `HlsRelaySwitch`). Se lee al
/// arrancar: cambiarla exige reiniciar la app.
const qaRelevoHls = PrefKey<int>(
  'qa_relevo_hls',
  defaultValue: 0,
  scope: PrefScope.device,
  reason: 'solo la app de pruebas: enciende una función aún oculta',
);

/// Claves, secretos y tablas del flujo «qa».
/// Cómo se añade uno: lib/repositories/prefs/README.md
const qaPrefs = PrefsFragment(
  'qa',
  keys: [
    qaLavf,
    qaEntrelazadoFiltro,
    qaFreeMb,
    qaCadenceRemedy,
    qaStore,
    qaStoreCapMb,
    qaVodCacheSecs,
    qaVodHold,
    qaVodDonate,
    qaVodResumeKey,
    qaGrabar,
    qaRelevoHls,
    PrefKey<String>(
      'qa_seed_file_done',
      defaultValue: '',
      scope: PrefScope.device,
      reason: 'marca de la app de pruebas: qué datos de ensayo ya cargó',
    ),
  ],
);
