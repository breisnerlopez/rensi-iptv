import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:media_kit/media_kit.dart';
import 'package:path_provider/path_provider.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/mpv_properties.dart';

import 'qa_bridge.dart';
import 'qa_sound_math.dart';

/// Medida automática del sonido (docs/QA.md, «Sonido»). Las grabaciones viven en
/// memoria y solo salen números.
class QaSound {
  QaSound(this._bridge, this._player);
  final QaBridge _bridge;
  final Player? Function() _player;

  static Future<Map<String, Object?>> _native(String method,
          [Map<String, Object?> args = const {}]) async =>
      await QaBridge.channel.invokeMapMethod<String, Object?>(method, args) ??
      const {};

  static Int16List _pcm(Map<String, Object?> r) {
    final bytes = Uint8List.fromList(r['pcm']! as Uint8List);
    return bytes.buffer.asInt16List(0, bytes.length ~/ 2);
  }

  Future<void> run(String order, String arg) => switch (order) {
        'permission' => _permission(),
        'tones' => _tones(),
        'sync' => _sync(),
        'track' => _track(arg),
        'mix' => _mix(arg),
        'inputs' => _inputs(),
        'listen' => _listen(arg),
        _ => throw ArgumentError('sound-$order'),
      };

  void _say(String what, Map<String, Object?> data) =>
      _bridge.beacon('SOUND', {'que': what, ...data});

  Future<void> _permission() async {
    final problem =
        await QaBridge.channel.invokeMethod<String>('sonido_permiso');
    _say('permiso', {'ok': problem == null, 'motivo': problem});
  }

  /// Lo que mpv dice que entra y sale, para compararlo con lo que suena.
  Future<Map<String, Object?>> _engine() async {
    final player = _player();
    if (player == null) return const {};
    return {
      for (final MapEntry(key: k, value: name) in const {
        'codec': 'audio-codec-name',
        'ao': 'current-ao',
        'entran': 'audio-params/channel-count',
        'salen': 'audio-out-params/channel-count',
        'aid': 'aid',
        'volumen': 'volume',
        'avsync': 'avsync',
      }.entries)
        k: await MpvProperties.read(player, name),
    };
  }

  Future<void> _tones() async {
    final engine = await _engine();
    final r = await _native('sonido_graba', {'ms': 4000});
    _say('tonos', {...engine, ..._facts(r), ...analyzeTones(_pcm(r))});
  }

  static Map<String, Object?> _facts(Map<String, Object?> r) => {
        'muestras': (r['pcm'] as Uint8List?)?.length,
        'relojExacto': r['relojExacto'],
        'silenciada': r['silenciada'],
        'desde': r['desde'],
      };

  Future<void> _sync() async {
    final engine = await _engine();
    final plane =
        engine.isNotEmpty && await _read('current-vo') == 'mediacodec_embed';
    var r = await _native(
        'sonido_graba', {'ms': 10000, 'luz': true, 'plano': plane});
    var light = (r['luz'] as List?)?.cast<int>() ?? const <int>[];
    var from = plane ? 'plano' : 'textura';
    if (plane && light.isEmpty) {
      // La textura directa usa la misma salida de mpv que el plano.
      r = await _native('sonido_graba', {'ms': 10000, 'luz': true});
      light = (r['luz'] as List?)?.cast<int>() ?? const <int>[];
      from = 'textura';
    }
    final beeps = beepOnsets(_pcm(r),
        channels: 2, startNs: r['inicioNs']! as int);
    final flashes = flashOnsets(light);
    final o = offsetMs(beeps, flashes);
    _say('sincronia', {
      ...engine,
      ..._facts(r),
      'imagen': from,
      'copias': light.length ~/ 2,
      'pitidos': beeps.length,
      'destellos': flashes.length,
      'parejas': o.pairs,
      'desfaseMs': o.medianMs,
      'dispersionMs': o.spreadMs,
    });
  }

  Future<String> _read(String name) async {
    final p = _player();
    return p == null ? '' : MpvProperties.read(p, name);
  }

  /// Cambia a la pista [arg] (1, 2…) por el mismo camino que el panel.
  Future<void> _track(String arg) async {
    final player = _player();
    final track =
        player?.state.tracks.audio.where((t) => t.id == arg).firstOrNull;
    if (track == null) throw StateError('no hay pista de audio $arg');
    EventBus().emit('audio_track_changed', track);
    await Future<void>.delayed(const Duration(seconds: 2));
    _say('pista', await _engine());
  }

  /// Mezcla a estéreo hecha por mpv y escrita en un archivo (`ao=pcm`), sin pasar
  /// por Android ni pedir permisos: `ruta|pista`. No suena nada.
  Future<void> _mix(String arg) async {
    final [path, ...rest] = arg.split('|');
    final aid = rest.firstOrNull ?? '1';
    final out = File('${(await getTemporaryDirectory()).path}/qa-mezcla.pcm');
    final player = Player();
    try {
      for (final (name, value) in [
        ('vid', 'no'),
        ('aid', aid),
        ('audio-channels', 'stereo'),
        ('audio-format', 's16'),
        ('ao-pcm-file', out.path),
        ('ao-pcm-waveheader', 'no'),
        ('ao', 'pcm'),
      ]) {
        await MpvProperties.write(player, name, value);
      }
      final done = player.stream.completed.firstWhere((c) => c);
      await player.open(Media(path));
      await done.timeout(const Duration(seconds: 40), onTimeout: () => false);
    } finally {
      await player.dispose(); // cierra el archivo
    }
    try {
      final bytes = await out.readAsBytes();
      final pcm = Uint8List.fromList(bytes).buffer.asInt16List(0, bytes.length ~/ 2);
      _say('mezcla', {
        'pistaPedida': aid,
        'segundos': pcm.length ~/ 96000,
        ...analyzeTones(pcm),
      });
    } finally {
      if (await out.exists()) await out.delete();
    }
  }

  Future<void> _inputs() async {
    final list =
        await QaBridge.channel.invokeListMethod<Object?>('sonido_entradas');
    _say('entradas', {'n': list?.length ?? 0, 'lista': list});
  }

  /// `id|fuente|tono`: graba 3 s de esa entrada y da su nivel antes y durante el
  /// tono de 1 kHz que toca la propia app entre los segundos 1 y 2,5.
  Future<void> _listen(String arg) async {
    final p = arg.split('|');
    int at(int i, int other) => p.length > i ? int.tryParse(p[i]) ?? other : other;
    final r = await _native('sonido_escucha',
        {'id': at(0, 0), 'fuente': at(1, 1), 'tono': at(2, 0) == 1});
    final pcm = _pcm(r);
    double tone(int fromMs, int ms) => toneDb(pcm, kBeepHz,
        channel: 0, channels: 1, from: fromMs * 48, count: ms * 48);
    final played = r['tonoNs']! as int;
    final heard = beepOnsets(pcm, channels: 1, startNs: r['inicioNs']! as int)
        .where((t) => played > 0 && t >= played - 20000000)
        .firstOrNull;
    _say('micro', {
      'id': at(0, 0),
      'fuente': at(1, 1),
      ..._facts(r),
      'todoCeros': pcm.every((v) => v == 0),
      'antesDb': round1(rmsDb(pcm, from: 9600, to: 43200)),
      'duranteDb': round1(rmsDb(pcm, from: 72000, to: 110400)),
      'tonoAntesDb': round1(tone(300, 500)),
      'tonoDuranteDb': round1(tone(1600, 500)),
      'retardoMs': heard == null ? null : (heard - played) ~/ 1000000,
    });
  }
}
