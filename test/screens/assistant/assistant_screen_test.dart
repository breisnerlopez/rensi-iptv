// El apartado «Asistente» con el mando: pedir, ver tarjetas con foco, deshacer,
// fallos con salida, y la pantalla de la clave. El servicio es un guion.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:rensi_iptv/screens/settings/registry/settings_registry.dart';
import 'package:rensi_iptv/screens/settings/registry/tv_only_settings.dart';
import 'package:rensi_iptv/services/commands/tv_only_prompts.dart';
import 'package:rensi_iptv/widgets/cast/cast_remote_input.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/repositories/prefs/ajustes_prefs.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/repositories/prefs/asistente_prefs.dart';
import 'package:rensi_iptv/screens/assistant/assistant_app_host.dart';
import 'package:rensi_iptv/screens/assistant/assistant_key_screen.dart';
import 'package:rensi_iptv/screens/assistant/assistant_screen.dart';
import 'package:rensi_iptv/screens/assistant/assistant_settings_card.dart';
import 'package:rensi_iptv/services/assistant/assistant_key_relay.dart';
import 'package:rensi_iptv/services/assistant/assistant_presets.dart';
import 'package:rensi_iptv/services/assistant/assistant_provider.dart';
import 'package:rensi_iptv/services/assistant/assistant_session.dart';
import 'package:rensi_iptv/services/assistant/assistant_tools.dart';
import 'package:rensi_iptv/services/parental_service.dart';
import 'package:rensi_iptv/services/player_state.dart';
import 'package:rensi_iptv/widgets/player-buttons/cinema_touch_section.dart';
import 'package:rensi_iptv/widgets/player-buttons/video_settings_widget.dart';

import '../../integration/harness.dart';
import '../../services/assistant/assistant_harness.dart' show FakeHost;

const _key = 'sk-prueba-0123456789';

final _playlist = Playlist(
  id: 'p',
  name: 'Mi lista',
  type: PlaylistType.xtream,
  url: 'http://servidor.example',
  username: 'u',
  password: 'c',
  createdAt: DateTime(2026),
);

/// El servicio, con las respuestas en cola.
class _Script implements AssistantProvider {
  _Script(this.replies);
  final List<Object> replies;
  final List<List<ChatMessage>> seen = [];
  Completer<void>? hold;

  @override
  Future<ChatTurn> chat(List<ChatMessage> messages,
      {List<ToolSpec> tools = const [],
      void Function(String delta)? onText,
      AssistantCancel? cancel}) async {
    seen.add(List.of(messages));
    if (hold != null) {
      await Future.any([hold!.future, if (cancel != null) cancel.whenCancelled]);
      if (cancel?.isCancelled ?? false) {
        throw const AssistantException(AssistantErrorKind.cancelled);
      }
    }
    final next = replies.removeAt(0);
    if (next is AssistantException) throw next;
    final turn = next as ChatTurn;
    if (turn.text.isNotEmpty) onText?.call(turn.text);
    return turn;
  }

  @override
  Future<void> test() async {}

  @override
  void close() {}
}

/// Herramientas de mentira: tres películas y un cambio con deshacer.
class _Tools extends AssistantToolbox {
  _Tools(AssistantHost host) : super(host: host);
  int undone = 0;

  AssistantItem _item(int i, String title) => AssistantItem(
        categoryId: i == 1 ? 'oculta' : 'normal',
        ref: 't$i',
        kind: AssistantKind.movie,
        playlist: _playlist,
        id: '$i',
        title: title,
        image: '',
        resolve: () async => null,
      );

  @override
  Future<ToolOutcome> run(String name, String rawArguments) async {
    switch (name) {
      case 'search_catalog':
        return ToolOutcome({'count': 3}, cards: [
          _item(1, 'Duna'),
          _item(2, 'Alien'),
          _item(3, 'Heat'),
        ]);
      case 'set_favorite':
        return ToolOutcome({'ok': true},
            done: AssistantDone(AssistantDoneKind.favoriteAdded,
                subject: 'Duna', undo: () async => undone++));
      case 'set_setting':
        return ToolOutcome({'ok': true},
            done: AssistantDone(AssistantDoneKind.settingChanged,
                subject: 'Tamaño de los subtítulos',
                before: '40',
                value: '50',
                undo: () async => undone++));
    }
    return ToolOutcome.error('unknown_tool');
  }
}

/// El título de la tarjeta que tiene el foco.
String? focusedCard() => FocusManager.instance.primaryFocus?.context
    ?.findAncestorWidgetOfExactType<RensiPosterCard>()
    ?.title;

ChatTurn _calls(List<String> names) => ChatTurn(text: '', toolCalls: [
      for (final (i, n) in names.indexed) ToolCall(id: 'c$i', name: n, arguments: '{}'),
    ]);

void main() {
  late FakeHost host;
  late _Tools tools;
  late _Script script;
  late AssistantSession session;

  setUpAll(loadFonts);
  setUp(() async {
    await setUpHarness();
    AssistantSettings.debugQa = false;
    host = FakeHost();
    tools = _Tools(host);
  });
  tearDown(() async {
    session.dispose();
    await tearDownHarness();
  });

  AssistantConfig config([String key = _key]) => AssistantConfig(
        preset: AssistantPreset.deepseek,
        baseUrl: AssistantPreset.deepseek.baseUrl,
        model: AssistantPreset.deepseek.defaultModel,
        apiKey: key,
      );

  void start(List<Object> replies, {void Function()? onServiceCall}) {
    script = _Script(replies);
    session = AssistantSession(
      onServiceCall: onServiceCall,
      toolbox: tools,
      context: () => const AssistantContext(languageName: 'Spanish', isTv: true),
      providerFor: (_) => script,
      loadConfig: () async => config(),
      playlists: () async => [_playlist],
    );
  }

  Future<void> open(WidgetTester tester,
      {bool tv = true, String? request, bool withKey = true}) async {
    if (withKey) {
      await AssistantSettings.instance.setKey('deepseek', _key);
    } else {
      await AssistantSettings.instance.setKey('deepseek', '');
    }
    await pumpScreen(
      tester,
      AssistantScreen(
        session: session,
        host: host,
        tv: tv,
        initialRequest: request,
        dictate: (_) async => 'ponme algo de risa',
      ),
      size: tv ? tvSize : phoneSize,
    );
  }

  testWidgets('con el mando: petición hecha, tarjetas con foco y se abre',
      (tester) async {
    start([
      _calls(['search_catalog']),
      const ChatTurn(text: 'Tres para esta noche.'),
    ]);
    await open(tester);
    expect(find.text('¿Qué te apetece ver?'), findsOneWidget);
    // El foco nace en la primera petición hecha.
    expect(focusedLabel(), contains('¿Qué veo esta noche?'));
    await ok(tester);
    await settle(tester);

    expect(find.text('Te he entendido: ¿Qué veo esta noche?'), findsOneWidget);
    expect(find.text('Tres para esta noche.'), findsOneWidget);
    expect(find.text('Duna'), findsWidgets);
    // Al contestar, el foco cae en la primera tarjeta.
    expect(focusedCard(), 'Duna');
    await right(tester);
    expect(focusedCard(), 'Alien');
    await ok(tester);
    await settle(tester);
    expect(host.log, contains('open:Alien'));
    // Continuaciones y «Nueva petición».
    expect(find.text('Otras distintas'), findsOneWidget);
    expect(find.text('Nueva petición'), findsOneWidget);
    // El modelo no recibió nada del proveedor.
    final sent = script.seen.expand((m) => m).map((m) => m.content).join('\n');
    expect(sent, isNot(contains('servidor.example')));
    // Lo pedido queda en «Pedido hace poco».
    expect(await assistantRecent.read(), ['¿Qué veo esta noche?']);
  });

  testWidgets('«lo hice» con Deshacer y ajuste con antes → después',
      (tester) async {
    start([
      _calls(['set_favorite', 'set_setting']),
      const ChatTurn(text: 'Hecho.'),
    ]);
    await open(tester, request: 'guarda Duna y sube los subtítulos');
    await settle(tester);
    expect(find.text('Duna: añadida a Mi lista'), findsOneWidget);
    expect(find.text('Tamaño de los subtítulos: 40 → 50'), findsOneWidget);
    expect(find.text('Deshacer'), findsNWidgets(2));
    await tester.tap(find.text('Deshacer').first);
    await settle(tester);
    expect(tools.undone, 1);
    expect(find.textContaining('Deshecho'), findsOneWidget);
    expect(find.text('Deshacer'), findsOneWidget);
    // A los 8 s el botón se retira solo; lo hecho sigue escrito.
    await tester.pump(AssistantScreen.undoFor);
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Deshacer'), findsNothing);
    expect(find.text('Tamaño de los subtítulos: 40 → 50'), findsOneWidget);
  });

  testWidgets('cada fallo dice qué pasa y deja salir a Buscar a mano',
      (tester) async {
    start([
      const AssistantException(AssistantErrorKind.quota),
    ]);
    await open(tester, request: 'algo de miedo');
    await settle(tester);
    expect(find.text('Tu cuenta de DeepSeek no tiene saldo'), findsOneWidget);
    expect(find.text('Buscar a mano'), findsOneWidget);
    // Sin saldo, reintentar no arregla nada.
    expect(find.text('Reintentar'), findsNothing);
    expect(focusedLabel(), contains('Buscar a mano'));
    for (final banned in ['API', 'token', 'modelo', '402', '429']) {
      expect(find.textContaining(banned), findsNothing, reason: banned);
    }
  });

  testWidgets('sin internet: Reintentar repite la petición', (tester) async {
    start([
      const AssistantException(AssistantErrorKind.network),
      const ChatTurn(text: 'Ya está.'),
    ]);
    await open(tester, request: 'algo corto');
    await settle(tester);
    expect(find.text('No hay internet'), findsOneWidget);
    expect(focusedLabel(), contains('Reintentar'));
    await ok(tester);
    await settle(tester);
    expect(find.text('Ya está.'), findsOneWidget);
    expect(find.text('No hay internet'), findsNothing);
  });

  testWidgets('a los 8 s avisa de que tarda y ATRÁS cancela sin salir',
      (tester) async {
    start([const ChatTurn(text: 'tarde')]);
    script.hold = Completer<void>();
    await open(tester, request: 'algo largo');
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Pensando…'), findsOneWidget);
    await tester.pump(const Duration(seconds: 8));
    expect(find.text('Tarda más de lo normal. Atrás para cancelar.'),
        findsOneWidget);
    await tester.binding.handlePopRoute(); // ATRÁS del mando
    await settle(tester);
    expect(find.byType(AssistantScreen), findsOneWidget);
    expect(find.text('Cancelado'), findsOneWidget);
    expect(session.busy, isFalse);
  });

  testWidgets('dictar manda la frase entera', (tester) async {
    start([const ChatTurn(text: 'Vale.')]);
    await open(tester);
    await tester.tap(find.text('Dictar'));
    await settle(tester);
    expect(find.text('Te he entendido: ponme algo de risa'), findsOneWidget);
  });

  testWidgets('«Borrar conversación» quita turnos y peticiones recientes',
      (tester) async {
    start([const ChatTurn(text: 'Vale.')]);
    await open(tester, request: 'hola');
    await settle(tester);
    expect(await assistantRecent.read(), ['hola']);
    await tester.tap(find.text('Borrar conversación'));
    await settle(tester);
    expect(session.turns, isEmpty);
    expect(await assistantRecent.read(), isEmpty);
    expect(find.text('Pedido hace poco'), findsNothing);
  });

  testWidgets('ARRIBA llega a un turno de solo texto y OK lo vuelve a pedir',
      (tester) async {
    start([
      const ChatTurn(text: 'No tienes nada así.'),
      const ChatTurn(text: 'Sigue sin haber.'),
    ]);
    await open(tester, request: 'algo imposible');
    await settle(tester);
    // Sin tarjetas, el foco queda en «Dictar»; ARRIBA sube al turno.
    expect(focusedLabel(), contains('Dictar'));
    await up(tester);
    expect(
        FocusManager.instance.primaryFocus?.context
            ?.findAncestorWidgetOfExactType<RensiFocusable>()
            ?.key,
        const ValueKey('f:asistente:turno-0'));
    await ok(tester);
    await settle(tester);
    expect(session.turns, hasLength(2));
    expect(session.turns.last.question, 'algo imposible');
    expect(find.text('Sigue sin haber.'), findsOneWidget);
  });

  testWidgets('tope del día alcanzado: lo dice y no pide nada al servicio',
      (tester) async {
    start([const ChatTurn(text: 'no debería llegar')]);
    await AssistantSettings.instance.setKey('deepseek', _key);
    await pumpScreen(
      tester,
      AssistantScreen(
        session: session,
        host: host,
        tv: true,
        dictate: (_) async => 'ponme algo de risa',
        limitReached: () async => 25,
      ),
      size: tvSize,
    );
    await ok(tester);
    await settle(tester);
    expect(find.textContaining('Has llegado a tu tope de hoy (25 llamadas al servicio)'),
        findsOneWidget);
    expect(script.seen, isEmpty);
    expect(session.turns, isEmpty);
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('«Reintentar» es otra llamada al servicio: cuenta y respeta el tope',
      (tester) async {
    var counted = 0;
    start([
      const AssistantException(AssistantErrorKind.network),
      const AssistantException(AssistantErrorKind.network),
      const ChatTurn(text: 'no debería llegar'),
    ], onServiceCall: () => counted++);
    await AssistantSettings.instance.setKey('deepseek', _key);
    int? cap;
    await pumpScreen(
      tester,
      AssistantScreen(
        session: session,
        host: host,
        tv: true,
        dictate: (_) async => 'ponme algo de risa',
        limitReached: () async => cap,
      ),
      size: tvSize,
    );
    await ok(tester);
    await settle(tester);
    expect((counted, script.seen.length), (1, 1));
    expect(focusedLabel(), contains('Reintentar'));
    await ok(tester);
    await settle(tester);
    expect((counted, script.seen.length), (2, 2),
        reason: 'la repetida también gasta');
    // Ya en el tope: Reintentar lo dice y no llama al servicio.
    cap = 25;
    expect(focusedLabel(), contains('Reintentar'));
    await ok(tester);
    await settle(tester);
    expect((counted, script.seen.length), (2, 2));
    expect(find.textContaining('Has llegado a tu tope de hoy (25 llamadas al servicio)'),
        findsOneWidget);
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('las tarjetas pasan por la puerta de conexiones: con todas '
      'ocupadas, mantener pulsado no reproduce', (tester) async {
    start([
      _calls(['search_catalog']),
      const ChatTurn(text: 'Mira estas.'),
    ]);
    await open(tester, tv: false, request: 'algo');
    await settle(tester);
    host.full = true;
    await tester.longPress(find.text('Duna').first);
    await settle(tester);
    expect(host.log.where((l) => l.startsWith('play:')), isEmpty);
    expect(find.textContaining('no admite más conexiones'), findsOneWidget);
    host.full = false;
    await tester.pump(const Duration(seconds: 10));
    await tester.longPress(find.text('Duna').first);
    await settle(tester);
    expect(host.log.where((l) => l.startsWith('play:')), hasLength(1));
  });

  testWidgets('poner la clave pide el PIN de Ajustes cuando Ajustes lo tiene: '
      'sin darlo no se llega a la pantalla de la clave', (tester) async {
    start([]);
    await tester.runAsync(() async {
      await ParentalService.instance.setPin('1234');
      await parentalScopePref.write(['settings']);
    });
    ParentalService.instance.relock();
    addTearDown(ParentalService.instance.relock);
    await open(tester, tv: false, withKey: false);
    await tester.tap(find.text('Poner la clave'));
    await settle(tester);
    expect(find.byType(AssistantKeyScreen), findsNothing,
        reason: 'antes va el PIN');
    expect(find.byType(Dialog), findsOneWidget);
    // Se va sin darlo: sigue sin abrirse.
    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(find.byType(Dialog), findsNothing);
    expect(find.byType(AssistantKeyScreen), findsNothing);

    // Sin PIN en Ajustes, entra directo.
    await tester.runAsync(() => parentalScopePref.write(const []));
    await tester.tap(find.text('Poner la clave'));
    await settle(tester);
    expect(find.byType(AssistantKeyScreen), findsOneWidget);
  });

  testWidgets('fila «Asistente» del reproductor sin clave: abre el panel y '
      'lleva a poner la clave, igual que el menú', (tester) async {
    start([]);
    await AssistantSettings.instance.setKey('deepseek', '');
    PlayerState.showVideoSettings = false;
    AssistantSettings.instance.on.value = true; // encendido en Ajustes
    addTearDown(() => AssistantSettings.instance.on.value = false);
    await pumpScreen(
        tester, const Scaffold(body: Center(child: VideoSettingsWidget())));
    await tester.tap(find.byIcon(Icons.settings));
    await settle(tester);
    final row = find.byKey(const ValueKey('f:reproductor:asistente'));
    expect(row, findsOneWidget, reason: 'la fila está aunque no haya clave');
    await tester.ensureVisible(row);
    await settle(tester);
    await tester.tap(row);
    await settle(tester);
    expect(find.byKey(const ValueKey('f:reproductor:asistente')), findsNothing,
        reason: 'el panel de ajustes se cierra');
    expect(find.byType(AssistantScreen), findsOneWidget);
    expect(
        find.text(
            'Escanea el código para poner tu clave. El servicio la cobra aparte.'),
        findsOneWidget);
    expect(find.text('Poner la clave'), findsOneWidget);
    expect(find.text('Dictar'), findsNothing);
    await tester.binding.handlePopRoute();
    await settle(tester);
  });

  testWidgets('una tarjeta que ya estaba en pantalla no abre lo que se '
      'ocultó después: se retira', (tester) async {
    start([
      _calls(['search_catalog']),
      const ChatTurn(text: 'Mira estas.'),
    ]);
    await open(tester, tv: false, request: 'algo');
    await settle(tester);
    expect(find.text('Duna'), findsWidgets);
    // Se oculta su categoría después de salir la tarjeta.
    await tester.runAsync(() => UserPreferences.setHiddenCategories(['oculta']));
    await tester.tap(find.text('Duna').first);
    await settle(tester);
    expect(host.log.where((l) => l.startsWith('open') || l.startsWith('play')),
        isEmpty,
        reason: 'ni se abre ni se reproduce');
    expect(find.text('Duna'), findsNothing, reason: 'la tarjeta se retira');
    expect(find.text('Alien'), findsWidgets, reason: 'las demás siguen');
    await tester.longPress(find.text('Alien').first);
    await settle(tester);
    expect(host.log.where((l) => l.startsWith('play:')), hasLength(1));
  });

  testWidgets('sin clave: lo dice y lleva a ponerla', (tester) async {
    start([]);
    await open(tester, withKey: false);
    expect(
        find.text(
            'Escanea el código para poner tu clave. El servicio la cobra aparte.'),
        findsOneWidget);
    expect(focusedLabel(), contains('Poner la clave'));
    expect(find.text('Dictar'), findsNothing);
  });

  testWidgets('en el teléfono: campo para escribir y enviar', (tester) async {
    start([
      _calls(['search_catalog']),
      const ChatTurn(text: 'Mira estas.'),
    ]);
    await open(tester, tv: false);
    await tester.enterText(
        find.byKey(const ValueKey('asistente_campo')), 'algo de risa');
    await tester.tap(find.byKey(const ValueKey('f:asistente:enviar')));
    await settle(tester);
    expect(find.text('Mira estas.'), findsOneWidget);
    expect(find.text('Duna'), findsWidgets);
    expect(tester.takeException(), isNull);
    // En el teléfono los títulos van en lista, no en carrusel.
    expect(find.byType(RensiPosterCard), findsNothing);
    expect(find.byType(RensiListRow), findsNWidgets(3));
    await tester.tap(find.text('Alien'));
    await settle(tester);
    expect(host.log, contains('open:Alien'));
  });

  group('la clave', () {
    testWidgets('TV: QR, clave mala, clave buena y nunca se enseña',
        (tester) async {
      start([]);
      Future<KeyCheck> Function(String)? deliver;
      final checked = <String>[];
      await pumpScreen(
        tester,
        AssistantKeyScreen(
          preset: AssistantPreset.deepseek,
          tv: true,
          startRelay: ({required texts, required onKey}) async {
            deliver = onKey;
            expect(texts.title, 'Clave de DeepSeek');
            return null;
          },
          check: (id, key) async {
            checked.add('$id:$key');
            return key == _key ? KeyCheck.saved : KeyCheck.invalid;
          },
        ),
      );
      // Sin red local no hay código: se puede escribir.
      expect(find.textContaining('no está en una red local'), findsOneWidget);
      expect(focusedLabel(), contains('Escribir la clave'));

      await deliver!('sk-mala-000000000');
      await settle(tester);
      expect(find.text('La clave no es válida'), findsOneWidget);

      await deliver!(_key);
      await tester.pump();
      expect(find.text('Clave guardada. Termina en …6789'), findsOneWidget);
      expect(find.textContaining('sk-prueba'), findsNothing);
      expect(checked, ['deepseek:sk-mala-000000000', 'deepseek:$_key']);
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('el mando del móvil no pone SU clave (desviaría las preguntas '
        'a otra cuenta): ni abre «Escribir la clave», ni teclea, ni enciende '
        'el asistente en Ajustes', (tester) async {
      start([]);
      TvOnlyPrompts.reset();
      addTearDown(TvOnlyPrompts.reset);
      final checked = <String>[];
      await pumpScreen(
        tester,
        AssistantKeyScreen(
          preset: AssistantPreset.deepseek,
          tv: true,
          startRelay: ({required texts, required onKey}) async => null,
          check: (id, key) async {
            checked.add('$id:$key');
            return KeyCheck.saved;
          },
        ),
      );
      expect(focusedLabel(), contains('Escribir la clave'));
      expect(TvOnlyPrompts.navigable, isTrue, reason: 'es una zona delicada');
      for (final k in ['ok', 'enter', 'left', 'right', 'menu']) {
        expect(CastRemoteInput.handle(k), isFalse, reason: k);
      }
      expect(CastRemoteInput.handle('text', text: 'sk-la-del-atacante-0001'),
          isFalse);
      await settle(tester);
      expect(find.byType(EditableText), findsNothing,
          reason: 'no llegó a abrir el campo');
      expect(checked, isEmpty);
      // Con el campo ya abierto por quien está delante, tampoco escribe.
      await dpad(tester, LogicalKeyboardKey.select);
      expect(find.byType(EditableText), findsOneWidget);
      expect(CastRemoteInput.handle('text', text: 'sk-la-del-atacante-0001'),
          isFalse);
      expect(CastRemoteInput.handle('enter'), isFalse);
      await settle(tester);
      expect(
          tester.widget<EditableText>(find.byType(EditableText)).controller.text,
          isEmpty);
      expect(checked, isEmpty);

      // El interruptor y la tarjeta del asistente en Ajustes: filas solo-TV.
      final rows = {for (final e in SettingsRegistry.entries) e.id: e};
      for (final id in [assistantOn.name, 'assistant']) {
        expect(settingIsTvOnly(rows[id]!), isTrue, reason: id);
      }
    });

    testWidgets('Ajustes: servicio, cómo termina la clave y quitarla',
        (tester) async {
      start([]);
      await AssistantSettings.instance.setKey('deepseek', _key);
      await pumpScreen(
          tester,
          Scaffold(
            body: SingleChildScrollView(
              child: AssistantSettingsCard(providerFor: (_) => _Script([])),
            ),
          ));
      expect(find.text('DeepSeek'), findsOneWidget);
      expect(find.text('Termina en …6789'), findsOneWidget);
      expect(find.textContaining('sk-prueba'), findsNothing);
      expect(
          find.text(
              'Para contestar se envían a DeepSeek tu petición, títulos de tu catálogo, lo que has visto o guardado y tus ajustes. Nunca tus contraseñas ni el PIN. El detalle, en la ayuda.'),
          findsOneWidget);
      await tester.tap(find.text('Comprobar que funciona'));
      await settle(tester);
      expect(find.text('DeepSeek responde. Todo listo.'), findsOneWidget);
      await tester.pump(const Duration(seconds: 10));

      // Cambiar de servicio: ChatGPT no tiene clave todavía.
      await tester.tap(find.text('Servicio'));
      await settle(tester);
      await tester.tap(find.text('ChatGPT').last);
      await settle(tester);
      expect(find.text('Sin poner'), findsOneWidget);
      expect(AssistantSettings.instance.enabled.value, isFalse);
      // La de DeepSeek sigue guardada.
      expect(await AssistantSettings.instance.keyOf('deepseek'), _key);

      await AssistantSettings.instance.setProvider('deepseek');
      await settle(tester);
      await tester.tap(find.text('Quitar clave'));
      await settle(tester);
      expect(await AssistantSettings.instance.keyOf('deepseek'), isNull);
      expect(find.text('Sin poner'), findsOneWidget);
      await tester.pump(const Duration(seconds: 10));
    });
  });

  group('confirmación en pantalla', () {
    Future<AssistantAppHost> mount(WidgetTester tester) async {
      start([]);
      late BuildContext ctx;
      await pumpScreen(tester, Builder(builder: (c) {
        ctx = c;
        return const Scaffold(body: SizedBox.expand());
      }));
      return AssistantAppHost(() => ctx);
    }

    testWidgets('la escribe la app, con la cantidad, y el foco en Cancelar',
        (tester) async {
      final appHost = await mount(tester);
      final answer = appHost.confirm(AssistantConfirm.clearHistory, count: 312);
      await settle(tester);
      expect(
          find.text(
              '¿Borrar 312 títulos del historial? No se puede deshacer. '
              'Incluye lo visto en categorías ocultas o protegidas con PIN.'),
          findsOneWidget);
      expect(find.text('Sí, borrar 312'), findsOneWidget);
      expect(focusedLabel(), contains('Cancelar'));
      await ok(tester);
      await settle(tester);
      expect(await answer, isFalse);
    });

    testWidgets('aceptar hay que buscarlo; y a los 60 s caduca como un no',
        (tester) async {
      final appHost = await mount(tester);
      var answer = appHost.confirm(AssistantConfirm.clearFavorites, count: 1);
      await settle(tester);
      expect(find.text('¿Quitar 1 título de Mi lista? No se puede deshacer.'),
          findsOneWidget);
      await tester.tap(find.text('Sí, borrar 1'));
      await settle(tester);
      expect(await answer, isTrue);

      answer = appHost.confirm(AssistantConfirm.disconnectTrakt);
      await settle(tester);
      expect(find.textContaining('¿Desvincular Trakt'), findsOneWidget);
      await tester.pump(AssistantAppHost.confirmTimeout);
      await settle(tester);
      expect(await answer, isFalse);
      expect(find.textContaining('¿Desvincular Trakt'), findsNothing);
    });
  });

  testWidgets('con el asistente apagado en Ajustes, el reproductor no tiene '
      'su fila', (tester) async {
    start([]);
    AssistantSettings.instance.on.value = false;
    PlayerState.showVideoSettings = false;
    await pumpScreen(
        tester, const Scaffold(body: Center(child: VideoSettingsWidget())));
    await tester.tap(find.byIcon(Icons.settings));
    await settle(tester);
    expect(find.byType(CinemaTouchSection), findsOneWidget,
        reason: 'el panel de ajustes del reproductor está abierto');
    expect(find.byKey(const ValueKey('f:reproductor:asistente')), findsNothing);
    await tester.binding.handlePopRoute();
    await settle(tester);
  });
}
