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

/// Pista de cadencia del plano de vídeo: vacío (la del vídeo), `off` o `30`.
/// Ver `qa_cadencia.dart`.
const qaPlaneHintPref = PrefKey<String>(
  'qa_plane_hint',
  defaultValue: '',
  scope: PrefScope.device,
  reason: 'solo la app de pruebas: opciones que se están midiendo',
);

/// Opciones de mpv de más (`clave=valor,…`, lista cerrada en
/// `qa_cadencia.dart`).
const qaMpv = PrefKey<String>(
  'qa_mpv',
  defaultValue: '',
  scope: PrefScope.device,
  reason: 'solo la app de pruebas: opciones que se están midiendo',
);

/// Cada cuántos milisegundos se mira el tipo (I/P/B) de la imagen en pantalla
/// para el registro de cadencia; 0 = no se mira. Ver `qa_cadencia.dart`.
const qaFrameTypesMs = PrefKey<int>(
  'qa_frame_types_ms',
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
    qaPlaneHintPref,
    qaMpv,
    qaFrameTypesMs,
    PrefKey<String>(
      'qa_seed_file_done',
      defaultValue: '',
      scope: PrefScope.device,
      reason: 'marca de la app de pruebas: qué datos de ensayo ya cargó',
    ),
  ],
);
