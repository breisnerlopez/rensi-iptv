// El panel «Enviar a…» / «Traer aquí» con el mando de la TV: cruceta, OK y
// Atrás en cada paso, qué se dice en cada resultado y qué se lee en voz alta.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/controllers/handoff_controller.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/l10n/supported_languages.dart';
import 'package:rensi_iptv/services/cast/cast_handoff.dart';
import 'package:rensi_iptv/services/cast/cast_sender_channel.dart';
import 'package:rensi_iptv/services/cast/handoff_client.dart';
import 'package:rensi_iptv/services/commands/areas/text_commands.dart'
    show TvOnlyPrompts;
import 'package:rensi_iptv/controllers/companion_tv_host.dart' show tvDialogOnTop;
import 'package:rensi_iptv/widgets/cast/handoff_sheet.dart';
import 'package:rensi_iptv/widgets/tv/tv_pin_pad.dart';

import '../../design/design_harness.dart';

final _src = 'a' * 32;
HandoffRef _ref([String type = 'vod']) =>
    HandoffRef(contentType: type, id: '7', title: 'Dune', source: _src);

class _NoTrust implements HandoffTrust {
  @override
  Future<Set<String>> ids() async => {};
  @override
  Future<String?> tokenFor(String id) async => null;
  @override
  Future<void> save(String id, String token, {String name = ''}) async {}
}

class _NoHost implements HandoffHost {
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

/// Un controlador que no toca la red: anota lo que se le pide y se queda en
/// el paso que la prueba le ponga.
class _Ctl extends HandoffController {
  _Ctl({HandoffDraft? draft, bool fromPlayer = false})
      : super(
          mode: draft == null ? HandoffMode.bring : HandoffMode.send,
          draft: draft,
          discover: () => Completer<List<CastDevice>>().future,
          newClient: () => HandoffClient(
            newChannel: CastSenderChannel.new,
            trust: _NoTrust(),
            identity: const HandoffIdentity(name: 'Salón', deviceId: 'x'),
          ),
          host: _NoHost(),
          stopLocal: fromPlayer ? () async {} : null,
        );

  final chosen = <CastDevice>[];
  final pins = <String>[];
  int others = 0;
  bool wasDisposed = false;

  @override
  Future<void> choose(CastDevice device) async => chosen.add(device);
  @override
  Future<void> chooseOther() async => others++;
  @override
  Future<void> submitPin(String pin) async => pins.add(pin);
  @override
  void dispose() {
    wasDisposed = true;
    super.dispose();
  }
}

final _dorm = CastDevice(
    name: 'Dormitorio', host: '192.0.2.2', port: 1, tvId: 'tv-dormitorio');
final _cocina =
    CastDevice(name: 'Cocina', host: '192.0.2.3', port: 1, tvId: 'tv-cocina');

const _open = ValueKey('abrir');
Key _k(String id) => ValueKey('f:enviar:$id');

/// Una pantalla con un botón que abre el panel; lo que devuelve queda en
/// [results].
Future<List<HandoffNext?>> _mount(
  WidgetTester tester,
  _Ctl c, {
  Locale locale = const Locale('es'),
  Size surface = tvSurface,
  Duration closeAfter = const Duration(seconds: 10),
  bool offerBring = false,
  double textScale = 1,
  bool reader = false,
}) async {
  final results = <HandoffNext?>[];
  // Por la plataforma, no con un MediaQuery propio: el panel es otra ruta.
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  if (reader) {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(accessibleNavigation: true);
    addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
  }
  await pumpDesign(
    tester,
    Builder(
      builder: (context) => Center(
        child: ElevatedButton(
          key: _open,
          autofocus: true,
          onPressed: () async => results.add(await showHandoffPanel(
              context, c,
              closeAfter: closeAfter, offerBring: offerBring)),
          child: const Text('abrir'),
        ),
      ),
    ),
    locale: locale,
    surface: surface,
  );
  await press(tester, LogicalKeyboardKey.select);
  return results;
}

Future<void> _state(WidgetTester tester, _Ctl c, HandoffPhase phase,
    {List<CastDevice>? devices,
    Set<String>? trusted,
    CastDevice? device,
    HandoffOutcome? outcome,
    bool wrongPin = false}) async {
  c.debugState(
      phase: phase,
      devices: devices,
      trusted: trusted,
      device: device,
      outcome: outcome,
      wrongPin: wrongPin);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

bool _focusIn(WidgetTester tester, Key key) {
  final focus = FocusManager.instance.primaryFocus?.context;
  if (focus == null) return false;
  final target = tester.element(find.byKey(key));
  var inside = false;
  focus.visitAncestorElements((e) {
    if (e == target) inside = true;
    return !inside;
  });
  return inside || focus == target;
}

String _n(String name) => handoffName(name);

void main() {
  setUpAll(loadDesignFonts);

  group('con el mando', () {
    testWidgets('buscando: se dice, y Atrás cierra sin enviar y devuelve el '
        'foco a donde estaba', (tester) async {
      final c = _Ctl(draft: HandoffDraft(_ref()));
      final results = await _mount(tester, c);
      expect(find.text('Buscando tus aparatos en esta wifi…'), findsOneWidget);
      await press(tester, LogicalKeyboardKey.escape);
      expect(find.text('Buscando tus aparatos en esta wifi…'), findsNothing);
      expect(results, [null]);
      expect(c.chosen, isEmpty);
      expect(c.wasDisposed, isTrue);
      expect(_focusIn(tester, _open), isTrue);
    });

    testWidgets('lista de aparatos: el foco nace en el primero, la cruceta '
        'baja y OK elige', (tester) async {
      final c = _Ctl(draft: HandoffDraft(_ref()));
      await _mount(tester, c, offerBring: true);
      await _state(tester, c, HandoffPhase.devices,
          devices: [_dorm, _cocina], trusted: {'tv-dormitorio'});
      expect(_focusIn(tester, _k('aparato:0')), isTrue);
      expect(find.text('Ya conectado'), findsOneWidget);
      expect(find.text('Pedirá un código, solo esta vez'), findsOneWidget);
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(_focusIn(tester, _k('aparato:1')), isTrue);
      await press(tester, LogicalKeyboardKey.select);
      expect(c.chosen.single.name, 'Cocina');
      // Lo que el alcance retira no está.
      expect(find.byKey(_k('seguir')), findsNothing);
      // «Escribir su dirección» sigue al final, para la wifi que no deja
      // encontrarse a los aparatos; no abre ningún campo hasta pulsarla.
      expect(find.byKey(_k('direccion')), findsOneWidget);
      expect(find.byType(EditableText), findsNothing);
    });

    testWidgets('enviar → «Traer aquí» desde la lista', (tester) async {
      final c = _Ctl(draft: HandoffDraft(_ref()));
      final results = await _mount(tester, c, offerBring: true);
      await _state(tester, c, HandoffPhase.devices, devices: [_dorm]);
      await press(tester, LogicalKeyboardKey.arrowDown);
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(_focusIn(tester, _k('traer')), isTrue);
      await press(tester, LogicalKeyboardKey.select);
      expect(results.single, isA<HandoffNextBring>());
    });

    testWidgets('ningún aparato: se explica qué hacer, con «Buscar de nuevo» '
        'enfocado y «Cerrar»', (tester) async {
      final c = _Ctl();
      final results = await _mount(tester, c);
      await _state(tester, c, HandoffPhase.devices, devices: []);
      expect(find.text('No veo ningún otro aparato en esta wifi'),
          findsOneWidget);
      expect(find.textContaining('Abre Rensi en el otro aparato'),
          findsOneWidget);
      expect(_focusIn(tester, _k('buscar')), isTrue);
      await press(tester, LogicalKeyboardKey.select);
      expect(c.others, 1);
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(_focusIn(tester, _k('direccion')), isTrue);
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(_focusIn(tester, _k('cerrar')), isTrue);
      await press(tester, LogicalKeyboardKey.select);
      expect(results, [null]);
      expect(_focusIn(tester, _open), isTrue);
    });

    testWidgets('«Escribir su dirección»: con el mando el campo coge el '
        'foco al abrirse, OK empieza a escribir, y al conectar se elige ese '
        'aparato y el teclado del sistema se cierra', (tester) async {
      final hidden = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.textInput, (call) async {
        hidden.add(call.method);
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.textInput, null));
      final c = _Ctl(draft: HandoffDraft(_ref()));
      await _mount(tester, c);
      await _state(tester, c, HandoffPhase.devices, devices: []);
      expect(find.text('Escribir su dirección'), findsOneWidget);
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(_focusIn(tester, _k('direccion')), isTrue);
      await press(tester, LogicalKeyboardKey.select);
      const field = ValueKey('enviar:direccion');
      expect(find.byKey(field), findsOneWidget);
      expect(find.textContaining('Ajustes › Enviar a la TV'), findsOneWidget);
      // El foco nace en el campo (su fila), no en un botón ni fuera.
      expect(_focusIn(tester, field) ||
          FocusManager.instance.primaryFocus!.context!
                  .findAncestorWidgetOfExactType<AlertDialog>() !=
              null, isTrue);
      await press(tester, LogicalKeyboardKey.select);
      expect(
          FocusManager.instance.primaryFocus?.context
              ?.findAncestorStateOfType<EditableTextState>() ??
              (FocusManager.instance.primaryFocus?.context
                      as StatefulElement?)
                  ?.state,
          isA<EditableTextState>(),
          reason: 'OK deja escribir en el campo');
      await tester.enterText(find.byKey(field), '192.0.2.9:41000');
      hidden.clear();
      await tester.tap(find.byKey(_k('direccion-conectar')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byKey(field), findsNothing);
      expect(c.chosen.single.host, '192.0.2.9');
      expect(c.chosen.single.port, 41000);
      expect(hidden, contains('TextInput.hide'),
          reason: 'el teclado no se queda sobre las teclas del código');
      // Lo que no es una dirección se dice y no elige nada.
      await press(tester, LogicalKeyboardKey.select);
      await press(tester, LogicalKeyboardKey.select);
      await tester.enterText(find.byKey(field), 'no vale/esto');
      await tester.tap(find.byKey(_k('direccion-conectar')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Esa dirección no es válida'), findsOneWidget);
      expect(c.chosen, hasLength(1));
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('el paso del código de otra tele es solo de quien está '
        'delante: mientras se ve, las teclas del móvil no entran; en el resto '
        'del panel sí, y al cerrarlo no queda marcado', (tester) async {
      addTearDown(TvOnlyPrompts.reset);
      final c = _Ctl(draft: HandoffDraft(_ref()));
      await _mount(tester, c);
      await _state(tester, c, HandoffPhase.devices, devices: [_dorm, _cocina]);
      expect(TvOnlyPrompts.active, isFalse, reason: 'elegir aparato');
      await _state(tester, c, HandoffPhase.pin, device: _dorm);
      expect(find.byType(TvPinPad), findsOneWidget);
      expect(TvOnlyPrompts.active, isTrue, reason: 'escribiendo el código');
      await _state(tester, c, HandoffPhase.connecting, device: _dorm);
      expect(TvOnlyPrompts.active, isFalse, reason: 'ya no se pide');
      await _state(tester, c, HandoffPhase.pin, device: _dorm, wrongPin: true);
      expect(TvOnlyPrompts.active, isTrue, reason: 'código equivocado');
      // Atrás cierra el panel con el código a medias.
      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(TvPinPad), findsNothing);
      expect(TvOnlyPrompts.active, isFalse, reason: 'panel cerrado');
    });

    testWidgets('el panel se recorre también con el mando del móvil (no es '
        'una pregunta); el paso del código, no', (tester) async {
      addTearDown(TvOnlyPrompts.reset);
      final c = _Ctl(draft: HandoffDraft(_ref()));
      await _mount(tester, c);
      await _state(tester, c, HandoffPhase.devices, devices: [_dorm, _cocina]);
      final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
      expect(find.byType(HandoffPanel), findsOneWidget);
      expect(tvDialogOnTop(nav), isFalse,
          reason: 'elegir aparato: navegable desde fuera');
      expect(TvOnlyPrompts.active, isFalse);
      await _state(tester, c, HandoffPhase.pin, device: _dorm);
      expect(TvOnlyPrompts.active, isTrue, reason: 'código de otra tele');
    });

    testWidgets('código: teclado propio de la TV (ninguno del sistema), se '
        'envía solo al completar las 6 cifras', (tester) async {
      final c = _Ctl(draft: HandoffDraft(_ref()));
      await _mount(tester, c);
      await _state(tester, c, HandoffPhase.pin, device: _dorm);
      expect(
          find.text('Solo esta vez: escribe el código que muestra '
              '${_n('Dormitorio')}.'),
          findsOneWidget);
      expect(find.byType(TvPinPad), findsOneWidget);
      expect(find.byType(EditableText), findsNothing);
      for (final d in [
        LogicalKeyboardKey.digit1,
        LogicalKeyboardKey.digit2,
        LogicalKeyboardKey.digit3,
        LogicalKeyboardKey.digit4,
        LogicalKeyboardKey.digit5,
      ]) {
        await press(tester, d);
      }
      expect(c.pins, isEmpty);
      await press(tester, LogicalKeyboardKey.digit6);
      expect(c.pins, ['123456']);
      await _state(tester, c, HandoffPhase.pin, device: _dorm, wrongPin: true);
      expect(find.text('Ese código no es. Mira el que muestra ahora.'),
          findsOneWidget);
    });

    testWidgets('esperando a que empiece: se dice que aquí no se para aún; '
        'Atrás cancela y devuelve el foco', (tester) async {
      final c = _Ctl(draft: HandoffDraft(_ref()), fromPlayer: true);
      final results = await _mount(tester, c);
      await _state(tester, c, HandoffPhase.confirming, device: _dorm);
      expect(
          find.text('Esperando a que empiece en ${_n('Dormitorio')}…'),
          findsOneWidget);
      expect(find.text('Aquí se parará cuando allí ya se vea.'), findsOneWidget);
      await press(tester, LogicalKeyboardKey.escape);
      expect(results, [null]);
      expect(c.wasDisposed, isTrue);
      expect(_focusIn(tester, _open), isTrue);
    });

    testWidgets('hecho desde el reproductor: «Ahora se ve en… Aquí se ha '
        'parado.», foco en «Cerrar», y se cierra solo a los 10 s',
        (tester) async {
      final c = _Ctl(draft: HandoffDraft(_ref()), fromPlayer: true);
      final results = await _mount(tester, c);
      await _state(tester, c, HandoffPhase.done,
          device: _dorm,
          outcome: HandoffOutcome(HandoffCode.opened,
              device: 'Dormitorio',
              title: 'Dune',
              stoppedHere: true,
              peer: _dorm));
      expect(
          find.text('Ahora se ve en ${_n('Dormitorio')}. Aquí se ha parado.'),
          findsOneWidget);
      expect(_focusIn(tester, _k('cerrar')), isTrue,
          reason: 'un OK que iba a otra cosa solo cierra');
      expect(find.byKey(_k('seguir-aqui')), findsOneWidget);
      await tester.pump(const Duration(seconds: 9));
      expect(results, isEmpty, reason: 'ningún aviso con acción dura < 10 s');
      await tester.pump(const Duration(seconds: 2));
      await tester.pump(const Duration(milliseconds: 400));
      expect(results, [null]);
      expect(_focusIn(tester, _open), isTrue);
    });

    testWidgets('con lector de pantalla el acierto no se cierra solo',
        (tester) async {
      final c = _Ctl(draft: HandoffDraft(_ref()), fromPlayer: true);
      final results = await _mount(tester, c, reader: true);
      await _state(tester, c, HandoffPhase.done,
          device: _dorm,
          outcome: HandoffOutcome(HandoffCode.opened,
              device: 'Dormitorio', stoppedHere: true, peer: _dorm));
      await tester.pump(const Duration(seconds: 30));
      expect(results, isEmpty);
      await press(tester, LogicalKeyboardKey.select);
      expect(results, [null]);
    });

    testWidgets('«Seguir aquí» pide traerlo de vuelta del mismo aparato',
        (tester) async {
      final c = _Ctl(draft: HandoffDraft(_ref()), fromPlayer: true);
      final results = await _mount(tester, c);
      await _state(tester, c, HandoffPhase.done,
          device: _dorm,
          outcome: HandoffOutcome(HandoffCode.opened,
              device: 'Dormitorio', stoppedHere: true, peer: _dorm));
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(_focusIn(tester, _k('seguir-aqui')), isTrue);
      await press(tester, LogicalKeyboardKey.select);
      final next = results.single;
      expect(next, isA<HandoffNextBack>());
      expect((next as HandoffNextBack).peer.tvId, 'tv-dormitorio');
    });

    testWidgets('fallo: foco en «Intentar de nuevo» (mismo aparato), y debajo '
        '«Otro aparato…» y «Cerrar»', (tester) async {
      final c = _Ctl(draft: HandoffDraft(_ref()), fromPlayer: true);
      await _mount(tester, c);
      await _state(tester, c, HandoffPhase.done,
          device: _dorm,
          outcome: HandoffOutcome(HandoffCode.unreachable,
              device: 'Dormitorio', peer: _dorm));
      expect(find.textContaining('no responde'), findsOneWidget);
      expect(find.text('Aquí sigue como estaba.'), findsOneWidget);
      expect(_focusIn(tester, _k('reintentar')), isTrue);
      await press(tester, LogicalKeyboardKey.select);
      expect(c.chosen.single.tvId, 'tv-dormitorio');
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(_focusIn(tester, _k('otro')), isTrue);
      await press(tester, LogicalKeyboardKey.select);
      expect(c.others, 1);
      await tester.pump(const Duration(seconds: 30));
      expect(find.textContaining('no responde'), findsOneWidget,
          reason: 'un fallo no se cierra solo');
    });

    testWidgets('directo a un aparato que no está: sin «Intentar de nuevo», '
        'foco en «Otro aparato…»', (tester) async {
      final c = _Ctl(draft: HandoffDraft(_ref()));
      await _mount(tester, c);
      await _state(tester, c, HandoffPhase.done,
          outcome:
              HandoffOutcome(HandoffLocal.absent, device: 'Dormitorio'));
      expect(find.textContaining('No veo ${_n('Dormitorio')} en esta wifi'),
          findsOneWidget);
      expect(find.byKey(_k('reintentar')), findsNothing);
      expect(_focusIn(tester, _k('otro')), isTrue);
    });

    testWidgets('canal en directo: «Enviar este canal a…» y «En directo: '
        'empieza desde ahora»', (tester) async {
      final c = _Ctl(draft: HandoffDraft(_ref('live')), fromPlayer: true);
      await _mount(tester, c);
      expect(find.text('Enviar este canal a…'), findsOneWidget);
      await _state(tester, c, HandoffPhase.devices, devices: [_dorm]);
      expect(find.text('En directo: empieza desde ahora'), findsOneWidget);
      await _state(tester, c, HandoffPhase.done,
          device: _dorm,
          outcome: HandoffOutcome(HandoffCode.opened,
              device: 'Dormitorio',
              live: true,
              stoppedHere: true,
              peer: _dorm));
      expect(find.text('En directo: empieza desde ahora'), findsOneWidget);
    });
  });

  group('lo que se lee en voz alta', () {
    testWidgets('cada paso es una región viva: el lector lo anuncia solo',
        (tester) async {
      final handle = tester.ensureSemantics();
      final c = _Ctl(draft: HandoffDraft(_ref()), fromPlayer: true);
      await _mount(tester, c);
      SemanticsNode live(String text) => tester.getSemantics(find
          .ancestor(
              of: find.textContaining(text), matching: find.byType(Semantics))
          .first);
      expect(
          live('Buscando').hasFlag(SemanticsFlag.isLiveRegion), isTrue);
      await _state(tester, c, HandoffPhase.confirming, device: _dorm);
      expect(live('Esperando a que empiece')
          .hasFlag(SemanticsFlag.isLiveRegion), isTrue);
      await _state(tester, c, HandoffPhase.done,
          device: _dorm,
          outcome: HandoffOutcome(HandoffLocal.noPlayback,
              device: 'Dormitorio', peer: _dorm));
      final said = live('no ha empezado a verse');
      expect(said.hasFlag(SemanticsFlag.isLiveRegion), isTrue);
      expect(said.label, contains('3 aparatos'));
      handle.dispose();
    });
  });

  group('textos', () {
    const codes = [
      HandoffCode.opened,
      HandoffCode.parental,
      HandoffCode.noSource,
      HandoffCode.otherSource,
      HandoffCode.notFound,
      HandoffCode.rejected,
      HandoffCode.off,
      HandoffCode.busy,
      HandoffCode.nothing,
      HandoffCode.version,
      HandoffCode.unsupported,
      HandoffCode.unreachable,
      HandoffCode.timeout,
      HandoffLocal.absent,
      HandoffLocal.noPlayback,
      HandoffCode.self,
      'un_codigo_que_aun_no_existe',
    ];

    test('en los 10 idiomas cada resultado tiene frase propia, nombra al '
        'aparato y, si falló, dice qué pasa con lo que se estaba viendo', () {
      for (final code in [for (final l in supportedLanguages) '${l['code']}']) {
        final lang = (code: code);
        final loc = lookupAppLocalizations(Locale(lang.code));
        for (final send in [true, false]) {
          final c = _Ctl(
              draft: send ? HandoffDraft(_ref()) : null, fromPlayer: send);
          final seen = <String, String>{};
          for (final code in codes) {
            final o = HandoffOutcome(code,
                device: 'Dormitorio', title: 'Dune', stoppedHere: send);
            final said = handoffMessage(loc, c, o);
            final why = '${lang.code} · ${send ? 'enviar' : 'traer'} · $code';
            expect(said.text.trim(), isNotEmpty, reason: why);
            final names = said.text.contains('Dormitorio') ||
                (said.detail ?? '').contains('Dormitorio');
            final aboutHere = code == HandoffCode.self ||
                (!send &&
                    (code == HandoffCode.parental ||
                        code == HandoffLocal.noPlayback)) ||
                false;
            if (!aboutHere || !send) {
              expect(names || code == HandoffCode.self, isTrue, reason: why);
            }
            if (!o.ok &&
                code != HandoffCode.self &&
                code != HandoffCode.nothing) {
              expect(said.detail, isNotNull, reason: '$why: qué sigue igual');
            }
            seen[code] = said.text;
          }
          // Distintos entre sí salvo los que son el mismo caso.
          String of(String code) => seen[code]!;
          expect(
              {
                of(HandoffCode.noSource),
                of(HandoffCode.otherSource),
                of(HandoffCode.notFound),
                of(HandoffCode.off),
                of(HandoffCode.busy),
                of(HandoffCode.unsupported),
                of(HandoffCode.unreachable),
                of(HandoffLocal.absent),
                of(HandoffLocal.noPlayback),
                of(HandoffCode.rejected),
              }.length,
              10,
              reason: '${lang.code}: cada fallo con su texto');
          expect(of(HandoffCode.version), of(HandoffCode.unsupported));
          c.dispose();
        }
      }
    });

    test('el rótulo del botón: «Enviar a {aparato}» con uno conocido; '
        '«Enviar a otro aparato…» con ninguno o varios', () {
      final loc = lookupAppLocalizations(const Locale('es'));
      addTearDown(HandoffTargets.reset);
      HandoffTargets.reset([(id: 'a', name: 'Dormitorio')]);
      expect(handoffSendLabel(loc), 'Enviar a ${_n('Dormitorio')}');
      expect(handoffSendLabel(loc, live: true),
          'Enviar este canal a ${_n('Dormitorio')}');
      HandoffTargets.reset(
          [(id: 'a', name: 'Dormitorio'), (id: 'b', name: 'Cocina')]);
      expect(handoffSendLabel(loc), 'Enviar a otro aparato…');
      expect(handoffSendLabel(loc, live: true),
          'Enviar este canal a otro aparato…');
      HandoffTargets.reset([(id: 'a', name: '')]);
      expect(handoffSendLabel(loc), 'Enviar a otro aparato…');
    });
  });

  group('idiomas largos, letra grande y derecha a izquierda', () {
    final outcomes = <HandoffOutcome>[
      for (final code in [
        HandoffCode.opened,
        HandoffCode.off,
        HandoffCode.unreachable,
        HandoffLocal.noPlayback,
        HandoffLocal.absent,
        HandoffCode.notFound,
      ])
        HandoffOutcome(code,
            device: 'Dormitorio de invitados',
            title: 'Dune: Parte Dos',
            stoppedHere: true,
            peer: _dorm),
    ];
    for (final lang in ['de', 'ru', 'ar', 'hi']) {
      testWidgets('$lang · ×1,3: ningún paso se desborda', (tester) async {
        final c = _Ctl(draft: HandoffDraft(_ref()), fromPlayer: true);
        await _mount(tester, c,
            locale: Locale(lang), textScale: 1.3, offerBring: true);
        expect(tester.takeException(), isNull);
        await _state(tester, c, HandoffPhase.devices,
            devices: [_dorm, _cocina], trusted: {'tv-cocina'});
        expect(tester.takeException(), isNull);
        await _state(tester, c, HandoffPhase.devices, devices: []);
        expect(tester.takeException(), isNull);
        await _state(tester, c, HandoffPhase.pin,
            device: _dorm, wrongPin: true);
        expect(tester.takeException(), isNull);
        await _state(tester, c, HandoffPhase.confirming, device: _dorm);
        expect(tester.takeException(), isNull);
        for (final o in outcomes) {
          await _state(tester, c, HandoffPhase.done, device: _dorm, outcome: o);
          expect(tester.takeException(), isNull, reason: '$lang · ${o.code}');
        }
        if (lang == 'ar') {
          expect(Directionality.of(tester.element(find.byKey(_k('cerrar')))),
              TextDirection.rtl);
        }
      });
    }

    testWidgets('en árabe el código se escribe de izquierda a derecha',
        (tester) async {
      final c = _Ctl(draft: HandoffDraft(_ref()));
      await _mount(tester, c, locale: const Locale('ar'));
      await _state(tester, c, HandoffPhase.pin, device: _dorm);
      expect(Directionality.of(tester.element(find.byType(TvPinPad))),
          TextDirection.ltr);
    });
  });
}
