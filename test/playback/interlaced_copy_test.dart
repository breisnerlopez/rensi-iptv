import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/playback/interlaced_copy.dart';
import 'package:rensi_iptv/repositories/prefs/decoder_prefs.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('cuándo puede aplicarse', () {
    test('solo en directo, con «Automático» y el ajuste encendido', () {
      bool allowed(
              {bool enabled = true, String decoder = 'auto', bool isLive = true}) =>
          InterlacedCopy.allowed(
              enabled: enabled, decoder: decoder, isLive: isLive);
      expect(allowed(), isTrue);
      expect(allowed(enabled: false), isFalse);
      expect(allowed(isLive: false), isFalse);
      for (final manual in ['hw_direct', 'hw_copy', 'software']) {
        expect(allowed(decoder: manual), isFalse, reason: manual);
      }
    });

    test('encendido de fábrica; recordado solo si además está en la lista',
        () async {
      SharedPreferences.setMockInitialValues({
        'interlaced_channels': [InterlacedChannels.keyOf('a')]
      });
      Future<bool> remembered(String id,
              {String decoder = 'auto', bool isLive = true}) =>
          InterlacedCopy.remembered(id, decoder: decoder, isLive: isLive);
      expect(await remembered('a'), isTrue);
      expect(await remembered('b'), isFalse);
      expect(await remembered('a', decoder: 'hw_direct'), isFalse);
      expect(await remembered('a', isLive: false), isFalse);
      await interlacedCopyEnabled.write(false);
      expect(await remembered('a'), isFalse);
    });
  });

  group('qué se hace al saber cómo es el vídeo', () {
    InterlacedMove move(
            {bool allowed = true,
            required bool interlaced,
            bool onDirect = false,
            bool onCopy = false,
            bool first = true,
            bool moved = false}) =>
        interlacedMove(
            allowed: allowed,
            interlaced: interlaced,
            onDirect: onDirect,
            onCopy: onCopy,
            first: first,
            moved: moved);

    test('entrelazado con el decodificador directo: a copia', () {
      expect(move(interlaced: true, onDirect: true), InterlacedMove.toCopy);
      expect(move(interlaced: true, onDirect: true, first: false),
          InterlacedMove.toCopy,
          reason: 'también si cambia con el canal abierto');
    });

    test('entrelazado y ya por copia, por software o en textura: nada', () {
      expect(move(interlaced: true, onCopy: true), InterlacedMove.none);
      expect(move(interlaced: true), InterlacedMove.none);
    });

    test('sin permiso no se pasa a copia', () {
      expect(move(interlaced: true, onDirect: true, allowed: false),
          InterlacedMove.none);
    });

    test('progresivo al abrir por copia: de vuelta; a mitad, no', () {
      expect(move(interlaced: false, onCopy: true), InterlacedMove.toDirect);
      expect(move(interlaced: false, onCopy: true, first: false),
          InterlacedMove.none);
      expect(move(interlaced: false, onDirect: true), InterlacedMove.none);
    });

    test('se apagó el ajuste con un canal por copia: vuelve si ya no lo es', () {
      expect(move(interlaced: false, onCopy: true, allowed: false),
          InterlacedMove.toDirect);
    });

    test('un solo cambio por canal abierto', () {
      expect(move(interlaced: true, onDirect: true, moved: true),
          InterlacedMove.none);
      expect(move(interlaced: false, onCopy: true, moved: true),
          InterlacedMove.none);
    });
  });

  group('memoria por canal', () {
    test('recuerda, olvida y dice si hay algo que guardar', () {
      final m = InterlacedChannels();
      expect(m.remember('a'), isTrue);
      expect(m.remember('a'), isFalse);
      expect(m.remember(''), isFalse);
      expect(m.has('a'), isTrue);
      expect(m.has('b'), isFalse);
      expect(m.forget('b'), isFalse);
      expect(m.forget('a'), isTrue);
      expect(m.entries, isEmpty);
    });

    test('acotada: se van los que hace más que no se ven', () {
      final m = InterlacedChannels();
      for (var i = 0; i < InterlacedChannels.limit + 5; i++) {
        m.remember('c$i');
      }
      expect(m.entries, hasLength(InterlacedChannels.limit));
      expect(m.has('c4'), isFalse);
      expect(m.has('c5'), isTrue);
      // Volver a verlo lo pone al final: no es el siguiente en irse.
      expect(m.remember('c5'), isTrue);
      m.remember('nuevo');
      expect(m.has('c5'), isTrue);
      expect(m.has('c6'), isFalse);
    });

    test('lo guardado de más o vacío se limpia al cargar', () {
      final m = InterlacedChannels(
          ['', for (var i = 0; i < InterlacedChannels.limit + 3; i++) 'c$i']);
      expect(m.entries, hasLength(InterlacedChannels.limit));
      expect(m.entries.first, 'c3');
    });

    test('se guarda un resumen del id, nunca el id (puede ser una dirección)',
        () {
      const id = 'http://panel.invalid/usuario/clave/123.ts';
      final m = InterlacedChannels()..remember(id);
      expect(m.has(id), isTrue);
      expect(m.entries.single, matches(RegExp(r'^[0-9a-f]{16}$')));
      expect(InterlacedChannels.keyOf(id), m.entries.single);
      expect(InterlacedChannels.keyOf('${id}x'), isNot(m.entries.single));
      expect(InterlacedChannels.keyOf(''), '');
      // Mil ids parecidos, mil resúmenes distintos.
      expect({for (var i = 0; i < 1000; i++) InterlacedChannels.keyOf('c$i')},
          hasLength(1000));
    });

    test('apunta en las preferencias solo lo que cambia', () async {
      SharedPreferences.setMockInitialValues({});
      await InterlacedChannels.note('a', interlaced: false);
      expect(await interlacedChannels.readOrNull(), isNull);
      await InterlacedChannels.note('a', interlaced: true);
      await InterlacedChannels.note('b', interlaced: true);
      String k(String id) => InterlacedChannels.keyOf(id);
      expect(await interlacedChannels.read(), [k('a'), k('b')]);
      await InterlacedChannels.note('a', interlaced: false);
      expect(await interlacedChannels.read(), [k('b')]);
      expect((await InterlacedChannels.load()).has('b'), isTrue);
    });
  });

  group('sombreadores de prueba', () {
    test('solo los dos que hay', () {
      expect(InterlacedShader.source('mezcla'), contains('//!HOOK MAIN'));
      expect(InterlacedShader.source('campo'), contains('//!HOOK MAIN'));
      expect(InterlacedShader.source(''), isNull);
      expect(InterlacedShader.source('otro'), isNull);
    });

    test('fuera de la app de pruebas no se toca nada', () async {
      expect(await InterlacedShader.property(active: true), isNull);
      expect(await InterlacedShader.property(active: false), isNull);
    });
  });
}
