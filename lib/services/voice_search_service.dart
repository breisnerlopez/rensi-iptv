import 'dart:async';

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
  Future<VoiceResult> dictate({String? localeTag, String? prompt}) =>
      _session ??= _dictate(localeTag, prompt).whenComplete(() {
        _session = null;
      });

  Future<VoiceResult> _dictate(String? localeTag, String? prompt) async {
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
      final text = cleanDictation(res ?? '');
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

  /// Launches the system voice overlay and resolves to the recognized text, or
  /// `null` when the user cancelled, nothing was heard, or the platform failed.
  Future<String?> listen({String? localeTag, String? prompt}) async =>
      (await dictate(localeTag: localeTag, prompt: prompt)).text;

  static final RegExp _command = RegExp(
    r'^(?:b[uú]sca(?:r|me)?|p[oó]n(?:me)?|quiero ver|search for)\s+(?=\S)',
    caseSensitive: false,
  );

  /// Con el micrófono se habla como al Asistente («busca Dune») y el reconocedor
  /// a veces cierra con punto. Se queda el título. Solo órdenes que no abren
  /// títulos: «Search Party» o «Play» no se tocan.
  static String cleanDictation(String raw) => raw
      .trim()
      .replaceFirst(_command, '')
      .replaceFirst(RegExp(r'[.,;]+$'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
}

/// Shared instance used by the search screen.
final voiceSearchService = VoiceSearchService();
