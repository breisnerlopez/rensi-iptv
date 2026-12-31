import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/live_stream.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/services/player_state.dart';

import '../../../helpers/player/player_bench.dart';
import 'estados.dart';

const _s = Duration(seconds: 1);

Future<void> _estado(PlayerBench b, List<AppLifecycleState> pasos) async {
  for (final s in pasos) {
    b.t.binding.handleAppLifecycleStateChanged(s);
    await b.asienta();
  }
}

/// El canal en marcha se rechaza hasta agotar los reintentos.
Future<void> _falla(PlayerBench b) async {
  b.motor.cargaSolo = false;
  for (final e in [1, 2, 4, 8, 16, 0]) {
    b.motor.emiteError('Failed to open http://panel.invalid/x.ts.');
    await b.avanza(_s * e + const Duration(milliseconds: 100));
  }
  await b.asienta();
}

/// Lo que contesta el sistema al preguntarle por la red.
void _red(PlayerBench b, String red) {
  const canal = MethodChannel('dev.fluttercommunity.plus/connectivity');
  final m = b.t.binding.defaultBinaryMessenger;
  m.setMockMethodCallHandler(canal, (_) async => [red]);
  addTearDown(() => m.setMockMethodCallHandler(canal, null));
}

Iterable<String> _aperturas(PlayerBench b) =>
    b.motor.ordenes.where((o) => o.startsWith('open'));

/// Dos listas que repiten los mismos ids.
List<ContentItem> _dosListas() {
  ContentItem c(String l, String id) => ContentItem(
      id, '$l-$id', '', ContentType.liveStream,
      overrideUrl: 'http://$l.invalid/$id.ts',
      liveStream: LiveStream(
          streamId: id,
          name: '$l-$id',
          streamIcon: '',
          categoryId: 'c',
          epgChannelId: '',
          playlistId: l));
  return [c('p1', '7'), c('p2', '7'), c('p1', '9'), c('p2', '9')];
}

// Un canal que no abre devuelve al anterior a los 10 s, una vez y con alguien
// delante.
void main() {
  setUpAll(PlayerBench.prepara);

  testReproductor('vuelve al anterior, una sola vez', (b) async {
    await directoReproduciendo(b);
    final primero = PlayerState.currentContent!.id;
    await b.pulsa(Tecla.arriba);
    await b.avanza(_s * 2);
    expect(PlayerState.currentContent!.id, isNot(primero));
    await _falla(b);
    b.motor.ordenes.clear();
    await b.avanza(_s * 11);
    expect(PlayerState.currentContent!.id, primero);
    expect(_aperturas(b), hasLength(1));
    await _falla(b);
    b.motor.ordenes.clear();
    await b.avanza(_s * 30);
    expect(PlayerState.currentContent!.id, primero, reason: 'sin vaivén');
    expect(_aperturas(b).toSet().length, lessThanOrEqualTo(1),
        reason: 'como mucho, reintentos del mismo');
  });

  testReproductor('sin red no salta: el otro tampoco abriría', (b) async {
    await directoReproduciendo(b);
    await b.pulsa(Tecla.arriba);
    await b.avanza(_s * 2);
    final pedido = PlayerState.currentContent!.id;
    _red(b, 'wifi');
    await _falla(b);
    await b.avanza(_s * 5);
    _red(b, 'none'); // se va cuando ya contaban los 10 s
    b.motor.ordenes.clear();
    await b.avanza(_s * 30);
    expect(PlayerState.currentContent!.id, pedido);
    expect(_aperturas(b).toSet().length, lessThanOrEqualTo(1),
        reason: 'como mucho, reintentos del mismo');
  });

  testReproductor('un corte largo viendo el canal no lo cambia', (b) async {
    // Con wifi: es internet lo que falla, y el aparato no lo sabe.
    _red(b, 'wifi');
    await directoReproduciendo(b);
    await b.pulsa(Tecla.arriba);
    for (var i = 0; i < 20; i++) {
      b.motor.emitePosicion(_s * (i + 1));
      await b.avanza(_s);
    }
    final visto = PlayerState.currentContent!.id;
    await _falla(b);
    await b.avanza(_s * 30);
    expect(PlayerState.currentContent!.id, visto);
  });

  testReproductor('con INICIO pulsado no pide otro canal', (b) async {
    await directoReproduciendo(b);
    await b.pulsa(Tecla.arriba);
    await b.avanza(_s * 2);
    final fallido = PlayerState.currentContent!.id;
    await _falla(b);
    await b.avanza(_s * 3);
    await _estado(b, [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]);
    b.motor.ordenes.clear();
    b.motor.cargaSolo = true;
    await b.avanza(_s * 30);
    expect(_aperturas(b), isEmpty);
    expect(PlayerState.currentContent!.id, fallido);
    await _estado(b, [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]);
  });

  testReproductor('CH± avanza aunque dos listas repitan id', (b) async {
    final cola = _dosListas();
    await b.reproduce(cola[0], cola: cola);
    expect(PlayerState.currentContent!.name, 'p1-7',
        reason: 'se abre el pedido, no su tocayo');
    final vistos = <String>[];
    for (var i = 0; i < 4; i++) {
      await b.pulsa(Tecla.arriba);
      await b.avanza(_s * 2);
      vistos.add(PlayerState.currentContent!.name);
    }
    expect(vistos.toSet(), hasLength(4), reason: '$vistos');
    expect(vistos.last, 'p1-7', reason: '$vistos');
  });

  testReproductor('«último canal» distingue la lista', (b) async {
    final cola = _dosListas();
    await b.reproduce(cola[0], cola: cola);
    Future<String> pulsa(Tecla t) async {
      await b.pulsa(t);
      await b.avanza(_s * 2);
      return PlayerState.currentContent!.name;
    }

    final segundo = await pulsa(Tecla.arriba);
    expect(await pulsa(Tecla.der), 'p1-7', reason: 'desde $segundo');
    expect(await pulsa(Tecla.der), segundo);
    final tercero = await pulsa(Tecla.arriba);
    expect(await pulsa(Tecla.der), segundo, reason: 'desde $tercero');
  });
}
