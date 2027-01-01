// La clave del asistente no sale del aparato: ni en la copia (con o sin
// secretos), ni en el registro, ni en el informe de diagnóstico.
import 'dart:convert';
import 'dart:io';

import 'dart:ui' show Locale;

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:rensi_iptv/diagnostics/diagnostic_log.dart';
import 'package:rensi_iptv/diagnostics/diagnostic_report.dart';
import 'package:rensi_iptv/diagnostics/playback_recorder.dart';
import 'package:rensi_iptv/diagnostics/sensitive_mask.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/repositories/prefs/asistente_prefs.dart';
import 'package:rensi_iptv/services/assistant/assistant_key_check.dart';
import 'package:rensi_iptv/services/assistant/assistant_key_relay.dart';
import 'package:rensi_iptv/services/assistant/assistant_presets.dart';
import 'package:rensi_iptv/services/assistant/assistant_provider.dart';
import 'package:rensi_iptv/services/assistant/assistant_session.dart';
import 'package:rensi_iptv/services/assistant/assistant_tools.dart';
import 'package:rensi_iptv/services/assistant/openai_compatible_provider.dart';
import 'package:rensi_iptv/services/backup_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../tool/fake_assistant/fake_assistant.dart';
import '../services/assistant/assistant_harness.dart';
import '../services/backup/backup_env.dart';

const _key = 'sk-CLAVEDELASISTENTE-0123456789abcd';

void main() {
  final settings = AssistantSettings.instance;
  final env = BackupEnv();

  setUp(() async {
    await env.setUp();
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    AssistantSettings.debugQa = true;
    await settings.setProvider('openai');
    await settings.setKey('openai', _key);
    await settings.setKey('deepseek', '$_key-ds');
    await assistantRecent.write(['¿Qué veo esta noche?']);
  });
  tearDown(() async {
    AssistantSettings.debugQa = null;
    await env.tearDown();
  });

  test('la copia lleva el servicio; nunca la clave ni lo pedido',
      () async {
    for (final includeSecrets in [false, true]) {
      for (final settingsOnly in [false, true]) {
        final bytes = await BackupService.exportBackupBytes(
          includeSecrets: includeSecrets,
          settingsOnly: settingsOnly,
          passphrase: includeSecrets ? 'una frase larga de paso' : null,
        );
        final text = latin1.decode(bytes);
        expect(text, isNot(contains(_key)));
        if (!includeSecrets) {
          final file = jsonDecode(text) as Map<String, dynamic>;
          final plain = utf8
              .decode(gzip.decode(base64.decode(file['payload'] as String)));
          expect(plain, isNot(contains(_key)));
          expect(plain, isNot(contains('assistant.api_key')));
          expect(plain, contains('assistant_provider'));
          expect(plain, contains('openai'));
          // Lo dicho al asistente se queda en el aparato.
          expect(plain, isNot(contains('¿Qué veo esta noche?')));
          expect(plain, isNot(contains('assistant_recent')));
        }
      }
    }
    // Y sigue en el aparato.
    expect(await settings.keyOf('openai'), _key);
  });

  test('ni el registro ni el informe la ven, aunque el servicio la repita',
      () async {
    final dir = Directory.systemTemp.createTempSync('rensi_asistente');
    addTearDown(() => dir.deleteSync(recursive: true));
    final log = DiagnosticLog()..attach(dir);
    final printed = <String>[];
    final printBefore = debugPrint;
    debugPrint = (m, {wrapWidth}) => printed.add('$m');
    addTearDown(() => debugPrint = printBefore);

    await initializeDateFormatting('es');
    HttpOverrides.global = null; // el simulado es un servidor de verdad
    final db = await seedAssistantCatalog();
    final fake = await FakeAssistant.start(dialect: FakeDialect.openai, apiKey: _key);
    addTearDown(fake.stop);
    AssistantConfig config(String key) => AssistantConfig(
          preset: AssistantPreset.openai,
          baseUrl: fake.baseUrl,
          model: AssistantPreset.openai.defaultModel,
          apiKey: key,
        );

    // Un servicio maleducado: devuelve la clave dentro del error.
    fake.enqueue(FakeReply.error(500, error: {
      'message': 'Internal error while using key $_key',
      'type': 'server_error',
    }));
    fake.enqueue(const FakeReply.tools([
      FakeToolCall('search_catalog', {'query': 'duna'}),
    ]));
    fake.enqueue(const FakeReply.text('Aquí la tienes.'));

    final session = AssistantSession(
      toolbox: AssistantToolbox(host: FakeHost(), database: db),
      context: () => const AssistantContext(languageName: 'Spanish', isTv: true),
      providerFor: OpenAiCompatibleProvider.new,
      loadConfig: () async => config(_key),
      onOrder: (order, done) =>
          log.info('asistente', done == null ? order : '$order: ${done.name}'),
    );
    await session.ask('busca duna');
    final failed = session.turns.single;
    expect(failed.error, AssistantErrorKind.server);
    log.warning('asistente', 'fallo: ${failed.error}');
    await session.retry();
    expect(session.turns.last.state, TurnState.done);

    // Una clave mala también pasa por la comprobación.
    final check = await checkAndSaveAssistantKey('openai', 'sk-otra-clave-mala-000',
        providerFor: (c) => OpenAiCompatibleProvider(config(c.apiKey)));
    expect(check, KeyCheck.invalid);

    expect(log.entries.map((e) => e.toText()).join('\n'), contains('search_catalog'));
    final mask = SensitiveMask(salt: 'sal');
    final report = DiagnosticReport(
      DiagnosticData(playback: PlaybackSummary(startedAt: DateTime(2027))),
      lookupAppLocalizations(const Locale('es')),
      now: DateTime(2027, 1, 1),
    ).toText(mask, log: log.entries.toList());
    log.detach();
    final everything = [
      ...printed,
      for (final e in log.entries) e.toText(),
      for (final f in dir.listSync().whereType<File>()) f.readAsStringSync(),
      report,
    ].join('\n');
    expect(everything, contains('asistente'));
    expect(everything, isNot(contains(_key)));
    expect(everything, isNot(contains('CLAVEDELASISTENTE')));
    expect(everything, isNot(contains('sk-otra-clave-mala')));
    session.dispose();
  });
}
