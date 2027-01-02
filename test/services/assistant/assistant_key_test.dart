import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/repositories/prefs/asistente_prefs.dart';
import 'package:rensi_iptv/repositories/prefs/pref_key.dart';
import 'package:rensi_iptv/repositories/prefs/prefs_registry.dart';
import 'package:rensi_iptv/services/assistant/assistant_key_check.dart';
import 'package:rensi_iptv/services/assistant/assistant_key_relay.dart';
import 'package:rensi_iptv/services/assistant/assistant_presets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../tool/fake_assistant/fake_assistant.dart';

const _texts = KeyRelayTexts(
  language: 'es',
  rtl: false,
  title: 'Clave de DeepSeek',
  steps: ['Crea una clave', 'Pégala aquí'],
  field: 'Clave',
  send: 'Comprobar y guardar',
  saved: 'Clave guardada. Termina en …{end}',
  invalid: 'La clave no es válida',
  noBalance: 'Tu cuenta no tiene saldo',
  unreachable: 'No hay internet',
  failed: 'No se pudo comprobar',
  expired: 'Esta página ha caducado',
  privacy: 'Solo viaja por tu red',
);

void main() {
  final settings = AssistantSettings.instance;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    AssistantSettings.debugQa = true;
    settings.enabled.value = false;
    settings.on.value = false;
    settings.debugForgetStart();
  });
  tearDown(() {
    AssistantSettings.debugQa = null;
    settings.on.value = false;
    settings.debugForgetStart();
  });

  group('guardado', () {
    test('apagado hasta que hay clave; una por servicio', () async {
      expect((await settings.load()).isComplete, isFalse);
      expect(settings.enabled.value, isFalse);

      // Guardar la clave lo enciende sin más pasos.
      await settings.setKey('deepseek', '  sk-deep-1111  ');
      expect(settings.on.value, isTrue);
      expect(settings.enabled.value, isTrue);
      expect((await settings.load()).apiKey, 'sk-deep-1111');

      // Cambiar a ChatGPT: la suya aún no está; la de DeepSeek sigue guardada.
      await settings.setProvider('openai');
      expect(settings.enabled.value, isFalse);
      await settings.setKey('openai', 'sk-open-2222');
      final now = await settings.load();
      expect(now.preset.id, 'openai');
      expect(now.model, 'gpt-6-luna');
      expect(now.baseUrl, 'https://api.openai.com/v1');
      expect(await settings.keyOf('deepseek'), 'sk-deep-1111');

      // Quitar la del servicio elegido lo apaga; queda la del otro, así que
      // al volver a él sigue encendido como estaba.
      await settings.setKey('openai', '');
      expect(settings.on.value, isFalse);
      expect(settings.enabled.value, isFalse);
      await settings.setProvider('deepseek');
      expect(settings.on.value, isTrue);
      expect(settings.enabled.value, isTrue);
    });

    test('modelo propio por servicio; vacío vuelve al de fábrica', () async {
      await settings.setModel('deepseek', 'deepseek-v4-pro');
      expect((await settings.load()).model, 'deepseek-v4-pro');
      await settings.setModel('deepseek', '');
      expect((await settings.load()).model, 'deepseek-flash');
    });

    test('la clave está declarada como secreto que no sale del aparato', () {
      final secret = PrefsRegistry.findSecret('assistant.api_key.deepseek');
      expect(secret, isNotNull);
      expect(secret!.scope, PrefScope.device);
      expect(secret.scope.travels, isFalse);
      // El servicio elegido sí viaja.
      expect(PrefsRegistry.find('assistant_provider')!.scope, PrefScope.backup);
      expect(assistantProvider.coerce('custom'), isNull);
      expect(PrefsRegistry.find('qa_base_asistente')!.scope, PrefScope.device);
    });

    test('la dirección de pruebas solo vale en la app de pruebas', () async {
      SharedPreferences.setMockInitialValues(
          {'qa_base_asistente': 'http://10.0.2.2:9099/'});
      expect((await settings.load()).baseUrl, 'http://10.0.2.2:9099');
      AssistantSettings.debugQa = false;
      expect((await settings.load()).baseUrl, 'https://api.deepseek.com');
    });
  });

  for (final dialect in [FakeDialect.deepseek, FakeDialect.openai]) {
    group('comprobar al momento (${dialect.name})', () {
      late FakeAssistant fake;
      final id = dialect.name;
      var counted = 0;

      setUp(() async {
        fake = await FakeAssistant.start(dialect: dialect);
        SharedPreferences.setMockInitialValues(
            {'qa_base_asistente': fake.baseUrl});
        counted = 0;
        settings.onServiceCall = () => counted++;
      });
      tearDown(() async {
        settings.onServiceCall = null;
        // Comprobar una clave (y preguntar por los modelos) son llamadas al
        // servicio: cuentan para el tope del día, una a una.
        expect(counted, fake.requests.length + fake.modelListings,
            reason: 'llamadas contadas frente a las que recibió el servicio');
        expect(counted, greaterThan(0));
        await fake.stop();
      });

      test('buena: se guarda', () async {
        expect(await checkAndSaveAssistantKey(id, fake.apiKey), KeyCheck.saved);
        expect(await settings.keyOf(id), fake.apiKey);
      });

      test('inválida: se dice y no se guarda', () async {
        expect(await checkAndSaveAssistantKey(id, 'sk-wrong-000-key'),
            KeyCheck.invalid);
        expect(await settings.keyOf(id), isNull);
      });

      test('sin saldo: se dice distinto, y se guarda', () async {
        fake.noBalance = true;
        expect(await checkAndSaveAssistantKey(id, fake.apiKey),
            KeyCheck.noBalance);
        expect(await settings.keyOf(id), fake.apiKey);
      });

      test('el servicio retiró el modelo de fábrica: la clave se guarda igual '
          'y se pasa a uno que ofrezca hoy', () async {
        final preset = AssistantPreset.byId(id);
        final next = '${preset.defaultModel}-2';
        fake.models
          ..clear()
          ..addAll([next, 'otra-cosa']);
        expect(await checkAndSaveAssistantKey(id, fake.apiKey), KeyCheck.saved,
            reason: 'un modelo que ya no existe no es una clave inválida');
        expect(await settings.keyOf(id), fake.apiKey);
        expect(await settings.modelOf(preset), next);
        expect(fake.modelListings, 1);
        expect(fake.requests.last.body['model'], next);
      });

      test('modelo retirado y clave mala: sigue siendo «inválida»', () async {
        fake.models.clear();
        expect(await checkAndSaveAssistantKey(id, 'sk-wrong-000-key'),
            KeyCheck.invalid);
        expect(await settings.keyOf(id), isNull);
      });

      test('ningún modelo que sirva: se dice eso, no «clave inválida»',
          () async {
        fake.models
          ..clear()
          ..add('modelo-de-otra-casa');
        expect(await checkAndSaveAssistantKey(id, fake.apiKey),
            KeyCheck.noModel);
        expect(await settings.keyOf(id), fake.apiKey,
            reason: 'la clave vale: el modelo se elige en Ajustes');
      });

      test('servicio caído: no se guarda una clave sin comprobar', () async {
        fake.enqueue(const FakeReply.error(503));
        expect(await checkAndSaveAssistantKey(id, fake.apiKey),
            KeyCheck.unreachable);
        expect(await settings.keyOf(id), isNull);
      });
    });
  }

  group('qué modelo se usa', () {
    test('el primero de la lista de respaldo que el servicio siga ofreciendo',
        () {
      const p = AssistantPreset.openai;
      expect(p.pick(p.models.reversed), p.models.first);
      expect(p.pick([p.models[1], 'x']), p.models[1]);
    });

    test('si no queda ninguno, uno de conversación de la misma casa; nunca '
        'uno de imagen, voz o de otra casa', () {
      expect(
          AssistantPreset.openai.pick([
            'gpt-image-3', 'gpt-realtime-3', 'gpt-7-sol', 'gpt-7-luna', //
            'deepseek-flash',
          ]),
          'gpt-7-luna');
      expect(AssistantPreset.deepseek.pick(['deepseek-v5-pro', 'gpt-7-luna']),
          'deepseek-v5-pro');
      expect(AssistantPreset.deepseek.pick(['gpt-7-luna']), isNull);
      expect(AssistantPreset.openai.pick(const []), isNull);
    });
  });

  group('página del teléfono', () {
    late AssistantKeyRelay relay;
    final received = <String>[];
    var answer = KeyCheck.saved;
    var now = DateTime(2027, 1, 1, 12);
    final client = HttpClient();

    Future<(int, String)> call(String url, {String? key}) async {
      final req = key == null
          ? await client.getUrl(Uri.parse(url))
          : await client.postUrl(Uri.parse(url));
      if (key != null) {
        req.headers.contentType =
            ContentType('application', 'x-www-form-urlencoded');
        req.write('key=${Uri.encodeQueryComponent(key)}');
      }
      final res = await req.close();
      return (res.statusCode, await utf8.decoder.bind(res).join());
    }

    setUp(() async {
      received.clear();
      answer = KeyCheck.saved;
      now = DateTime(2027, 1, 1, 12);
      relay = (await AssistantKeyRelay.start(
        texts: _texts,
        onKey: (k) async {
          received.add(k);
          return answer;
        },
        address: InternetAddress.loopbackIPv4,
        now: () => now,
      ))!;
    });
    tearDown(() => relay.stop());

    test('formulario sin JavaScript, con idioma, etiqueta y campo oculto',
        () async {
      final (status, html) = await call(relay.url);
      expect(status, 200);
      expect(html, contains('<html lang="es" dir="ltr">'));
      expect(html, contains('<label for="k">Clave</label>'));
      expect(html, contains('type="password"'));
      expect(html, contains('<form method="post">'));
      expect(html, isNot(contains('<script')));
      expect(html, contains('Crea una clave'));
    });

    test('solo responde en su ruta al azar', () async {
      final base = relay.url.substring(0, relay.url.lastIndexOf('/'));
      expect((await call('$base/')).$1, 404);
      expect((await call('$base/otra')).$1, 404);
      expect(relay.url.split('/').last.length, 16);
    });

    test('clave buena: se guarda, dice cómo termina y no la devuelve',
        () async {
      final (_, html) = await call(relay.url, key: ' sk-prueba-\n0123456789 ');
      // Los espacios y saltos del pegado se quitan.
      expect(received, ['sk-prueba-0123456789']);
      expect(html, contains('role="status"'));
      expect(html, contains('…6789'));
      expect(html, isNot(contains('sk-prueba')));
      // De un solo uso: la página queda cerrada.
      final (status, again) = await call(relay.url);
      expect(status, 410);
      expect(again, contains('Esta página ha caducado'));
      // …pero quien recarga ve cómo acabó, sin la clave.
      expect(again, contains('…6789'));
      expect(again, isNot(contains('sk-prueba')));
      expect((await call(relay.url, key: 'sk-otra-clave-9999')).$1, 410);
      expect(received, hasLength(1));
    });

    test('inválida y sin saldo: avisos distintos', () async {
      answer = KeyCheck.invalid;
      var (_, html) = await call(relay.url, key: 'sk-mala-0000000');
      expect(html, contains('role="alert"'));
      expect(html, contains('La clave no es válida'));
      // Se puede volver a intentar.
      expect(html, contains('<form'));

      answer = KeyCheck.noBalance;
      (_, html) = await call(relay.url, key: 'sk-buena-sin-saldo');
      expect(html, contains('Tu cuenta no tiene saldo'));
      expect(html, isNot(contains('<form')));
    });

    test('sin internet: se puede repetir sin gastar intentos', () async {
      answer = KeyCheck.unreachable;
      for (var i = 0; i < 12; i++) {
        final (_, html) = await call(relay.url, key: 'sk-clave-buena-$i');
        expect(html, contains('No hay internet'));
      }
      expect(relay.isExpired, isFalse);
    });

    test('la página avisa, bajo el campo, de que la clave viaja sin cifrar '
        'por la red local (texto `asi_page_privacy`)', () async {
      final relay = await AssistantKeyRelay.start(
          texts: _texts,
          onKey: (_) async => KeyCheck.saved,
          address: InternetAddress.loopbackIPv4);
      addTearDown(relay!.stop);
      final client = HttpClient();
      addTearDown(client.close);
      final res = await (await client.getUrl(Uri.parse(relay.url))).close();
      final body = await utf8.decoder.bind(res).join();
      final form = body.indexOf('</form>');
      expect(form, isPositive);
      expect(body.indexOf(_texts.privacy), greaterThan(form),
          reason: 'sale justo debajo del formulario');
      // Lo que la app pone ahí, en los diez idiomas, es `asi_page_privacy`
      // (`keyRelayTexts`), que dice «sin cifrar».
      final source = File('lib/screens/assistant/assistant_key_screen.dart')
          .readAsStringSync();
      expect(source, contains('privacy: loc.asi_page_privacy'));
      String text(String lang) => (jsonDecode(
              File('lib/l10n/src/asistente/$lang.arb').readAsStringSync())
          as Map)['asi_page_privacy'] as String;
      expect(text('es'), contains('sin cifrar'));
      expect(text('es'), contains('wifi de confianza'));
      expect(text('en'), contains('unencrypted'));
      expect(text('fr').toLowerCase(), contains('chiffr'));
      expect(text('de').toLowerCase(), contains('verschlüssel'));
      expect(text('pt').toLowerCase(), contains('criptograf'));
    });

    test('muchas claves malas cierran la página', () async {
      answer = KeyCheck.invalid;
      for (var i = 0; i < AssistantKeyRelay.maxFailures; i++) {
        await call(relay.url, key: 'sk-mala-000000$i');
      }
      expect(relay.isExpired, isTrue);
      expect((await call(relay.url, key: 'sk-otra-mas-000')).$1, 410);
      expect(received, hasLength(AssistantKeyRelay.maxFailures));
    });

    test('caduca a los 15 minutos', () async {
      now = now.add(const Duration(minutes: 14));
      expect((await call(relay.url)).$1, 200);
      now = now.add(const Duration(minutes: 2));
      expect((await call(relay.url)).$1, 410);
      expect((await call(relay.url, key: 'sk-tarde-0000000')).$1, 410);
      expect(received, isEmpty);
    });

    test('algo que no es una clave ni llega al servicio', () async {
      final (_, html) = await call(relay.url, key: 'hola');
      expect(html, contains('La clave no es válida'));
      expect(received, isEmpty);
      final big = await call(relay.url, key: 'x' * 6000);
      expect(big.$1, 413);
    });

    test('textos con símbolos no rompen la página', () async {
      await relay.stop();
      relay = (await AssistantKeyRelay.start(
        texts: const KeyRelayTexts(
          language: 'ar',
          rtl: true,
          title: '<b>"x"</b>',
          steps: ['a & b'],
          field: 'f',
          send: 's',
          saved: '{end}',
          invalid: 'i',
          noBalance: 'n',
          unreachable: 'u',
          failed: 'f',
          expired: 'e',
          privacy: 'p',
        ),
        onKey: (_) async => KeyCheck.saved,
        address: InternetAddress.loopbackIPv4,
      ))!;
      final (_, html) = await call(relay.url);
      expect(html, contains('dir="rtl"'));
      expect(html, contains('&lt;b&gt;'));
      expect(html, contains('a &amp; b'));
    });
  });

  group('página de la clave: formularios raros', () {
    test('un «%» suelto no deja la página en blanco; ocupada no es «inválida»',
        () async {
      final gate = Completer<KeyCheck>();
      final relay = (await AssistantKeyRelay.start(
        texts: _texts,
        address: InternetAddress.loopbackIPv4,
        onKey: (_) => gate.future,
      ))!;
      addTearDown(relay.stop);
      Future<String> post(String body) async {
        final client = HttpClient();
        try {
          final req = await client.postUrl(Uri.parse(relay.url));
          req.headers.contentType =
              ContentType('application', 'x-www-form-urlencoded');
          req.write(body);
          final res = await req.close();
          return await utf8.decodeStream(res);
        } finally {
          client.close(force: true);
        }
      }

      final broken = await post('key=%E0%A4%A&x=%');
      expect(broken, contains('La clave no es válida'));
      expect(broken, contains('<form'));

      final first = post('key=sk-primera-clave-0001');
      await Future<void>.delayed(const Duration(milliseconds: 100));
      final second = await post('key=sk-segunda-clave-0002');
      expect(second, contains('No se pudo comprobar'));
      expect(second, isNot(contains('La clave no es válida')));
      gate.complete(KeyCheck.saved);
      expect(await first, contains('…0001'));
    });
  });
}
