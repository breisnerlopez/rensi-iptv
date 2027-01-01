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

/// Claves, secretos y tablas del flujo «qa».
/// Cómo se añade uno: lib/repositories/prefs/README.md
const qaPrefs = PrefsFragment(
  'qa',
  keys: [
    qaLavf,
    qaEntrelazadoFiltro,
    qaFreeMb,
    qaVodCacheSecs,
    qaVodHold,
    qaVodDonate,
    PrefKey<String>(
      'qa_seed_file_done',
      defaultValue: '',
      scope: PrefScope.device,
      reason: 'marca de la app de pruebas: qué datos de ensayo ya cargó',
    ),
  ],
);
