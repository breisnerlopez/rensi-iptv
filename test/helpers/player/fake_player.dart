// Motor de reproducción falso para montar el PlayerWidget REAL sin libmpv.
//
// `PlayerWidget` crea su `Player` de media_kit por dentro, pero
// `Player.platform` es un campo público y mutable: el banco de pruebas
// (`player_bench.dart`) lo sustituye por este doble en cuanto el reproductor
// entrega su `Player` a `MyAudioHandler.setPlayer`, que ocurre antes de crear el
// controlador de vídeo y de abrir nada.
//
// Los eventos que emite cada orden, y su ORDEN, copian los de `NativePlayer`,
// medidos con libmpv real y un clip local. Al abrir:
//   1. dentro de `open`: playlist (si cambia), playing=false, completed=false,
//      position=0, duration=0, buffering=false, playing=true;
//   2. DESPUÉS de que `open` devuelva, cuando mpv empieza el archivo:
//      playing=true, completed=false, buffering=true, playlist;
//   3. al cargar: duration, position, buffering=false.
// Los de la fase 2 importan: el reproductor se suscribe justo después de `open`,
// así que son los primeros que ven sus oyentes. Cada flujo filtra repetidos por
// oyente (`distinct`), igual que en media_kit.
import 'dart:async';
import 'dart:typed_data';

import 'package:media_kit/media_kit.dart';

/// Se declara también `implements NativePlayer` porque el reproductor solo
/// consulta la caché del demultiplexor si `platform is NativePlayer`.
class FakePlayer extends PlatformPlayer implements NativePlayer {
  FakePlayer() : super(configuration: const PlayerConfiguration());

  /// Órdenes de transporte recibidas, en orden y en texto legible:
  /// `open`, `play`, `pausa`, `alternar`, `seek`, `jump`, `stop`, `dispose`.
  final List<String> ordenes = [];

  /// Órdenes de ajuste (pistas, volumen, velocidad): aparte, para que las
  /// tablas de teclas no se llenen de ruido.
  final List<String> ajustes = [];

  /// Lo que responde `MpvProperties` (ver `player_bench.dart`). Por defecto, sin datos en caché.
  final Map<String, String> propiedades = {
    'demuxer-cache-duration': '0',
    'cache-speed': '0',
  };

  /// Si no es null, `open` no termina hasta que se complete (apertura colgada).
  Completer<void>? aperturaColgada;

  /// Si no es null, `stop` no termina hasta que se complete. Como en media_kit,
  /// las órdenes van en cola: ninguna apertura empieza hasta entonces.
  Completer<void>? paradaColgada;
  Future<void>? _parando;

  /// Si los archivos cargan solos (fase 3). Con `false`, tras abrir se queda en
  /// búfer y en 0, como un servidor que no responde.
  bool cargaSolo = true;

  /// Duración que anuncia cada archivo al cargar; null = no la anuncia (directo).
  Duration? duracion;

  bool _cerrado = false;
  bool get cerrado => _cerrado;

  static String _t(Duration d) => '${d.inMilliseconds / 1000}s'
      .replaceAll(RegExp(r'\.0s$'), 's');

  static String _nombre(String uri) => uri.split('/').last;

  void _add<T>(StreamController<T> c, T v) {
    if (!c.isClosed) c.add(v);
  }

  // --- Lo que conduce la prueba -------------------------------------------

  /// El medio empieza a tener metadatos: duración, posición y pistas.
  void arranca({
    Duration duracion = const Duration(hours: 1),
    Duration posicion = const Duration(minutes: 10),
  }) {
    this.duracion = duracion;
    emiteDuracion(duracion);
    emitePosicion(posicion);
    emiteBuffering(false);
  }

  void emiteDuracion(Duration d) {
    state = state.copyWith(duration: d);
    _add(durationController, d);
  }

  void emitePosicion(Duration d) {
    state = state.copyWith(position: d);
    _add(positionController, d);
  }

  void emitePlaying(bool v) {
    state = state.copyWith(playing: v);
    _add(playingController, v);
  }

  void emiteBuffering(bool v) {
    state = state.copyWith(buffering: v);
    _add(bufferingController, v);
  }

  void emiteCompletado(bool v) {
    state = state.copyWith(completed: v);
    _add(completedController, v);
  }

  void emiteError(String e) => _add(errorController, e);

  /// Una línea del registro de mpv, como las que da FFmpeg.
  void emiteLog(String text, {String level = 'warn'}) => _add(
      logController, PlayerLog(prefix: 'ffmpeg', level: level, text: text));

  /// Lo que contesta el servidor si se le pregunta; null, calla.
  int? estadoHttp;

  void emitePistas(Tracks t) {
    state = state.copyWith(tracks: t);
    _add(tracksController, t);
  }

  /// Avance automático de la lista nativa al llegar al final (EOF).
  void avanzaSolo(int index) => _cambiaIndice(index);

  /// Lo mismo, habiendo llegado de verdad al final.
  void terminaYSigue(int index) {
    emitePosicion(state.duration);
    avanzaSolo(index);
  }

  void _cambiaIndice(int index) => _empiezaArchivo(index);

  /// Fases 2 y 3.
  void _empiezaArchivo(int index) {
    final pl = Playlist(state.playlist.medias, index: index);
    if (state.playing) emitePlaying(true);
    emiteCompletado(false);
    emiteBuffering(true);
    state = state.copyWith(playlist: pl);
    _add(playlistController, pl);
    if (!cargaSolo) return;
    if (duracion != null) emiteDuracion(duracion!);
    emitePosicion(pl.medias[index].start ?? Duration.zero);
    emiteBuffering(false);
  }

  // --- PlatformPlayer -------------------------------------------------------

  @override
  Future<void> open(Playable playable,
      {bool play = true, bool synchronized = true}) async {
    if (_parando case final p?) await p;
    final pl = playable is Playlist ? playable : Playlist([playable as Media]);
    final m = pl.medias[pl.index];
    final cola = pl.medias.length > 1
        ? ' [${pl.index + 1}/${pl.medias.length}]'
        : '';
    ordenes.add('open ${_nombre(m.uri)}$cola'
        '${m.start == null ? '' : ' @${_t(m.start!)}'}');
    state = state.copyWith(playlist: pl);
    _add(playlistController, pl);
    if (aperturaColgada != null) await aperturaColgada!.future;
    _reinicia();
    if (play) emitePlaying(true);
    // mpv avisa por su cuenta, después de que `open` haya devuelto.
    Timer.run(() {
      if (!_cerrado && identical(state.playlist, pl)) _empiezaArchivo(pl.index);
    });
  }

  void _reinicia() {
    emitePlaying(false);
    emiteCompletado(false);
    emitePosicion(Duration.zero);
    emiteDuracion(Duration.zero);
    emiteBuffering(false);
  }

  @override
  Future<void> stop(
      {bool open = false, bool notify = true, bool synchronized = true}) async {
    ordenes.add('stop');
    if (paradaColgada case final c?) {
      final esta = _parando = c.future;
      await esta;
      if (identical(_parando, esta)) _parando = null;
    }
    if (_cerrado) return;
    state = state.copyWith(playlist: const Playlist([]));
    _add(playlistController, state.playlist);
    _reinicia();
  }

  @override
  Future<void> play({bool synchronized = true}) async {
    ordenes.add('play');
    emitePlaying(true);
  }

  @override
  Future<void> pause({bool synchronized = true}) async {
    ordenes.add('pausa');
    emitePlaying(false);
  }

  @override
  Future<void> playOrPause(
      {bool notify = true, bool synchronized = true}) async {
    ordenes.add('alternar');
    emitePlaying(!state.playing);
  }

  @override
  Future<void> seek(Duration duration, {bool synchronized = true}) async {
    ordenes.add('seek ${_t(duration)}');
    emiteCompletado(false);
    emitePosicion(duration);
  }

  @override
  Future<void> jump(int index, {bool synchronized = true}) async {
    ordenes.add('jump ${index + 1}/${state.playlist.medias.length}');
    emitePlaying(true);
    _cambiaIndice(index);
  }

  @override
  Future<void> setVolume(double volume, {bool synchronized = true}) async {
    ajustes.add('volumen $volume');
    state = state.copyWith(volume: volume);
    _add(volumeController, volume);
  }

  @override
  Future<void> setRate(double rate, {bool synchronized = true}) async {
    ajustes.add('velocidad $rate');
    state = state.copyWith(rate: rate);
    _add(rateController, rate);
  }

  @override
  Future<void> setVideoTrack(VideoTrack track,
      {bool synchronized = true}) async {
    ajustes.add('video ${track.id}');
    state = state.copyWith(track: state.track.copyWith(video: track));
    _add(trackController, state.track);
  }

  @override
  Future<void> setAudioTrack(AudioTrack track,
      {bool synchronized = true}) async {
    ajustes.add('audio ${track.id}');
    state = state.copyWith(track: state.track.copyWith(audio: track));
    _add(trackController, state.track);
  }

  @override
  Future<void> setSubtitleTrack(SubtitleTrack track,
      {bool synchronized = true}) async {
    ajustes.add('subtitulo ${track.id}');
    state = state.copyWith(track: state.track.copyWith(subtitle: track));
    _add(trackController, state.track);
  }

  // Órdenes que PlayerWidget no usa; la sesión multimedia sí puede llamarlas.
  @override
  Future<void> add(Media media, {bool synchronized = true}) async =>
      ordenes.add('add');
  @override
  Future<void> remove(int index, {bool synchronized = true}) async =>
      ordenes.add('remove');
  @override
  Future<void> next({bool synchronized = true}) async => ordenes.add('next');
  @override
  Future<void> previous({bool synchronized = true}) async =>
      ordenes.add('previous');
  @override
  Future<void> move(int from, int to, {bool synchronized = true}) async =>
      ordenes.add('move');
  @override
  Future<void> setPlaylistMode(PlaylistMode playlistMode,
      {bool synchronized = true}) async {}
  @override
  Future<void> setPitch(double pitch, {bool synchronized = true}) async {}
  @override
  Future<void> setShuffle(bool shuffle, {bool synchronized = true}) async {}
  @override
  Future<void> setAudioDevice(AudioDevice audioDevice,
      {bool synchronized = true}) async {}
  @override
  Future<Uint8List?> screenshot(
          {String? format = 'image/jpeg',
          bool synchronized = true,
          bool includeLibassSubtitles = false}) async =>
      null;

  // --- NativePlayer ---------------------------------------------------------

  @override
  Future<void> setProperty(String property, String value,
      {bool waitForInitialization = true}) async {
    propiedades[property] = value;
  }

  @override
  Future<String> getProperty(String property,
          {bool waitForInitialization = true}) async =>
      propiedades[property] ?? '';

  @override
  bool get disposed => _cerrado;

  /// `MpvProperties.write` cambia las propiedades con esta orden.
  @override
  Future<void> command(List<String> args,
      {bool waitForInitialization = true}) async {
    if (args case ['set', final name, final value]) propiedades[name] = value;
  }

  /// Nunca se resuelve: así `VideoController` no llega a crear una textura ni a
  /// leer memoria nativa. El vídeo queda vacío, que es lo que se quiere aquí.
  @override
  Future<int> get handle => Completer<int>().future;

  @override
  // ignore: must_call_super
  Future<void> dispose({bool synchronized = true}) async {
    if (_cerrado) throw AssertionError('[Player] has been disposed');
    _cerrado = true;
    ordenes.add('dispose');
    await super.dispose();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
