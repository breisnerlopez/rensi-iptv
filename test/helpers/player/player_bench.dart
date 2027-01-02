// Banco de pruebas del reproductor: monta el PlayerWidget REAL dentro de una
// ruta, con el motor falso de `fake_player.dart`, y lo maneja como el mando.
//
// Solo mira lo OBSERVABLE (textos, widgets, foco, órdenes al motor), nunca los
// campos privados de `_PlayerWidgetState`, para que los tests sigan valiendo sin
// tocarlos cuando el archivo se parta en piezas.
//
// Detalle importante: el reproductor mide varias cosas con `DateTime.now()` y
// `Stopwatch`, que `flutter_test` NO falsea. Los `Timer` sí son falsos. Por eso
// hay [PlayerBench.avanza] (tiempo falso) y [PlayerBench.esperaReal].

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:media_kit/media_kit.dart' hide PlayerState, Playlist;
import 'package:meta/meta.dart';
import 'package:rensi_iptv/design/design.dart' show RensiButton;
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/live_stream.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/mpv_properties.dart';
import 'package:rensi_iptv/services/player_state.dart';
import 'package:rensi_iptv/services/watch_history_service.dart';
import 'package:rensi_iptv/utils/app_themes.dart';
import 'package:rensi_iptv/utils/audio_handler.dart';
import 'package:rensi_iptv/widgets/cast/pause_info_panel.dart';
import 'package:rensi_iptv/widgets/channel_number_overlay.dart';
import 'package:rensi_iptv/widgets/player/player_result.dart';
import 'package:rensi_iptv/widgets/player-buttons/back_button_widget.dart';
import 'package:rensi_iptv/widgets/player/controls/player_links.dart';
import 'package:rensi_iptv/widgets/player/controls/tv_player_controller.dart';
import 'package:rensi_iptv/widgets/player/controls/tv_player_controls.dart';
import 'package:rensi_iptv/widgets/player/controls/tv_player_parts.dart';
import 'package:rensi_iptv/widgets/player_widget.dart';
import 'package:wakelock_plus/wakelock_plus.dart' as wl;

import '../../integration/harness.dart' as h;
import '../../integration/player_e2e_support.dart' show FakeWakelock;
import 'fake_player.dart';

export 'fake_player.dart';

// ---------------------------------------------------------------------------
// Teclas
// ---------------------------------------------------------------------------

/// Teclas del mando. Las trece primeras existen en el mando real de la TV de
/// referencia; el resto solo en otros mandos o en teclados.
enum Tecla {
  arriba(LogicalKeyboardKey.arrowUp),
  abajo(LogicalKeyboardKey.arrowDown),
  izq(LogicalKeyboardKey.arrowLeft),
  der(LogicalKeyboardKey.arrowRight),
  ok(LogicalKeyboardKey.select),
  okLargo(LogicalKeyboardKey.select),
  atras(LogicalKeyboardKey.goBack, PhysicalKeyboardKey.escape),
  menu(LogicalKeyboardKey.contextMenu),
  canalMas(LogicalKeyboardKey.channelUp),
  canalMenos(LogicalKeyboardKey.channelDown),
  guia(LogicalKeyboardKey.guide, PhysicalKeyboardKey.select),
  // --- Otros mandos ---
  playPausa(LogicalKeyboardKey.mediaPlayPause),
  play(LogicalKeyboardKey.mediaPlay),
  pausa(LogicalKeyboardKey.mediaPause),
  avance(LogicalKeyboardKey.mediaFastForward),
  retroceso(LogicalKeyboardKey.mediaRewind),
  stop(LogicalKeyboardKey.mediaStop),
  siguiente(LogicalKeyboardKey.mediaTrackNext),
  audio(LogicalKeyboardKey.mediaAudioTrack, PhysicalKeyboardKey.keyA),
  info(LogicalKeyboardKey.info),
  letraI(LogicalKeyboardKey.keyI),
  dos(LogicalKeyboardKey.digit2);

  const Tecla(this.logica, [this.fisica]);
  final LogicalKeyboardKey logica;
  final PhysicalKeyboardKey? fisica;
}

// ---------------------------------------------------------------------------
// Contenido de ejemplo
// ---------------------------------------------------------------------------

ContentItem pelicula([String nombre = 'Película']) => ContentItem(
    'http://panel.invalid/pelicula.mkv', nombre, '', ContentType.vod);

/// `n` episodios: `ep1.mkv` «Episodio 1», …
List<ContentItem> episodios([int n = 3]) => [
      for (var i = 1; i <= n; i++)
        ContentItem('http://panel.invalid/ep$i.mkv', 'Episodio $i', '',
            ContentType.series),
    ];

/// `n` canales: `canal1.ts` «Canal 1», …
List<ContentItem> canales([int n = 3]) => [
      for (var i = 1; i <= n; i++)
        ContentItem(
          'http://panel.invalid/canal$i.ts',
          'Canal $i',
          '',
          ContentType.liveStream,
          liveStream: LiveStream(
            streamId: 'http://panel.invalid/canal$i.ts',
            name: 'Canal $i',
            streamIcon: '',
            categoryId: 'c',
            epgChannelId: 'e',
            playlistId: 'm',
          ),
        ),
    ];

/// El reproductor entrega su `Player` aquí antes de abrir nada: es la costura
/// que permite cambiarle el motor sin tocar `lib/`.
class _AudioDePrueba extends MyAudioHandler {
  _AudioDePrueba(this.motor);
  final FakePlayer motor;

  @override
  void setPlayer(Player? player) {
    if (player != null) player.platform = motor;
    super.setPlayer(player);
  }
}

// ---------------------------------------------------------------------------
// Banco
// ---------------------------------------------------------------------------

@isTest
void testReproductor(
  String nombre,
  Future<void> Function(PlayerBench b) cuerpo, {
  bool tv = true,
  Map<String, Object> prefs = const {},
  Timeout? timeout,
}) {
  testWidgets(nombre, (tester) async {
    await h.setUpHarness(prefs: {
      // La pista «Mantén OK» estorbaría en las tablas: ya mostrada 4 veces.
      'ok_hint_shown_count': 4,
      ...prefs,
    }, tv: tv);
    final b = PlayerBench._(tester, tv);
    b._prepara();
    // Los controles táctiles de media_kit leen un InheritedWidget en su
    // `initState`: en modo depuración salta un assert (en la app publicada no) y
    // en su lugar queda un ErrorWidget. Se ignora EXACTAMENTE ese aviso; por eso
    // los gestos propios de media_kit no se pueden probar aquí.
    final original = FlutterError.onError;
    FlutterError.onError = (d) {
      final s = d.exceptionAsString();
      if (s.contains('MaterialVideoControlsTheme') && s.contains('initState')) {
        return;
      }
      original?.call(d);
    };
    try {
      await cuerpo(b);
      await b.cierra();
      // Un desborde o una excepción durante el recorrido es un fallo.
      expect(tester.takeException(), isNull);
    } finally {
      FlutterError.onError = original;
      await h.tearDownHarness();
    }
  }, timeout: timeout);
}

class PlayerBench {
  PlayerBench._(this.t, this.tv);

  final WidgetTester t;
  final bool tv;
  final FakePlayer motor = FakePlayer();

  /// Se pasan al `PlayerWidget`; hay que fijarlos antes de abrir.
  bool receptor = false;
  ValueChanged<PlayerResult>? alAcabar;

  /// Abre con `Route<PlayerResult>`; lo que devuelve queda en [devuelto].
  bool rutaTipada = false;
  Object? devuelto;

  MockStreamHandlerEventSink? _red;

  /// Notifica un cambio de red: `wifi`, `mobile`, `none`…
  Future<void> cambiaRed(String tipo) async {
    _red!.success(<String>[tipo]);
    await asienta();
  }

  /// Cambia la lista activa a una Xtream ficticia. Llamar antes de crear los
  /// `ContentItem`: su URL se calcula en el constructor.
  void usaXtream() => AppState.currentPlaylist = Playlist(
        id: 'm',
        name: 'M',
        type: PlaylistType.xtream,
        url: 'http://panel.invalid',
        username: 'usuario',
        password: 'clave',
        createdAt: DateTime(2026, 1, 1),
      );

  /// Va guardando los datos del evento [nombre] del bus hasta el final.
  List<Object?> escucha(String nombre) {
    final out = <Object?>[];
    final sub = EventBus().on<Object?>(nombre).listen(out.add);
    addTearDown(sub.cancel);
    return out;
  }

  Future<void> emite(String evento, Object? dato) async {
    EventBus().emit(evento, dato);
    await asienta();
  }

  /// Se llama en `setUpAll`.
  static void prepara() => MediaKit.ensureInitialized();

  void _prepara() {
    PlayerLinks.httpStatus = (_, __, ___) async => motor.estadoHttp;
    wl.wakelockPlusPlatformInstance = FakeWakelock();
    GetIt.instance.registerSingleton<MyAudioHandler>(_AudioDePrueba(motor));
    AppState.currentPlaylist = Playlist(
      id: 'm',
      name: 'M',
      type: PlaylistType.m3u,
      createdAt: DateTime(2026, 1, 1),
    );
    MpvProperties.readOverride =
        (_, nombre) async => motor.propiedades[nombre] ?? '';
    addTearDown(() => MpvProperties.readOverride = null);
    PlayerState.currentContent = null;
    PlayerState.queue = null;
    PlayerState.showChannelList = false;
    PlayerState.showVideoInfo = false;
    PlayerState.showVideoSettings = false;
    PlayerState.overlayClosedByBack = false;
    PlayerState.audios = [];
    PlayerState.subtitles = [];
    PlayerState.videos = [];
    t.view.physicalSize = tv ? const Size(1920, 1080) : const Size(780, 1688);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    final m = t.binding.defaultBinaryMessenger;
    const red = EventChannel('dev.fluttercommunity.plus/connectivity_status');
    m.setMockStreamHandler(
        red, MockStreamHandler.inline(onListen: (_, sink) {
      _red = sink;
    }));
    addTearDown(() => m.setMockStreamHandler(red, null));
  }

  /// La app alrededor de [home], con el tema y los textos de verdad.
  /// Idioma y tamaño de letra de la app de la prueba (antes de abrir).
  Locale idioma = const Locale('es');
  double letra = 1;

  Widget app(Widget home) => MaterialApp(
      locale: idioma,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: AppThemes.darkTheme,
      builder: (context, child) => MediaQuery(
        data: letra == 1
            ? MediaQuery.of(context)
            : MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(letra)),
        child: tv
            ? Theme(
                data: AppThemes.applyTvOverrides(Theme.of(context)),
                child: child!)
            : RepaintBoundary(key: h.harnessBoundaryKey, child: child!),
      ),
      home: home,
      );

  /// Abre el reproductor desde una pantalla «INICIO» y espera a que termine la
  /// carga. NO quita el velo de pre-búfer: ver [quitaPrebufer].
  Future<void> abre(
    ContentItem item, {
    List<ContentItem>? cola,
    int? desdeMs,
    bool esperaCarga = true,
  }) async {
    await t.pumpWidget(app(
      Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () async {
                Widget pantalla(BuildContext _) => Scaffold(
                  body: PlayerWidget(
                    contentItem: item,
                    queue: cola,
                    startPositionMs: desdeMs,
                    castReceiver: receptor,
                    onFinished: alAcabar,
                  ),
                );
                devuelto = await Navigator.of(context).push<Object?>(rutaTipada
                    ? MaterialPageRoute<PlayerResult>(builder: pantalla)
                    : MaterialPageRoute<Object?>(builder: pantalla));
              },
              child: const Text('INICIO'),
            ),
          ),
        ),
      ),
    ));
    await t.pump();
    t.widget<TextButton>(find.byType(TextButton)).onPressed!();
    // La transición de ruta y las lecturas de preferencias e historial.
    for (var i = 0; i < 12; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
    if (esperaCarga) {
      expect(motor.ordenes, isNotEmpty, reason: 'el motor no llegó a abrirse');
    }
  }

  /// Pulsa «Reproducir ahora» del velo de pre-búfer. Es la vía rápida: solo, en
  /// TV, el velo tarda 1,5 s REALES como mínimo.
  Future<void> quitaPrebufer() async {
    t
        .widget<RensiButton>(
            find.widgetWithText(RensiButton,
                lookupAppLocalizations(idioma).prebuffer_play_now))
        .onPressed!();
    await asienta();
  }

  /// Abre, arranca y deja reproduciendo sin capas, con el registro limpio.
  Future<void> reproduce(
    ContentItem item, {
    List<ContentItem>? cola,
    Duration duracion = const Duration(hours: 1),
    Duration posicion = const Duration(minutes: 10),
  }) async {
    await abre(item, cola: cola);
    await quitaPrebufer();
    if (item.contentType != ContentType.liveStream) {
      motor.arranca(duracion: duracion, posicion: posicion);
    }
    await asienta();
    motor.ordenes.clear();
    motor.ajustes.clear();
  }

  /// Deja correr microtareas y animaciones cortas (tiempo falso, 120 ms).
  Future<void> asienta() async {
    for (var i = 0; i < 4; i++) {
      await t.pump(const Duration(milliseconds: 30));
    }
  }

  /// Avanza el tiempo FALSO en pasos pequeños.
  Future<void> avanza(Duration d) async {
    const paso = Duration(milliseconds: 50);
    for (var x = Duration.zero; x < d; x += paso) {
      await t.pump(paso);
    }
  }

  /// Deja pasar tiempo REAL (para `DateTime.now()` y `Stopwatch`).
  Future<void> esperaReal(Duration d) =>
      t.runAsync(() => Future<void>.delayed(d));

  /// Pulsa una tecla como el mando. Devuelve si alguien la consumió. ATRÁS se
  /// comporta como en Android: si Flutter no consume la tecla, el sistema
  /// entrega el «atrás» de la ruta.
  Future<bool> pulsa(Tecla k) async {
    final consumida = await t.sendKeyDownEvent(k.logica,
        platform: 'android', physicalKey: k.fisica);
    if (k == Tecla.okLargo) {
      await t.pump(const Duration(milliseconds: 460));
      await t.sendKeyRepeatEvent(k.logica,
          platform: 'android', physicalKey: k.fisica);
      await t.pump(const Duration(milliseconds: 50));
    } else {
      await t.pump(const Duration(milliseconds: 20));
    }
    await t.sendKeyUpEvent(k.logica,
        platform: 'android', physicalKey: k.fisica);
    if (k == Tecla.atras && !consumida) {
      await t.binding.handlePopRoute();
      await avanza(const Duration(milliseconds: 350)); // transición de ruta
    }
    await asienta();
    return consumida;
  }

  bool get fuera => !t.any(find.byType(PlayerWidget));

  Future<WatchHistory?> historial(ContentItem i) =>
      WatchHistoryService().getWatchHistory('m', i.id);

  Future<void> cierra() async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 20)); // agota temporizadores falsos
  }

  // --- Lo que se ve --------------------------------------------------------

  static bool _esMiniBarra(Widget w) {
    if (w is! Container) return false;
    final d = w.decoration;
    return d is BoxDecoration &&
        d.color == Colors.black.withValues(alpha: 0.7) &&
        d.borderRadius == BorderRadius.circular(12);
  }

  static Finder get miniBarra => find.byWidgetPredicate(_esMiniBarra);

  /// La capa de controles de TV, si está montada.
  TvPlayerControls? get controlesTv {
    final f = find.byType(TvPlayerControls);
    return t.any(f) ? t.widget<TvPlayerControls>(f.first) : null;
  }

  /// Capas visibles, de abajo arriba, con nombre corto.
  List<String> capas() {
    bool texto(String s) => t.any(find.text(s));
    if (fuera) return ['FUERA'];
    final out = <String>[];
    if (texto('No se pudo reproducir el contenido')) out.add('error');
    if (t.any(find.textContaining('Está tardando más'))) out.add('tarda');
    if (texto('¿Enviar esto a tu TV?')) out.add('puerta-cast');
    if (texto('Conexión demasiado lenta para esta calidad')) {
      out.add('conexion-lenta');
    } else if (texto('El servidor está tardando en responder')) {
      out.add('sin-respuesta');
    } else if (texto('Reproducir ahora')) {
      out.add('prebufer');
    }
    if (t.any(find.byType(BackButtonWidget))) out.add('barra-tactil');
    if (t.any(find.byType(PauseInfoPanel))) out.add('panel-pausa');
    if (t.any(miniBarra)) out.add('mini-barra');
    if (t.any(find.byWidgetPredicate(
        (w) => w is PlayerBufferingIndicator && w.visible))) {
      out.add('rebufer');
    }
    final numero = find.descendant(
        of: find.byType(ChannelNumberOverlay), matching: find.byType(Text));
    if (t.any(numero)) out.add('numero ${t.widget<Text>(numero.first).data}');
    final pista = find.ancestor(
        of: find.byWidgetPredicate((w) =>
            w is TvKeyText &&
            const {
              'Mantén OK para audio y subtítulos', // móvil
              'OK pausa · ◀︎ ▶︎ saltar · ▼ audio y subtítulos',
              'OK opciones · ▲ ▼ canal · ◀︎ lista de canales',
            }.contains(w.text)),
        matching: find.byType(AnimatedOpacity));
    if (t.any(pista) && t.widget<AnimatedOpacity>(pista.first).opacity == 1) {
      out.add('pista-ok');
    }
    if (t.any(find.descendant(
        of: find.byWidgetPredicate((w) =>
            w is Material && w.color == Colors.black.withValues(alpha: 0.78)),
        matching: find.text('Siguiente episodio')))) {
      out.add('aviso-siguiente');
    }
    final cuenta = find.byWidgetPredicate((w) =>
        w is Text && RegExp(r'^\d+ / \d+$').hasMatch(w.data ?? ''));
    if (controlesTv == null && t.any(cuenta)) {
      out.add('lista ${t.widget<Text>(cuenta.first).data}');
    }
    if (PlayerState.showVideoSettings && texto('Pista de audio')) {
      out.add('ajustes');
    }
    if (texto('Datos del vídeo')) out.add('info');
    final tv = controlesTv;
    if (tv != null) {
      // Capa de controles de TV: su nombre y, entre paréntesis, el foco lógico
      // (el de Flutter no se mueve del mando).
      final c = tv.controller;
      final capa = switch (c.layer) {
        TvPlayerLayer.none => null,
        TvPlayerLayer.transport => 'transporte',
        TvPlayerLayer.banner => 'banner',
        TvPlayerLayer.options => 'opciones',
        TvPlayerLayer.panel => 'selector ${c.panelKind!.name}',
        TvPlayerLayer.pauseInfo => 'sinopsis',
        TvPlayerLayer.dimmed => 'atenuado',
        TvPlayerLayer.stillThere => 'sigues-ahi',
      };
      final foco = c.focusId == null ? '' : '(${c.focusId})';
      if (capa != null) {
        out.add('$capa$foco');
      } else if (c.prompt != TvPlayerPrompt.none) {
        out.add('aviso-${c.prompt.name}$foco');
      }
      if (c.numberEntry.isNotEmpty) out.add('numero ${c.numberEntry}');
      if (c.toast != null) out.add('«${c.toast!.text}»');
      return out;
    }
    if (texto('Pulsa atrás de nuevo para salir')) out.add('aviso-salir');
    return out;
  }

  /// Dónde está el foco: `mando` (nodo del reproductor), `siguiente` (botón del
  /// panel de pausa), el primer texto del elemento enfocado, o su icono.
  String foco() {
    final n = FocusManager.instance.primaryFocus;
    if (n == null) return 'nadie';
    if (n.debugLabel == 'PlayerRemote') return 'mando';
    if (n.debugLabel == 'PlayerNextEpisode') return 'siguiente';
    final ctx = n.context;
    if (ctx == null) return 'nadie';
    String? texto;
    IconData? icono;
    void visita(Element e) {
      final w = e.widget;
      if (w is Text && texto == null) texto = w.data;
      if (w is Icon && icono == null) icono = w.icon;
      if (texto == null) e.visitChildren(visita);
    }

    if (n is! FocusScopeNode) ctx.visitChildElements(visita);
    if (icono == Icons.close) return 'cerrar';
    return texto ?? (n is FocusScopeNode ? 'ambito' : 'otro');
  }

  /// Foto en una línea: `órdenes | capas | foco | ▶/⏸`.
  String foto() => [
        motor.ordenes.isEmpty ? '-' : motor.ordenes.join(', '),
        capas().isEmpty ? '-' : capas().join('+'),
        foco(),
        motor.state.playing ? '▶' : '⏸',
      ].join(' | ');
}
