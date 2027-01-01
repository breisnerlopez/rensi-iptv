// Lo que contesta el proveedor cuando no contesta vídeo es lo que se LEE: ni
// «Preparando…» ni «El servidor está tardando» se le ponen delante.
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/diagnostics/provider_response.dart';
import 'package:rensi_iptv/playback/live_relay/live_relay.dart';
import 'package:rensi_iptv/services/player_state.dart';
import 'package:rensi_iptv/widgets/player/controls/player_links.dart';

import '../../../helpers/player/player_bench.dart';
import 'estados.dart';

const _s = Duration(seconds: 1);
const _noAbre = 'Failed to open http://panel.invalid/canal1.ts.';

int _aperturas(PlayerBench b) =>
    b.motor.ordenes.where((o) => o.startsWith('open')).length;

/// [seg] segundos con el canal sin abrir: cada apertura falla.
Future<void> _caido(PlayerBench b, int seg) async {
  for (var i = 0; i < seg; i++) {
    final antes = _aperturas(b);
    await b.avanza(_s);
    if (_aperturas(b) > antes) b.motor.emiteError(_noAbre);
  }
}

/// El proveedor contesta esto a la pregunta de la app.
void _contesta(int estado, {String tipo = 'text/html', String cuerpo = ''}) {
  PlayerLinks.httpStatus = (url, _, __) async {
    ProviderResponses.instance.capture(
        RawResponse(status: estado, type: tipo, body: cuerpo.codeUnits),
        url: url,
        live: true);
    return estado;
  };
}

/// Se ve de verdad: está, y nada opaco lo tapa en su centro.
bool _visible(PlayerBench b, String texto) =>
    b.t.any(find.textContaining(texto).hitTestable());
bool _esta(PlayerBench b, String texto) =>
    b.t.any(find.textContaining(texto));

const _carteles = [
  'Preparando',
  'Reproducir ahora',
  'El servidor está tardando',
  'Está tardando más',
  'Conexión demasiado lenta',
];

void main() {
  setUpAll(PlayerBench.prepara);
  setUp(() => ProviderResponses.instance
    ..clear()
    ..saveText = true);

  for (final (nombre, tipo, cuerpo, dice) in [
    (
      'vacía',
      'text/html',
      '',
      'El proveedor respondió sin contenido (canal no disponible ahora).'
    ),
    (
      'una página',
      'text/html',
      '<html><title>Mantenimiento</title><body>Volvemos pronto</body></html>',
      'El proveedor no está sirviendo este contenido ahora (respuesta 200, '
          'página web).'
    ),
  ]) {
    testReproductor('canal que no abre y el proveedor contesta 200 $nombre: '
        'se lee lo del proveedor, con su intento y «Intentar de nuevo», y '
        'ningún cartel de apertura lo tapa durante dos minutos', (b) async {
      await directoReproduciendo(b);
      _contesta(200, tipo: tipo, cuerpo: cuerpo);
      b.motor.ordenes.clear();
      b.motor
        ..cargaSolo = false
        ..emiteError(_noAbre);
      // Los intentos rápidos (0, 2, 4, 8 y 15 s) y la pregunta.
      await _caido(b, 40);
      expect(b.capas(), isNot(contains('error')));
      expect(_visible(b, dice), isTrue, reason: b.capas().join(','));
      expect(_visible(b, 'Se perdió la conexión. Reintentando…'), isTrue);
      expect(_visible(b, 'Intentar de nuevo'), isTrue);
      expect(b.foco(), 'Intentar de nuevo');

      // Dos minutos más reintentando: siempre delante, nunca un cartel.
      var intentos = 0;
      for (var i = 0; i < 120; i++) {
        final antes = _aperturas(b);
        await _caido(b, 1);
        if (_aperturas(b) > antes) intentos++;
        expect(_visible(b, dice), isTrue, reason: 'a los ${40 + i} s');
        for (final cartel in _carteles) {
          expect(_esta(b, cartel), isFalse,
              reason: '«$cartel» a los ${40 + i} s: ${b.capas()}');
        }
      }
      expect(intentos, greaterThanOrEqualTo(2), reason: 'sigue reintentando');
      expect(_visible(b, '(intento '), isTrue, reason: 'cuenta los intentos');
      expect(b.capas(), isNot(contains('error')));
      expect(b.capas(), isNot(contains('rebufer')));
    });
  }

  testReproductor('si el proveedor rechaza (403), pantalla de error con lo '
      'que dice, también sin carteles delante', (b) async {
    await directoReproduciendo(b);
    _contesta(403, cuerpo: '<html><body>Forbidden</body></html>');
    b.motor.ordenes.clear();
    b.motor
      ..cargaSolo = false
      ..emiteError(_noAbre);
    await _caido(b, 60);
    expect(b.capas(), contains('error'));
    expect(_visible(b, 'El proveedor rechaza la conexión'), isTrue);
    expect(_visible(b, 'Intentar de nuevo'), isTrue);
    for (final cartel in _carteles) {
      expect(_esta(b, cartel), isFalse, reason: cartel);
    }
  });

  testReproductor('al volver la imagen, el aviso se va', (b) async {
    await directoReproduciendo(b);
    _contesta(200);
    b.motor.ordenes.clear();
    b.motor
      ..cargaSolo = false
      ..emiteError(_noAbre);
    await _caido(b, 40);
    expect(_visible(b, 'El proveedor respondió sin contenido'), isTrue);
    b.motor.cargaSolo = true;
    await b.t.tap(find.text('Intentar de nuevo'));
    for (var i = 0; i < 20; i++) {
      b.motor.emitePosicion(b.motor.state.position + _s);
      await b.avanza(_s);
    }
    expect(_esta(b, 'El proveedor respondió'), isFalse);
    expect(_esta(b, 'Se perdió la conexión'), isFalse);
  });

  /// El relevo avisa de que el proveedor ha contestado [url] con una página.
  void relevoRecibe(String url) {
    ProviderResponses.instance.capture(
        RawResponse(
            status: 200,
            type: 'text/html',
            body: '<html><body>Cuenta suspendida</body></html>'.codeUnits),
        url: url,
        live: true);
    LiveRelay.onEvent?.call('respuesta', const {});
  }

  Future<void> sigueViendose(PlayerBench b, int seg) async {
    for (var i = 0; i < seg; i++) {
      b.motor.emitePosicion(b.motor.state.position + _s);
      await b.avanza(_s);
    }
  }

  testReproductor('canal que se ve bien y llega una respuesta de OTRA '
      'dirección (el canal que se dejó): ni aviso ni se roba el foco',
      (b) async {
    await directoReproduciendo(b);
    await sigueViendose(b, 5);
    final foco = b.foco();
    relevoRecibe(canales()[1].url);
    await b.avanza(_s);
    expect(_esta(b, 'Se perdió la conexión'), isFalse);
    expect(_esta(b, 'El proveedor no está sirviendo'), isFalse);
    expect(_esta(b, 'Intentar de nuevo'), isFalse);
    expect(b.foco(), foco);
    // Ni medio minuto después, con la imagen parada o andando.
    await b.avanza(_s * 15);
    expect(_esta(b, 'Se perdió la conexión'), isFalse);
    await sigueViendose(b, 15);
    expect(_esta(b, 'Se perdió la conexión'), isFalse);
    expect(_esta(b, 'Intentar de nuevo'), isFalse);
    expect(b.foco(), foco);
  });

  testReproductor('a mitad de canal el proveedor pasa a contestar una '
      'página: el aviso de pérdida dice también qué contesta, y se va en '
      'cuanto vuelve la imagen', (b) async {
    await directoReproduciendo(b);
    await sigueViendose(b, 5);
    relevoRecibe(PlayerState.currentContent!.url);
    await b.avanza(_s);
    expect(_visible(b, 'Se perdió la conexión. Reintentando…'), isTrue,
        reason: b.capas().join(','));
    expect(
        _visible(
            b,
            'El proveedor no está sirviendo este contenido ahora '
            '(respuesta 200, página web).'),
        isTrue);
    expect(_visible(b, 'Cuenta suspendida'), isTrue);
    expect(_visible(b, 'Intentar de nuevo'), isTrue);
    // Vuelve la imagen: fuera al momento, sin esperar a otro repintado.
    b.motor.emitePosicion(b.motor.state.position + _s);
    await b.t.pump();
    await b.t.pump();
    expect(_esta(b, 'El proveedor no está sirviendo'), isFalse);
    expect(_esta(b, 'Se perdió la conexión'), isFalse);
    expect(_esta(b, 'Intentar de nuevo'), isFalse);
  });

  testReproductor('de un canal caído a uno bueno: el aviso desaparece y lo '
      'que aún llegue del caído no lo vuelve a poner', (b) async {
    await directoReproduciendo(b);
    final caido = PlayerState.currentContent!;
    _contesta(200);
    b.motor.ordenes.clear();
    b.motor
      ..cargaSolo = false
      ..emiteError(_noAbre);
    await _caido(b, 40);
    expect(_visible(b, 'El proveedor respondió sin contenido'), isTrue);
    expect(b.foco(), 'Intentar de nuevo');

    b.motor.cargaSolo = true;
    await b.pulsa(Tecla.canalMas);
    await b.avanza(_s * 2);
    expect(PlayerState.currentContent!.id, isNot(caido.id));
    expect(_esta(b, 'El proveedor respondió'), isFalse);
    expect(_esta(b, 'Se perdió la conexión'), isFalse);
    expect(_esta(b, 'Intentar de nuevo'), isFalse);

    // Una respuesta rezagada del canal caído.
    relevoRecibe(caido.url);
    await sigueViendose(b, 30);
    expect(_esta(b, 'El proveedor'), isFalse);
    expect(_esta(b, 'Se perdió la conexión'), isFalse);
    expect(_esta(b, 'Intentar de nuevo'), isFalse);
    expect(b.foco(), isNot('Intentar de nuevo'));
    expect(b.capas(), isNot(contains('error')));
  });
}
