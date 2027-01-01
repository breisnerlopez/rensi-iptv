import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/assistant/assistant_disclosure.dart';
import 'package:rensi_iptv/services/assistant/assistant_session.dart';
import 'package:rensi_iptv/services/assistant/assistant_tools.dart';
import 'package:rensi_iptv/services/parental_service.dart';
import 'package:rensi_iptv/services/playlist_service.dart';

import 'assistant_harness.dart';

/// Lo que se declara (política, ayuda, aviso previo) contra lo que de verdad
/// sale: cada campo que una orden manda al servicio tiene que estar en
/// [AssistantDisclosure.fields], y cada clase de dato, contada en los textos.
void main() {
  late AppDatabase db;
  late FakeHost host;
  late AssistantToolbox tools;

  setUp(() async {
    db = await seedAssistantCatalog();
    host = FakeHost();
    tools = AssistantToolbox(host: host, database: db);
  });
  tearDown(() async {
    AppState.currentPlaylist = null;
    await db.close();
  });

  Future<ToolOutcome> run(String name, [Map<String, Object?> args = const {}]) =>
      (tools..beginRequest()).run(name, jsonEncode(args));

  void keysOf(Object? v, Set<String> into) {
    if (v is Map) {
      for (final e in v.entries) {
        into.add('${e.key}');
        keysOf(e.value, into);
      }
    } else if (v is List) {
      for (final e in v) {
        keysOf(e, into);
      }
    }
  }

  test('ningún campo sale sin estar declarado', () async {
    final playlists = await PlaylistService.getPlaylists();
    final sent = <String>{};
    Future<ToolOutcome> send(String name,
        [Map<String, Object?> args = const {}]) async {
      final o = await run(name, args);
      keysOf(jsonDecode(AssistantToolbox.forModel(o.result, playlists)), sent);
      return o;
    }

    final found = await send('search_catalog', {'query': 'duna'});
    final movie = (found.result['items'] as List).first['ref'] as String;
    final series = ((await send('search_catalog', {'type': 'series'}))
        .result['items'] as List).first['ref'] as String;
    await send('search_catalog', {'genre': 'no-existe'});
    await send('search_catalog', {'category': 'no-existe'});
    await send('search_catalog', {'category': 'no-existe', 'type': 'series'});
    await send('search_catalog', {'type': 'live', 'category': 'no-existe'});
    await send('search_catalog', {'type': 'live', 'query': 'a'});
    await send('search_catalog', {});
    await send('list_filters', {'type': 'movie'});
    await send('list_filters', {'type': 'live'});
    await send('list_filters', {'type': 'series'});
    for (final list in const [
      'continue_watching', 'history', 'favorites', 'wishlist', 'nope', //
    ]) {
      await send('get_library', {'list': list});
    }
    await send('recommend');
    await send('recommend', {'like': movie});
    await send('get_details', {'ref': movie});
    await send('get_details', {'ref': series});
    await send('get_details', {'ref': 'zz'});
    await send('list_settings');
    await send('list_settings', {'search': 'subtítulos'});
    await send('list_sources');
    await send('set_favorite', {'ref': movie, 'favorite': true});
    await send('set_favorite', {'ref': movie, 'favorite': true});
    await send('set_watched', {'ref': movie, 'watched': true});
    for (final s in host.settings()) {
      await send('set_setting', {'id': s.id, 'value': 'valor-que-no-vale'});
    }
    await send('set_setting', {'id': 'nope', 'value': 1});
    await send('open_title', {'ref': movie});
    await send('play', {'ref': movie});
    await send('play', {'ref': series, 'season': 1, 'episode': 1});
    await send('play_trailer', {'ref': movie});
    await send('navigate', {'screen': 'home'});
    await send('navigate', {'screen': 'sources', 'source': 99});
    await send('protected_action', {'action': 'change_pin'});
    await send('clear_data', {'what': 'history', 'ref': movie});
    await send('clear_data', {'what': 'history'});
    await send('clear_data', {'what': 'favorites'});
    await send('clear_data', {'what': 'search_history'});
    await send('clear_data', {'what': 'todo', 'raro': 1});
    await send('disconnect_account', {'account': 'trakt'});
    await send('no_existe');

    final undeclared = sent.difference(AssistantDisclosure.fields.keys.toSet());
    expect(undeclared, isEmpty,
        reason: 'declara cada campo nuevo en AssistantDisclosure.fields y, '
            'si es una clase nueva de dato, cuéntalo en la política');
  });

  test('los ajustes del control parental no salen: ni nombre ni valor',
      () async {
    final o = await run('list_settings');
    final text = jsonEncode(o.result);
    expect(text, isNot(contains('parental_scope')));
    expect(text, isNot(contains('Pedir PIN')));
    // Ni al equivocarse de valor.
    final bad = await run('set_setting', {'id': 'parental_scope', 'value': 'x'});
    expect(jsonEncode(bad.result), isNot(contains('Pedir PIN')));
  });

  test('los nombres de categorías ocultas o con candado no salen, ni con el '
      'PIN ya dado', () async {
    Future<List<Object?>> names(String type) async =>
        (await run('list_filters', {'type': type})).result['categories'] as List;
    expect(await names('movie'), contains('Adultos'));
    final live = await names('live');
    expect(live.length, greaterThan(1));
    final rows = await db.select(db.categories).get();
    final hidden = rows.firstWhere((c) => c.categoryName == live.first);
    await UserPreferences.setHiddenCategories([hidden.categoryId]);
    await UserPreferences.setLockedCategories(['vx', 'lx']);
    await ParentalService.instance.setPin('1234');
    expect(await ParentalService.instance.verifyPin('1234'), isTrue);
    // Con el PIN dado tampoco: ni el nombre ni sus títulos.
    expect(await names('movie'), isNot(contains('Adultos')));
    expect(await names('live'), isNot(contains(live.first)));
    final wrong = await run(
        'search_catalog', {'type': 'live', 'category': 'no-existe'});
    expect(jsonEncode(wrong.result), isNot(contains(live.first)));
    for (final type in ['movie', 'series']) {
      final o = await run('search_catalog', {'category': 'no-existe', 'type': type});
      final text = jsonEncode(o.result);
      expect(text, contains('unknown_category_$type'));
      expect(text, isNot(contains('Adultos')));
    }
    final titles = jsonEncode(
        (await run('search_catalog', {'query': 'secreto'})).result);
    expect(titles, isNot(contains('Secreto de alcoba')));
  });

  test('el texto fijo solo lleva idioma, tipo de aparato y fecha', () {
    final text = AssistantSession.systemPrompt(AssistantContext(
        languageName: 'Spanish', isTv: true, now: DateTime(2027, 1, 31)));
    expect(text, contains('Spanish'));
    expect(text, contains('a TV'));
    expect(text, contains('2027-01-31'));
    expect(AssistantDisclosure.fixed,
        {AssistantData.device, AssistantData.request});
  });

  test('cada clase de dato declarada se cuenta en la política, en la ayuda y '
      'en el aviso previo', () {
    final es = File('docs/PRIVACIDAD.md').readAsStringSync();
    final en = File('PRIVACY_POLICY.md').readAsStringSync();
    final help = File('docs/ayuda/asistente.md').readAsStringSync();
    final arbEs = jsonDecode(
        File('lib/l10n/src/asistente/es.arb').readAsStringSync()) as Map;
    final arbEn = jsonDecode(
        File('lib/l10n/src/asistente/en.arb').readAsStringSync()) as Map;
    String part(String all, String from) {
      final i = all.indexOf(from);
      expect(i, isNonNegative, reason: from);
      final j = all.indexOf('\n### ', i + 5);
      return all.substring(i, j < 0 ? all.length : j).toLowerCase();
    }

    final docEs = part(es, '### El asistente');
    final docEn = part(en, '### The assistant');
    final helpEs = part(help, '## Qué sale de tu aparato');
    for (final d in AssistantData.values) {
      final (wordEs, wordEn) = AssistantDisclosure.words[d]!;
      expect(docEs, contains(wordEs), reason: 'PRIVACIDAD.md · ${d.name}');
      expect(docEn, contains(wordEn), reason: 'PRIVACY_POLICY.md · ${d.name}');
      expect(helpEs, contains(wordEs), reason: 'ayuda · ${d.name}');
      expect('${arbEs['asi_help_a2']}'.toLowerCase(), contains(wordEs),
          reason: 'asi_help_a2 · ${d.name}');
      expect('${arbEn['asi_help_a2']}'.toLowerCase(), contains(wordEn),
          reason: 'asi_help_a2 (en) · ${d.name}');
    }
    // El aviso previo, corto, nombra las clases grandes y remite a la ayuda.
    for (final d in AssistantDisclosure.upFront) {
      final (wordEs, wordEn) = AssistantDisclosure.words[d]!;
      expect('${arbEs['asi_privacy']}'.toLowerCase(), contains(wordEs));
      expect('${arbEn['asi_privacy']}'.toLowerCase(), contains(wordEn));
    }
    // Y que las peticiones recientes se guardan y viajan en la copia.
    expect(docEs, contains('copia'));
    expect(docEn, contains('backup'));
    expect(helpEs, contains('copia'));
  });
}
