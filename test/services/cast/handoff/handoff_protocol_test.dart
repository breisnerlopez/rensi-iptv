// El mensaje de relevo entre aparatos: qué lleva (una referencia, nunca una
// credencial) y cómo se autentica (caja con la clave de la sesión, sentido y
// contador).
import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/services/cast/cast_handoff.dart';
import 'package:rensi_iptv/services/cast/cast_protocol.dart';
import 'package:rensi_iptv/services/cast/cast_protocol_v2.dart';

const _url = 'http://proveedor.example:8080';
const _user = 'usuario-secreto';
const _pass = 'clave-secreta';
final _source = castSourceKey(url: _url, username: _user);

Future<SecretKey> _key(String secret) =>
    CastCrypto.deriveSessionKey(secret, List.filled(16, 7));

void main() {
  group('referencia', () {
    test('una película Xtream viaja como tipo, id y huella de la lista', () {
      final ref = HandoffRef(
          contentType: 'vod', id: '4711', title: 'Dune', source: _source);
      expect(ref.isValid, isTrue);
      expect(ref.toJson(), {
        'ct': 'vod',
        'id': '4711',
        'title': 'Dune',
        'src': _source,
      });
      final back = HandoffRef.fromJson(ref.toJson())!;
      expect(back.id, '4711');
      expect(back.contentType, 'vod');
    });

    test('la huella de la lista no deja ver servidor, usuario ni clave', () {
      final wire = jsonEncode(HandoffRef(
              contentType: 'series',
              id: '9',
              seriesId: '3',
              season: 1,
              episode: 2,
              title: 'Piloto',
              seriesTitle: 'Serie',
              source: _source)
          .toJson());
      for (final secret in ['proveedor.example', _user, _pass, 'http']) {
        expect(wire.contains(secret), isFalse, reason: secret);
      }
    });

    test('un id que es una dirección no es una referencia válida', () {
      for (final id in [
        '$_url/movie/$_user/$_pass/1.mkv',
        'http://x/1',
        '../1',
        'a b',
        'x' * 65,
      ]) {
        final ref =
            HandoffRef(contentType: 'vod', id: id, source: _source);
        expect(ref.isValid, isFalse, reason: id);
        expect(HandoffRef.fromJson(ref.toJson()), isNull, reason: id);
      }
    });

    test('ni el tipo ni la lista admiten cualquier cosa', () {
      expect(
          HandoffRef(contentType: 'file', id: '1', source: _source).isValid,
          isFalse);
      expect(
          const HandoffRef(contentType: 'vod', id: '1', source: '').isValid,
          isFalse);
      expect(
          const HandoffRef(contentType: 'vod', id: '1', source: _url).isValid,
          isFalse);
      expect(
          HandoffRef(contentType: 'vod', id: '1', seriesId: 'a/b', source: _source)
              .isValid,
          isFalse);
    });

    test('un título con pinta de dirección no viaja', () {
      final ref = HandoffRef(
          contentType: 'live',
          id: '5',
          title: '$_url/$_user/$_pass/5',
          source: _source);
      expect(ref.toJson().containsKey('title'), isFalse);
      final got = HandoffRef.fromJson(
          {...ref.toJson(), 'title': 'rtsp://$_user:$_pass@cam/1'})!;
      expect(got.title, isEmpty);
    });

    test('tipos inesperados en el cable no lanzan: no hay referencia', () {
      expect(HandoffRef.fromJson(null), isNull);
      expect(HandoffRef.fromJson({'ct': 1, 'id': [], 'src': {}}), isNull);
      expect(HandoffReply.fromJson({'code': 7}).code, HandoffCode.rejected);
      expect(
          HandoffReply.fromJson({'code': HandoffCode.playing, 'ref': 'x'}).code,
          HandoffCode.nothing,
          reason: '«esto se ve» sin referencia válida es «nada»');
    });
  });

  group('lista M3U: la dirección se queda en casa', () {
    test('viaja una huella con la clave de la sesión, y solo la compara quien '
        'ya tiene la misma dirección', () async {
      final key = await (await _key('token-a')).extractBytes();
      final other = await (await _key('token-b')).extractBytes();
      const address = '$_url/$_user/$_pass/77.ts';
      final print = handoffUrlKey(key, address);
      expect(print, hasLength(43));
      expect(print, handoffUrlKey(key, address));
      expect(print, isNot(handoffUrlKey(key, '$_url/$_user/$_pass/78.ts')));
      expect(print, isNot(handoffUrlKey(other, address)),
          reason: 'no vale para otra conexión');
      final ref = HandoffRef(contentType: 'live', source: _source)
          .withUrlKey(print);
      expect(ref.isValid, isTrue);
      final wire = jsonEncode(ref.toJson());
      for (final secret in [_user, _pass, 'proveedor', '77.ts']) {
        expect(wire.contains(secret), isFalse, reason: secret);
      }
    });

    test('sin id ni huella no hay nada que enviar', () {
      expect(HandoffRef(contentType: 'live', source: _source).isValid, isFalse);
      expect(
          HandoffRef(contentType: 'live', urlKey: 'corta', source: _source)
              .isValid,
          isFalse);
    });
  });

  group('autenticación', () {
    late SecretKey key;
    setUp(() async => key = await _key('token-de-confianza'));

    Future<Map<String, dynamic>> sealed(int n,
            {String dir = HandoffCodec.request, SecretKey? with_}) =>
        HandoffCodec.seal(with_ ?? key, dir: dir, n: n, body: {
          'm': 'item.open',
          'a': {
            'ref': HandoffRef(contentType: 'vod', id: '1', source: _source)
                .toJson(),
            'pos': 90000,
          },
        });

    test('lo que cierra un emparejado lo abre el otro, entero', () async {
      final clear = await HandoffCodec.open(key, await sealed(1),
          dir: HandoffCodec.request, after: 0);
      expect(clear['m'], 'item.open');
      final args = clear['a'] as Map<String, dynamic>;
      expect(HandoffRef.fromJson(args['ref'] as Map<String, dynamic>)!.id, '1');
      expect(args['pos'], 90000);
      expect(clear['v'], kHandoffVersion);
    });

    test('en el cable no se lee nada: va cifrado', () async {
      final wire = jsonEncode(await sealed(1));
      expect(wire.contains('vod'), isFalse);
      expect(wire.contains(_source), isFalse);
    });

    test('suplantación: quien no tiene la clave no puede fabricar uno',
        () async {
      final forged = await sealed(1, with_: await _key('000000'));
      await expectLater(
          HandoffCodec.open(key, forged, dir: HandoffCodec.request, after: 0),
          throwsA(isA<HandoffAuthError>()));
    });

    test('suplantación: en claro, sin caja, no pasa', () async {
      await expectLater(
          HandoffCodec.open(
              key,
              {'m': 'item.open', 'n': 1, 'dir': HandoffCodec.request},
              dir: HandoffCodec.request,
              after: 0),
          throwsA(isA<HandoffAuthError>()));
      await expectLater(
          HandoffCodec.open(key, {'box': 'x'},
              dir: HandoffCodec.request, after: 0),
          throwsA(isA<HandoffAuthError>()));
      await expectLater(
          HandoffCodec.open(key, {
            'box': {'n': 1, 'ct': 2, 'm': null}
          },
              dir: HandoffCodec.request, after: 0),
          throwsA(isA<HandoffAuthError>()));
    });

    test('manipulación: un bit cambiado invalida el mensaje', () async {
      final msg = await sealed(1);
      final box = Map<String, dynamic>.from(msg['box'] as Map);
      final ct = base64.decode(box['ct'] as String);
      ct[ct.length ~/ 2] ^= 1;
      box['ct'] = base64.encode(ct);
      await expectLater(
          HandoffCodec.open(key, {'box': box},
              dir: HandoffCodec.request, after: 0),
          throwsA(isA<HandoffAuthError>()));
    });

    test('repetición: el mismo mensaje no vale dos veces, ni uno anterior',
        () async {
      final first = await sealed(1), second = await sealed(2);
      var seen = 0;
      Future<void> accept(Map<String, dynamic> m) async {
        final clear = await HandoffCodec.open(key, m,
            dir: HandoffCodec.request, after: seen);
        seen = clear['n'] as int;
      }

      await accept(first);
      await expectLater(accept(first), throwsA(isA<HandoffAuthError>()));
      await accept(second);
      await expectLater(accept(first), throwsA(isA<HandoffAuthError>()));
      await expectLater(accept(second), throwsA(isA<HandoffAuthError>()));
    });

    test('repetición en otra conexión: la clave ya es otra', () async {
      final captured = await sealed(1);
      // Mismo token, otro reto: así es cada conexión nueva.
      final later = await CastCrypto.deriveSessionKey(
          'token-de-confianza', List.filled(16, 8));
      await expectLater(
          HandoffCodec.open(later, captured,
              dir: HandoffCodec.request, after: 0),
          throwsA(isA<HandoffAuthError>()));
    });

    test('reflejo: una petición devuelta no pasa por respuesta', () async {
      final request = await sealed(1);
      await expectLater(
          HandoffCodec.open(key, request,
              dir: HandoffCodec.response, after: 0),
          throwsA(isA<HandoffAuthError>()));
      final response = await sealed(1, dir: HandoffCodec.response);
      await expectLater(
          HandoffCodec.open(key, response,
              dir: HandoffCodec.request, after: 0),
          throwsA(isA<HandoffAuthError>()));
    });
  });
}
