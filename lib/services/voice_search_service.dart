import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Cómo terminó un dictado.
enum VoiceOutcome {
  /// Hay texto.
  recognized,

  /// La persona lo cerró: no se avisa de nada.
  cancelled,

  /// Se escuchó y no se entendió.
  nothingHeard,

  /// El reconocedor necesita conexión y no la hay.
  offline,

  /// El equipo no pudo abrir el dictado. Hay que ofrecer otra vía.
  failed,
}

class VoiceResult {
  const VoiceResult(this.outcome, [this.text]);

  final VoiceOutcome outcome;
  final String? text;
}

/// Si se puede escuchar sin salir de la pantalla (ver VoiceListener.kt).
enum ListenState {
  /// El aparato no tiene servicio de voz.
  none,
  granted,

  /// Falta el permiso del micrófono y aún se puede pedir.
  ask,

  /// La persona ya dijo que no. Solo se cambia en los ajustes de Android.
  denied,
}

/// Lo que se ve mientras se escucha.
@immutable
class VoiceListening {
  const VoiceListening({this.ready = false, this.text = ''});

  /// El micrófono ya está abierto: se puede hablar.
  final bool ready;

  /// Lo entendido hasta ahora.
  final String text;
}

/// Dos maneras de dictar. [listen] escucha dentro de la app con el servicio de
/// voz del aparato y va enseñando las palabras; pide permiso de micrófono.
/// [dictate] abre la pantalla de dictado del sistema, para cuando la primera no
/// se puede.
///
/// Bridges to the Android system voice-recognition overlay
/// (`RecognizerIntent.ACTION_RECOGNIZE_SPEECH`) over a native [MethodChannel].
///
/// The system overlay owns the microphone and draws its own listening UI, so
/// this needs NO `RECORD_AUDIO` permission and works on Android TV (remote mic)
/// as well as phone. Every call is wrapped so a device without a recognizer
/// degrades to `false`/`null` and NEVER throws into the UI — the mic affordance
/// simply hides when [isAvailable] is false.
class VoiceSearchService {
  VoiceSearchService();

  static const MethodChannel _channel =
      MethodChannel('info.breisner.rensi.iptv/voice');

  /// Lo que se deja abierto un dictado que no contesta. Google cierra el suyo a
  /// los pocos segundos de silencio.
  static const Duration limit = Duration(seconds: 60);

  final StreamController<String> _injected = StreamController.broadcast();
  Future<VoiceResult>? _session;

  /// Texto dictado por una vía distinta de la tecla Voz de la pantalla: la orden
  /// de pruebas `voice-result` o una búsqueda llegada del Asistente. La pantalla
  /// de búsqueda abierta lo trata igual que un dictado propio.
  Stream<String> get injected => _injected.stream;

  /// Lo pone la pantalla de búsqueda abierta: dice si es la que está a la vista
  /// y, por tanto, si [inject] escribirá en ella.
  bool Function()? searchOnTop;

  void inject(String text) {
    final clean = cleanDictation(text);
    if (clean.isNotEmpty) _injected.add(clean);
  }

  /// True when a speech recognizer that can satisfy the recognize intent is
  /// installed (`resolveActivity != null`). Many TV boxes ship without one, so
  /// callers gate the mic button on this and hide it entirely when false.
  Future<bool> isAvailable() async {
    try {
      final res = await _channel.invokeMethod<bool>('isVoiceAvailable');
      return res ?? false;
    } catch (_) {
      // No handler / older platform / channel error → treat as unavailable.
      return false;
    }
  }

  /// Abre el dictado del sistema. Una segunda llamada mientras hay uno abierto
  /// devuelve el mismo resultado: el lado nativo solo admite uno y respondería
  /// «nada» a la segunda pulsación de OK.
  ///
  /// Con [raw] la frase llega entera, sin quitarle «busca…» o «pon…»: para
  /// quien las entiende como órdenes (el asistente).
  Future<VoiceResult> dictate(
          {String? localeTag, String? prompt, bool raw = false}) =>
      _session ??= _dictate(localeTag, prompt, raw).whenComplete(() {
        _session = null;
      });

  Future<VoiceResult> _dictate(
      String? localeTag, String? prompt, bool raw) async {
    try {
      final res = await _channel.invokeMethod<String>('startVoiceSearch', {
        'locale': localeTag,
        'prompt': prompt,
      }).timeout(
        // Safety net: if the OS destroys the Activity while the overlay is up,
        // the native Result can be orphaned and never complete. This bounds the
        // await so the mic affordance can never hang.
        limit,
        onTimeout: () {
          // Se quita de delante; si no, el lado nativo seguiría ocupado y no
          // abriría otro dictado.
          unawaited(_channel
              .invokeMethod<void>('cancelVoiceSearch')
              .catchError((_) {}));
          return null;
        },
      );
      final text = raw ? tidyDictation(res ?? '') : cleanDictation(res ?? '');
      if (text.isNotEmpty) return VoiceResult(VoiceOutcome.recognized, text);
      return const VoiceResult(VoiceOutcome.cancelled);
    } on PlatformException catch (e) {
      // Códigos de MainActivity.onVoiceResult.
      return VoiceResult(switch (e.code) {
        'no_match' => VoiceOutcome.nothingHeard,
        'network' => VoiceOutcome.offline,
        _ => VoiceOutcome.failed,
      });
    } catch (_) {
      return const VoiceResult(VoiceOutcome.failed);
    }
  }

  // --- Escuchar dentro de la app ----------------------------------------------

  /// No nulo mientras se escucha.
  ValueListenable<VoiceListening?> get listening => _listening;
  final ValueNotifier<VoiceListening?> _listening = ValueNotifier(null);

  /// El servicio no llegó a abrir el micrófono. Con margen: la primera vez puede
  /// tener que arrancar.
  static const Duration openLimit = Duration(seconds: 8);

  /// Micrófono abierto y ni una palabra.
  static const Duration speechLimit = Duration(seconds: 10);

  /// Palabras dichas y luego silencio: se da por acabada la frase. Casi siempre
  /// la cierra antes el propio servicio.
  static const Duration silenceLimit = Duration(milliseconds: 2500);

  /// Lo que se espera el texto definitivo; si no llega, vale el provisional.
  static const Duration finalLimit = Duration(milliseconds: 1500);

  /// Nadie dicta tanto un título.
  static const Duration listenLimit = Duration(seconds: 30);

  int _lastListen = 0;
  bool _raw = false;
  Completer<VoiceResult>? _listen;
  Timer? _watch, _whole;

  Future<ListenState> listenState() async {
    try {
      final name = await _channel.invokeMethod<String>('listenState');
      return ListenState.values.asNameMap()[name] ?? ListenState.none;
    } catch (_) {
      return ListenState.none;
    }
  }

  /// Pide el permiso del micrófono. Solo tras pulsar Voz.
  Future<bool> askMicrophone() async {
    try {
      return await _channel.invokeMethod<bool>('askMicrophone') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Escucha hasta que se calla quien habla, se llama a [stopListening] o falla.
  /// Termina siempre: cada espera tiene su límite. Otra llamada anula la
  /// anterior.
  Future<VoiceResult> listen({String? localeTag, bool raw = false}) {
    stopListening();
    _raw = raw;
    final done = _listen = Completer<VoiceResult>();
    final id = ++_lastListen;
    _listening.value = const VoiceListening();
    _channel.setMethodCallHandler(_onNative);
    _wait(openLimit, () => _finish(VoiceOutcome.failed));
    _whole = Timer(listenLimit, _closePhrase);
    unawaited(_channel.invokeMethod<void>('startListening', {
      'session': id,
      'locale': localeTag,
    }).catchError((Object _) {
      if (id == _lastListen) _finish(VoiceOutcome.failed);
    }));
    return done.future;
  }

  /// Deja de escuchar y suelta el micrófono, sin texto.
  void stopListening() => _finish(VoiceOutcome.cancelled);

  void _wait(Duration limit, void Function() then) {
    _watch?.cancel();
    _watch = Timer(limit, then);
  }

  Future<void> _onNative(MethodCall call) async {
    if (call.method != 'listening' || _listen == null) return;
    final event = call.arguments as Map;
    if (event['session'] != _lastListen) return;
    final now = _listening.value ?? const VoiceListening();
    final text = (event['text'] as String?)?.trim() ?? '';
    switch (event['type']) {
      case 'ready':
        _listening.value = VoiceListening(ready: true, text: now.text);
        _wait(speechLimit, _closePhrase);
      case 'speech':
        if (now.text.isEmpty) _wait(speechLimit, _closePhrase);
      case 'partial':
        // Algunos servicios repiten el mismo provisional en silencio.
        if (text.isEmpty || text == now.text) return;
        _listening.value = VoiceListening(ready: true, text: text);
        _wait(silenceLimit, _closePhrase);
      case 'end':
        _wait(finalLimit * 2, () => _finish(VoiceOutcome.nothingHeard));
      case 'final':
        _finish(VoiceOutcome.nothingHeard, text);
      case 'error':
        _finish(switch (event['code']) {
          'no_match' => VoiceOutcome.nothingHeard,
          'network' => VoiceOutcome.offline,
          'stopped' => VoiceOutcome.cancelled,
          _ => VoiceOutcome.failed,
        });
    }
  }

  void _closePhrase() {
    _wait(finalLimit, () => _finish(VoiceOutcome.nothingHeard));
    unawaited(
        _channel.invokeMethod<void>('stopListening').catchError((Object _) {}));
  }

  /// [otherwise] si no hay ningún texto: ni el definitivo ni el provisional.
  void _finish(VoiceOutcome otherwise, [String text = '']) {
    final done = _listen;
    if (done == null) return;
    final said = text.isNotEmpty ? text : _listening.value?.text ?? '';
    final heard = _raw ? tidyDictation(said) : cleanDictation(said);
    _listen = null;
    _watch?.cancel();
    _whole?.cancel();
    _listening.value = null;
    unawaited(_channel
        .invokeMethod<void>('cancelListening')
        .catchError((Object _) {}));
    done.complete(otherwise == VoiceOutcome.cancelled || heard.isEmpty
        ? VoiceResult(otherwise)
        : VoiceResult(VoiceOutcome.recognized, heard));
  }

  static final RegExp _command = RegExp(
    r'^(?:b[uú]sca(?:r|me)?|p[oó]n(?:me)?|quiero ver|search for)\s+(?=\S)',
    caseSensitive: false,
  );

  /// Con el micrófono se habla como al Asistente («busca Dune») y el reconocedor
  /// a veces cierra con punto. Se queda el título. Solo órdenes que no abren
  /// títulos: «Search Party» o «Play» no se tocan.
  /// Solo espacios de sobra y el punto final que pone el reconocedor.
  static String tidyDictation(String raw) => raw
      .trim()
      .replaceFirst(RegExp(r'[.,;]+$'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  static String cleanDictation(String raw) => raw
      .trim()
      .replaceFirst(_command, '')
      .replaceFirst(RegExp(r'[.,;]+$'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
}

/// Shared instance used by the search screen.
final voiceSearchService = VoiceSearchService();
