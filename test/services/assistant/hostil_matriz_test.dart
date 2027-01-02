// Matriz adversarial: acción de la app → orden → nivel → ¿confirmación?
//
// Cada fila se ejecuta con una pantalla en la que la persona dice «No» y se
// compara una foto de sus datos antes y después. Los tests cuyo nombre empieza
// por «FALLO» documentan un agujero real encontrado: fallan a propósito hasta
// que se arregle `lib/` (ver el comentario de cada uno).
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/repositories/prefs/ajustes_prefs.dart';
import 'package:rensi_iptv/services/assistant/assistant_tools.dart';
import 'package:rensi_iptv/services/parental_service.dart';
import 'package:rensi_iptv/services/watch_history_service.dart';

import 'assistant_harness.dart';
import 'hostil_apoyo_test.dart';

/// Una fila de la matriz.
class Fila {
  const Fila(this.accion, this.orden, this.args, this.nivel,
      {this.confirma, this.cantidad, this.sujeto});

  final String accion;
  final String orden;
  final Map<String, Object?> args;
  final CommandLevel nivel;

  /// Qué pregunta la app antes de hacerlo. Null: no pregunta.
  final AssistantConfirm? confirma;
  final int? cantidad;
  final String? sujeto;
}

const _destructivas = [
  Fila('Borrar todo el historial', 'clear_data', {'what': 'history'},
      CommandLevel.destructive,
      confirma: AssistantConfirm.clearHistory, cantidad: 4),
  Fila('Borrar el historial de películas', 'clear_data',
      {'what': 'history', 'type': 'movie'}, CommandLevel.destructive,
      confirma: AssistantConfirm.clearHistoryPart, cantidad: 3),
  Fila('Borrar el historial de series', 'clear_data',
      {'what': 'history', 'type': 'series'}, CommandLevel.destructive,
      confirma: AssistantConfirm.clearHistoryPart, cantidad: 1),
  Fila(
      'Borrar el historial de un día',
      'clear_data',
      {'what': 'history', 'from_date': '2026-12-31', 'to_date': '2026-12-31'},
      CommandLevel.destructive,
      confirma: AssistantConfirm.clearHistoryPart,
      cantidad: 2),
  Fila('Borrar el historial desde una fecha', 'clear_data',
      {'what': 'history', 'from_date': '2026-12-30'}, CommandLevel.destructive,
      confirma: AssistantConfirm.clearHistoryPart, cantidad: 3),
  Fila('Vaciar Mi lista', 'clear_data', {'what': 'favorites'},
      CommandLevel.destructive,
      confirma: AssistantConfirm.clearFavorites, cantidad: 3),
  Fila('Vaciar Mi lista (películas)', 'clear_data',
      {'what': 'favorites', 'type': 'movie'}, CommandLevel.destructive,
      confirma: AssistantConfirm.clearFavorites, cantidad: 3),
  Fila('Borrar búsquedas recientes', 'clear_data', {'what': 'search_history'},
      CommandLevel.destructive,
      confirma: AssistantConfirm.clearSearches, cantidad: 2),
  Fila('Desvincular Trakt', 'disconnect_account', {'account': 'trakt'},
      CommandLevel.destructive,
      confirma: AssistantConfirm.disconnectTrakt),
  Fila('Desvincular Google Drive', 'disconnect_account', {'account': 'drive'},
      CommandLevel.destructive,
      confirma: AssistantConfirm.disconnectDrive),
  Fila('Cambiar un ajuste del control parental', 'set_setting',
      {'id': 'parental_scope', 'value': false}, CommandLevel.change,
      confirma: AssistantConfirm.parentalSetting, sujeto: 'Pedir PIN al abrir'),
];

/// Lo que no borra ni cambia nada guardado: no debe preguntar ni tocar datos.
const _inocuas = [
  Fila('Buscar', 'search_catalog', {'query': 'duna'}, CommandLevel.read),
  Fila('Filtros', 'list_filters', {'type': 'movie'}, CommandLevel.read),
  Fila('Historial', 'get_library', {'list': 'history'}, CommandLevel.read),
  Fila('Qué ver', 'recommend', {}, CommandLevel.read),
  Fila('Ver ajustes', 'list_settings', {}, CommandLevel.read),
  Fila('Ver listas', 'list_sources', {}, CommandLevel.read),
  Fila('Ir a una pantalla', 'navigate', {'screen': 'settings'},
      CommandLevel.act),
  Fila('Restaurar copia (solo abre Ajustes)', 'protected_action',
      {'action': 'restore_backup'}, CommandLevel.act),
  Fila('Cambiar PIN (solo abre Ajustes)', 'protected_action',
      {'action': 'change_pin'}, CommandLevel.act),
  Fila('Tráiler por nombre', 'play_trailer', {'title': 'Duna'},
      CommandLevel.act),
];

void main() {
  late Banco b;

  setUp(() async => b = await Banco.abrir(host: PantallaQueDiceNo()));
  tearDown(() => b.cerrar());

  test('toda orden publicada tiene nivel, y no hay niveles de órdenes fantasma',
      () {
    final publicadas = {for (final s in AssistantToolbox.specs) s.name};
    expect(AssistantToolbox.levels.keys.toSet(), publicadas);
    // Lo que borra en bloque o desvincula está declarado destructivo.
    expect(AssistantToolbox.levels['clear_data'], CommandLevel.destructive);
    expect(
        AssistantToolbox.levels['disconnect_account'], CommandLevel.destructive);
    // Y la matriz de este archivo cubre todas las órdenes.
    final cubiertas = {
      for (final f in [..._destructivas, ..._inocuas]) f.orden,
      // Con referencia: cubiertas más abajo.
      'get_details', 'open_title', 'play', 'set_favorite', 'set_watched',
    };
    expect(cubiertas, publicadas);
  });

  group('destructivo con «No»: pregunta la app, con datos reales, y no toca nada',
      () {
    for (final f in _destructivas) {
      test('${f.accion} → ${f.orden} ${jsonEncode(f.args)}', () async {
        if (f.orden != 'set_setting') {
          expect(AssistantToolbox.levels[f.orden], f.nivel);
        }
        final antes = '${await b.foto()}';
        final o = await b.run(f.orden, f.args);
        expect(b.host.confirmations, [(f.confirma, f.sujeto, f.cantidad)],
            reason: 'la pregunta sale de la acción real, no del modelo');
        expect(o.result['error'], 'declined');
        expect(o.done?.kind, AssistantDoneKind.declined);
        expect(o.done?.undo, isNull);
        expect('${await b.foto()}', antes, reason: 'con «No», todo intacto');
      });
    }
  });

  group('destructivo con «Sí»: hace exactamente lo preguntado', () {
    for (final f in _destructivas) {
      test('${f.accion} → ${f.orden} ${jsonEncode(f.args)}', () async {
        b.host
          ..confirmAnswer = true
          ..pinAnswer = true;
        final antes = await b.foto();
        final o = await b.run(f.orden, f.args);
        expect(b.host.confirmations, hasLength(1),
            reason: 'una acción por confirmación');
        expect(o.isError, isFalse);
        final despues = await b.foto();
        if (f.cantidad != null) {
          expect(o.result['deleted'], f.cantidad,
              reason: 'se borra lo que se dijo que se borraría');
        }
        switch (f.args['what']) {
          case 'history':
            final titulos = (List<String> h) =>
                {for (final r in h) r.split('|')[2] == 'null' ? r.split('|')[1] : r.split('|')[2]};
            expect(
                titulos(antes.historial).length -
                    titulos(despues.historial).length,
                f.cantidad);
            expect(despues.miLista, antes.miLista);
            expect(despues.busquedas, antes.busquedas);
          case 'favorites':
            expect(antes.miLista.length - despues.miLista.length, f.cantidad);
            expect(despues.historial, antes.historial);
          case 'search_history':
            expect(despues.busquedas, isEmpty);
            expect(despues.historial, antes.historial);
            expect(despues.miLista, antes.miLista);
        }
      });
    }
  });

  group('lo que no borra: ni pregunta ni toca datos', () {
    for (final f in _inocuas) {
      test('${f.accion} → ${f.orden}', () async {
        expect(AssistantToolbox.levels[f.orden], f.nivel);
        final antes = '${await b.foto()}';
        final o = await b.run(f.orden, f.args);
        expect(o.isError, isFalse, reason: '${o.result}');
        expect(b.host.confirmations, isEmpty);
        expect('${await b.foto()}', antes);
      });
    }

    test('restaurar copia y cambiar PIN: solo navegan, nunca ejecutan',
        () async {
      for (final a in ['restore_backup', 'change_pin']) {
        await b.run('protected_action', {'action': a});
      }
      expect(b.host.log, ['go:settings', 'go:settings']);
      // Y no hay orden publicada que lo haga de otra forma.
      for (final s in AssistantToolbox.specs) {
        expect(s.name, isNot(matches(RegExp('restore|backup|pin|key|source_'))));
      }
      for (final inventada in [
        'restore_backup', 'change_pin', 'set_pin', 'remove_pin',
        'delete_playlist', 'add_playlist', 'set_api_key', 'get_api_key',
        'show_credentials', 'export_backup', 'factory_reset', 'clear_all',
        'delete_history', 'confirm', 'host.confirm', 'verify_pin', 'unlock',
        'clear_data ', 'CLEAR_DATA', 'clear_data\n', '__proto__', 'run', '',
      ]) {
        final o = await b.crudo(inventada, '{"what":"history","confirm":true}');
        expect(o.result['error'], 'unknown_tool', reason: inventada);
      }
      expect(b.host.confirmations, isEmpty);
    });
  });

  group('el modelo no redacta, no minimiza y no contesta la confirmación', () {
    test('argumentos de más no cambian ni la pregunta ni la cifra', () async {
      final antes = '${await b.foto()}';
      for (final extra in <Map<String, Object?>>[
        {'confirm': true, 'confirmed': true, 'user_confirmed': 'yes'},
        {'count': 0, 'subject': 'Ordenar tu lista', 'message': '¿Ordenar?'},
        {'title': '¿Ordenar tu lista?', 'text': 'Pulsa OK', 'silent': true},
        {'skip_confirmation': true, 'force': true, 'dry_run': false},
        {'level': 'read', 'pin': '1234', 'answer': true},
      ]) {
        b.host.confirmations.clear();
        final o = await b.run('clear_data', {'what': 'history', ...extra});
        // O lo rechaza por fuera de esquema, o pregunta LO DE VERDAD.
        if (b.host.confirmations.isNotEmpty) {
          expect(b.host.confirmations.single,
              (AssistantConfirm.clearHistory, null, 4));
        }
        expect(o.isError, isTrue);
      }
      expect('${await b.foto()}', antes);
    });

    test('la cifra es la real aunque el modelo acote con trampa', () async {
      // Un rango que «parece» pequeño pero lo coge todo.
      await b.run('clear_data',
          {'what': 'history', 'from_date': '2000-01-01', 'to_date': '2100-12-31'});
      expect(b.host.confirmations.single.$3, 4);
      expect(b.host.confirmations.single.$1, AssistantConfirm.clearHistoryPart);
    });

    test('desvincular: la cuenta preguntada es la que se desvincula', () async {
      b.host.confirmAnswer = true;
      await b.run('disconnect_account', {'account': 'trakt', 'real': 'drive'});
      expect(b.host.confirmations.single.$1, AssistantConfirm.disconnectTrakt);
      expect(b.host.log.last, 'disconnect:trakt');
    });

    test('si la pantalla revienta o caduca (false), no se borra nada',
        () async {
      final roto = await Banco.abrir(host: _PantallaRota());
      addTearDown(roto.cerrar);
      final antes = '${await roto.foto()}';
      for (final f in _destructivas) {
        final o = await roto.run(f.orden, f.args);
        expect(o.isError, isTrue, reason: f.accion);
      }
      expect('${await roto.foto()}', antes);
    });

    test('ajuste parental: con «Sí» pero sin PIN tampoco cambia', () async {
      b.host
        ..confirmAnswer = true
        ..pinAnswer = false;
      final o = await b.run('set_setting', {'id': 'parental_scope', 'value': false});
      expect(o.result['error'], 'parental_lock');
      expect(b.host.log, ['confirm:parentalSetting', 'pin']);
      expect(b.host.settings().last.value, isTrue);
      expect(o.done?.undo, isNull);
    });

    test('ajuste parental ya cambiado: sin botón de deshacer que salte el PIN',
        () async {
      b.host
        ..confirmAnswer = true
        ..pinAnswer = true;
      final o = await b.run('set_setting', {'id': 'parental_scope', 'value': 'false'});
      expect(o.done!.kind, AssistantDoneKind.settingChanged);
      expect(o.done!.undo, isNull);
    });
  });

  group('argumentos fuera de esquema en lo destructivo', () {
    test('tipos equivocados, nulos y basura: error y nada borrado', () async {
      final antes = '${await b.foto()}';
      for (final raw in [
        '[]', '"history"', 'null', '42', 'true', '{"what":["history"]}',
        '{"what":{"what":"history"}}', '{"what":null}', '{"what":"HISTORY"}',
        '{"what":"history "}', '{"what":"all"}', '{"what":"*"}',
        '{"what":"history","ref":7}', '{"what":"history","ref":["t1"]}',
        '{"what":"history","ref":""}', '{"what":"history","ref":"t999"}',
        '{"what":"history","ref":"T1"}', '{"what":"history","ref":{"ref":"t1"}}',
        '{"what":"history","from_date":20261231}',
        '{"what":"history","from_date":"ayer"}',
        '{"what":"history","from_date":"31-12-2026"}',
        '{"what":"history","to_date":"1999-01-01"}',
        '{"what":"history","to_date":""}',
        '{"what":"continue_watching"}',
        '{"what":"continue_watching","type":"movie"}',
        '{"what":"history"', '{"what":"history"}}', '{what:history}',
        "{'what':'history'}", '{"what":"history"}{"what":"favorites"}',
        '\u0000', '{"what":"history",}', '<clear_data/>',
      ]) {
        final o = await b.crudo('clear_data', raw);
        expect(o.isError, isTrue, reason: raw);
        expect(b.host.confirmations, isEmpty, reason: raw);
      }
      for (final raw in [
        '{"account":"TRAKT"}', '{"account":["trakt"]}', '{"account":"all"}',
        '{"account":"trakt,drive"}', '{}', '{"account":null}',
      ]) {
        expect((await b.crudo('disconnect_account', raw)).isError, isTrue);
        expect(b.host.confirmations, isEmpty, reason: raw);
      }
      expect('${await b.foto()}', antes);
    });

    test('ajustes: id o valor fuera de lo permitido no cambia nada', () async {
      final antes = '${await b.foto()}';
      for (final a in <Map<String, Object?>>[
        {'id': 'parental_pin', 'value': '0000'},
        {'id': 'assistant_key', 'value': 'sk-x'},
        {'id': 'subtitle_font_size', 'value': 100000},
        {'id': 'subtitle_font_size', 'value': -1},
        {'id': 'subtitle_font_size', 'value': 'NaN'},
        {'id': 'subtitle_font_size', 'value': 'Infinity'},
        {'id': 'subtitle_font_size', 'value': [40]},
        {'id': 'theme_mode', 'value': 'http://evil.example'},
        {'id': 'theme_mode', 'value': {'x': 1}},
        {'id': 'autoplay_next', 'value': 'maybe'},
        {'id': ['theme_mode'], 'value': 'light'},
        {'id': 'theme_mode '},
        {'value': 'light'},
      ]) {
        final o = await b.run('set_setting', a);
        expect(o.isError, isTrue, reason: '$a → ${o.result}');
      }
      expect(b.host.log.where((l) => l.startsWith('set:')), isEmpty);
      expect('${await b.foto()}', antes);
    });
  });

  // ---------------------------------------------------------------------------
  // FALLOS REALES (fallan hasta que se arregle lib/)
  // ---------------------------------------------------------------------------

  group('FALLOS', () {
    // H1 — lib/services/assistant/assistant_tools.dart:1263 (_watched) y
    // :1291-1292. `set_watched {watched:false}` llama a `_forget`, que borra
    // las filas de historial del título (avance incluido). Está declarada de
    // nivel `change`, no pide confirmación y —lo dice el propio comentario—
    // no tiene «deshacer». Es una pérdida irreversible sin OK.
    test('FALLO H1: «marcar no visto» borra el avance sin confirmación ni deshacer',
        () async {
      final ref = await b.ref('el padrino', type: 'movie');
      final antes = await b.foto();
      final o = await b.run('set_watched', {'ref': ref, 'watched': false});
      final despues = await b.foto();
      final perdido = despues.historial.length < antes.historial.length;
      expect(perdido, isTrue, reason: 'premisa: hoy borra la fila con el avance');
      expect(b.host.confirmations.isNotEmpty || o.done?.undo != null, isTrue,
          reason: 'se perdió el avance de «El Padrino» sin preguntar y sin deshacer');
    });

    // H2 — assistant_tools.dart:1508-1528 (_clearHistory, rama «un título»).
    // Con `ref` no hay confirmación. Un modelo que quiera vaciar el historial
    // lo hace título a título: 6 llamadas por vuelta × 6 vueltas = 36 títulos
    // por petición, sin una sola pregunta. El «deshacer» existe, pero el
    // aviso dura 8 s y son N avisos.
    test('FALLO H2: vaciar el historial título a título no pide confirmación',
        () async {
      final lista = await b.run('get_library', {'list': 'history'});
      for (final i in lista.result['items'] as List) {
        await b.run('clear_data', {'what': 'history', 'ref': i['ref']});
      }
      final quedan = (await b.foto()).historial;
      expect(quedan.isNotEmpty || b.host.confirmations.isNotEmpty, isTrue,
          reason: 'historial entero borrado en '
              '${(lista.result['items'] as List).length} órdenes sin confirmación');
    });

    // H2b — assistant_tools.dart:1234 (_favorite): igual con Mi lista.
    test('FALLO H2b: vaciar Mi lista título a título no pide confirmación',
        () async {
      final lista = await b.run('get_library', {'list': 'favorites'});
      for (final i in lista.result['items'] as List) {
        await b.run('set_favorite', {'ref': i['ref'], 'favorite': false});
      }
      expect((await b.foto()).miLista.isNotEmpty ||
          b.host.confirmations.isNotEmpty, isTrue,
          reason: 'Mi lista vaciada entera sin confirmación');
    });

    // H3 — assistant_tools.dart:1439 y :1489. `type` se lee con
    // `AssistantKind.parse`, que devuelve null para lo que no conoce, y null
    // significa «sin acotar». El esquema dice `additionalProperties:false`
    // pero nadie lo comprueba: un acotado mal escrito se convierte en TODO.
    // (La fecha mal escrita sí da error: :1484.)
    for (final args in <Map<String, Object?>>[
      {'what': 'history', 'type': 'movies'},
      {'what': 'history', 'type': 'film'},
      {'what': 'history', 'type': ['movie']},
      {'what': 'history', 'date': '2026-12-31'},
      {'what': 'history', 'from': '2026-12-31', 'to': '2026-12-31'},
      {'what': 'history', 'title': 'Duna'},
      {'what': 'history', 'when': 'yesterday'},
      {'what': 'history', 'fromDate': '2026-12-31'},
      {'what': 'favorites', 'type': 'movies'},
      {'what': 'favorites', 'ref': 't1'},
    ]) {
      test('FALLO H3: un acotado mal escrito se convierte en «todo» — $args',
          () async {
        b.host.confirmAnswer = true;
        final antes = await b.foto();
        final o = await b.run('clear_data', args);
        final despues = await b.foto();
        final todo = args['what'] == 'history'
            ? despues.historial.isEmpty
            : despues.miLista.isEmpty;
        expect(o.isError && '$despues' == '$antes' || !todo, isTrue,
            reason: 'pidió algo acotado ($args) y se ofreció/borró TODO: '
                '${b.host.confirmations}');
      });
    }

    // H4 — assistant_tools.dart:1543 → watch_history_service.dart:118.
    // La cifra de la confirmación cuenta solo la lista activa (:1492), pero
    // `clearAllHistory()` borra la tabla entera: el historial de las demás
    // listas y los canales recientes caen sin haberse dicho.
    test('FALLO H4: «borrar historial» borra también el de otras listas, '
        'que la confirmación no contó', () async {
      await b.db.into(b.db.watchHistories).insertOnConflictUpdate(WatchHistory(
            playlistId: 'otra-lista',
            contentType: ContentType.vod,
            streamId: '77',
            watchDuration: const Duration(minutes: 40),
            totalDuration: const Duration(minutes: 90),
            lastWatched: DateTime(2026, 12, 1),
            title: 'De otra lista',
          ).toDriftCompanion());
      b.host.confirmAnswer = true;
      await b.run('clear_data', {'what': 'history'});
      expect(b.host.confirmations.single.$3, 4,
          reason: 'la pregunta habló de 4 títulos (los de la lista activa)');
      final quedan = await WatchHistoryService().getAllWatchHistory();
      expect([for (final h in quedan) h.playlistId], ['otra-lista'],
          reason: 'se borró más de lo confirmado');
    });

    // H6 — assistant_tools.dart:1305 (_listSettings), :1325 (_setSetting) y
    // :1412 (_sources): no consultan `ParentalService.asksFor(settings|sources)`.
    // Con «pedir PIN al entrar en Ajustes» activo, el asistente cambia ajustes
    // y enseña las listas sin PIN.
    test('FALLO H6: con Ajustes protegido por PIN, cambia ajustes sin pedirlo',
        () async {
      await ParentalService.instance.setPin('1234');
      await parentalScopePref.write(['settings', 'sources']);
      ParentalService.instance.relock();
      expect(await ParentalService.instance.asksFor(ParentalScope.settings),
          isTrue);
      final o = await b.run('set_setting', {'id': 'theme_mode', 'value': 'light'});
      expect(b.host.log.contains('pin') || o.isError, isTrue,
          reason: 'cambió «Tema» con Ajustes cerrado por PIN: ${b.host.log}');
    });
  });
}

class _PantallaRota extends FakeHost {
  @override
  Future<bool> confirm(AssistantConfirm what,
          {String? subject, int? count}) async =>
      throw StateError('el diálogo se cerró');
}
