// «Conectar el móvil» con el mando de la TV: nace apagada, el código se lee a
// 3 m y de izquierda a derecha, cada estado dice qué hacer, y «Olvidar este
// móvil» pide confirmación y corta.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/repositories/prefs/prefs_registry.dart';
import 'package:rensi_iptv/screens/devices/conectar_movil_model.dart';
import 'package:rensi_iptv/screens/devices/conectar_movil_screen.dart';
import 'package:rensi_iptv/services/commands/app_commands.dart';
import 'package:rensi_iptv/services/local_hub/hub_sessions.dart';
import 'package:rensi_iptv/widgets/cast/cast_receiver_runtime.dart';
import 'package:rensi_iptv/widgets/cast/handoff_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../design/design_harness.dart';

final _now = DateTime(2027, 1, 1, 21, 0);

class _Model extends ChangeNotifier implements ConectarMovilModel {
  _Model({this.on = true, ConectarMovilState? state, List<HubSession>? sessions})
      : _state = state ?? ConectarMovilState.ready,
        sessions = sessions ?? [];

  @override
  bool on;
  ConectarMovilState _state;
  @override
  ConectarMovilState get state => on ? _state : ConectarMovilState.off;
  set state(ConectarMovilState s) {
    _state = s;
    notifyListeners();
  }

  @override
  String code = '123456';
  @override
  bool webAvailable = false;
  @override
  bool webOn = false;
  @override
  Future<void> setWebOn(bool v) async {
    webOn = v;
    notifyListeners();
  }

  PhoneInvite? offered;
  @override
  PhoneInvite? get invite => webAvailable && webOn ? offered : null;

  /// Enciende la página del navegador con una invitación a mano.
  void web() {
    webAvailable = true;
    webOn = true;
    offered = (
      uri: Uri.parse('http://192.0.2.50:48656/#s=0123456789abcdef'),
      code: '654321',
      expires: _now.add(const Duration(minutes: 5)),
    );
  }

  final connected = <String>{};
  @override
  bool isConnected(HubSession s) => connected.contains(s.name);

  final allowedLog = <Set<String>>[];
  @override
  void setAllowed(HubSession s, Set<String> allowed) {
    allowedLog.add(allowed);
    sessions = [
      for (final o in sessions)
        o.token == s.token ? o.copyWith(allowed: allowed) : o
    ];
    notifyListeners();
  }
  @override
  String tvName = 'Salón';
  @override
  List<HubSession> sessions;
  @override
  bool restored = false;

  final forgotten = <String>[];
  int all = 0, retried = 0, receiving = 0;

  @override
  Future<void> setOn(bool v) async {
    on = v;
    notifyListeners();
  }

  @override
  Future<void> enableReceiving() async {
    receiving++;
    state = ConectarMovilState.ready;
  }

  @override
  Future<void> retry() async => retried++;

  @override
  Future<void> forget(HubSession s) async {
    forgotten.add(s.name);
    sessions = [for (final o in sessions) if (o.token != s.token) o];
    notifyListeners();
  }

  @override
  Future<void> forgetAll() async {
    all++;
    sessions = [];
    notifyListeners();
  }
}

HubSession _phone(String name, Duration ago,
        {CommandRole role = CommandRole.device,
        CommandFace face = CommandFace.app}) =>
    HubSession(
      token: 't-$name',
      pairedAt: _now.subtract(const Duration(hours: 2)),
      name: name,
      deviceId: 'id-$name',
      role: role,
      face: face,
      lastSeen: _now.subtract(ago),
    );

Key _k(String id) => ValueKey('f:conectar-movil:$id');
const _back = ValueKey('volver');

Future<void> _mount(
  WidgetTester tester,
  _Model model, {
  Locale locale = const Locale('es'),
  double textScale = 1,
  Size surface = tvSurface,
}) async {
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  await pumpDesign(
    tester,
    Builder(
      builder: (context) => Center(
        child: ElevatedButton(
          key: _back,
          autofocus: true,
          onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
              builder: (_) =>
                  ConectarMovilScreen(model: model, now: () => _now))),
          child: const Text('abrir'),
        ),
      ),
    ),
    locale: locale,
    surface: surface,
  );
  await press(tester, LogicalKeyboardKey.select);
  await tester.pump(const Duration(milliseconds: 400));
}

bool _focusIn(WidgetTester tester, Key key) {
  final focus = FocusManager.instance.primaryFocus?.context;
  if (focus == null) return false;
  final target = tester.element(find.byKey(key));
  var inside = focus == target;
  focus.visitAncestorElements((e) {
    if (e == target) inside = true;
    return !inside;
  });
  return inside;
}

void main() {
  setUpAll(loadDesignFonts);

  testWidgets('nace apagada: lo dice, sin código, con el foco en el '
      'interruptor; al encenderla aparece el código', (tester) async {
    final model = _Model(on: false);
    await _mount(tester, model);
    expect(find.text('Está apagado. Enciéndelo para conectar un teléfono.'),
        findsOneWidget);
    expect(find.byKey(const ValueKey('conectar-movil:codigo')), findsNothing);
    expect(_focusIn(tester, _k('interruptor')), isTrue);
    await press(tester, LogicalKeyboardKey.select);
    expect(model.on, isTrue);
    expect(find.text('123 456'), findsOneWidget);
    expect(find.text('Esperando a tu teléfono…'), findsOneWidget);
  });

  testWidgets('el código: grande (≥ 32), de izquierda a derecha, leído cifra '
      'a cifra; los pasos nombran «Manejar la TV» y esta tele',
      (tester) async {
    final handle = tester.ensureSemantics();
    await _mount(tester, _Model());
    final code = find.byKey(const ValueKey('conectar-movil:codigo'));
    final text = tester.widget<Text>(code);
    expect(text.style!.fontSize, greaterThanOrEqualTo(32));
    expect(tester.getSize(code).height, greaterThanOrEqualTo(32));
    expect(Directionality.of(tester.element(code)), TextDirection.ltr);
    expect(find.text('1. Abre Rensi en tu teléfono, en esta misma wifi.'),
        findsOneWidget);
    expect(
        find.text('2. Toca «Manejar la TV» y elige ${handoffName('Salón')}.'),
        findsOneWidget);
    final spoken = tester.getSemantics(
        find.ancestor(of: code, matching: find.byType(Semantics)).first);
    expect(spoken.label, 'Código: 1 2 3 4 5 6');
    expect(spoken.hasFlag(SemanticsFlag.isLiveRegion), isTrue);
    // Sin nada que poner en el QR, no se pinta uno vacío.
    expect(find.byType(QrImageView), findsNothing);
    expect(find.byType(EditableText), findsNothing);
    handle.dispose();
  });

  testWidgets('un teléfono que volvió a conectarse (dos pases): una sola '
      'fila que lo dice, con el uso más reciente, y «Olvidar» quita los dos '
      'tras confirmar', (tester) async {
    HubSession pass(String token, Duration ago) => HubSession(
          token: token,
          pairedAt: _now.subtract(const Duration(days: 3)),
          name: 'Pixel de Ana',
          deviceId: 'movil-ana',
          lastSeen: _now.subtract(ago),
        );
    final model = _Model(sessions: [
      pass('pase-nuevo', const Duration(minutes: 5)),
      _phone('iPhone de Luis', const Duration(hours: 3)),
      pass('pase-viejo', const Duration(days: 2)),
    ]);
    await _mount(tester, model);
    expect(find.text('Pixel de Ana'), findsOneWidget);
    expect(find.text('Último uso: hace 5 min · Veces conectado: 2'),
        findsOneWidget);
    expect(model.sessions, hasLength(3), reason: 'nada se retira solo');
    await press(tester, LogicalKeyboardKey.arrowDown);
    await press(tester, LogicalKeyboardKey.select);
    // Un permiso se cambia en los dos pases.
    await press(tester, LogicalKeyboardKey.arrowDown);
    await press(tester, LogicalKeyboardKey.select);
    expect(
        model.sessions
            .where((s) => s.deviceId == 'movil-ana')
            .map(allowedOf)
            .toList(),
        [
          {'send', 'control'},
          {'send', 'control'}
        ]);
    await press(tester, LogicalKeyboardKey.arrowDown);
    await press(tester, LogicalKeyboardKey.arrowDown);
    await press(tester, LogicalKeyboardKey.select);
    expect(model.forgotten, isEmpty, reason: 'pide confirmación');
    await press(tester, LogicalKeyboardKey.arrowRight);
    await press(tester, LogicalKeyboardKey.select);
    expect(model.forgotten, ['Pixel de Ana', 'Pixel de Ana']);
    expect(model.sessions.single.name, 'iPhone de Luis');
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('migración: un teléfono emparejado con la versión publicada '
      '(pase sin último uso ni permisos) se ve con el interruptor apagado, '
      'puede lo de antes (enviar y traer, no manejar) y se puede olvidar',
      (tester) async {
    // Tal como lo guardaba la versión publicada: t, iat, name, did.
    final old = HubSession.fromJson({
      't': 'pase-de-la-version-publicada',
      'iat': _now.subtract(const Duration(days: 40)).millisecondsSinceEpoch,
      'name': 'Pixel 7',
      'did': 'movil-antiguo',
    })!;
    expect(isTvSession(old), isFalse);
    // Entonces solo existía enviar: «manejar» se lo da el dueño en la TV.
    expect(allowedOf(old), HubPermission.inherited);
    final model = _Model(on: false, sessions: [old]);
    await _mount(tester, model);
    expect(find.text('Pixel 7'), findsOneWidget);
    // Sin último uso guardado vale la fecha en que se emparejó.
    expect(find.textContaining('Último uso: '), findsOneWidget);
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(_focusIn(tester, _k('movil:0')), isTrue);
    await press(tester, LogicalKeyboardKey.select);
    for (var i = 0; i < 3; i++) {
      await press(tester, LogicalKeyboardKey.arrowDown);
    }
    await press(tester, LogicalKeyboardKey.select);
    await press(tester, LogicalKeyboardKey.arrowRight);
    await press(tester, LogicalKeyboardKey.select);
    expect(model.forgotten, ['Pixel 7']);
    expect(find.text('Pixel 7'), findsNothing);
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('el interruptor del navegador no se ofrece mientras la app no '
      'traiga su página', (tester) async {
    await _mount(tester, _Model());
    expect(find.byKey(_k('navegador')), findsNothing);
    expect(find.byType(QrImageView), findsNothing);
  });

  testWidgets('con el navegador encendido: QR de 220 dp con su descripción, '
      'la dirección sin el secreto y su propio código', (tester) async {
    final handle = tester.ensureSemantics();
    final model = _Model()..web();
    await _mount(tester, model);
    expect(find.text('Con la app Rensi'), findsOneWidget);
    final qr = find.byKey(const ValueKey('conectar-movil:qr'));
    await tester.ensureVisible(qr);
    expect(tester.getSize(qr), const Size(220, 220));
    expect(tester.getSemantics(qr).label,
        'Código QR para conectar el móvil a ${handoffName('Salón')}');
    expect(tester.widget<QrImageView>(find.byType(QrImageView)), isNotNull);
    final address = find.byKey(const ValueKey('conectar-movil:direccion'));
    expect(tester.widget<Text>(address).data, 'http://192.0.2.50:48656');
    expect(Directionality.of(tester.element(address)), TextDirection.ltr);
    expect(find.text('654 321'), findsOneWidget);
    expect(find.textContaining('Vale 5 minutos'), findsOneWidget);
    // Apagarlo retira el QR.
    await model.setWebOn(false);
    await tester.pump();
    expect(find.byType(QrImageView), findsNothing);
    expect(find.text('654 321'), findsNothing);
    handle.dispose();
  });

  testWidgets('en árabe el código sigue de izquierda a derecha y con cifras '
      'occidentales', (tester) async {
    await _mount(tester, _Model(), locale: const Locale('ar'));
    final code = find.byKey(const ValueKey('conectar-movil:codigo'));
    expect(Directionality.of(tester.element(code)), TextDirection.ltr);
    expect(tester.widget<Text>(code).data, '123 456');
    expect(
        Directionality.of(tester.element(find.byKey(_k('interruptor')))),
        TextDirection.rtl);
  });

  testWidgets('sin «Recibir desde el teléfono»: se explica y un botón lo '
      'enciende', (tester) async {
    final model = _Model(state: ConectarMovilState.needsReceive);
    await _mount(tester, model);
    expect(find.textContaining('hay que encender «Recibir'), findsOneWidget);
    await tester.tap(find.byKey(_k('recibir')));
    await tester.pump();
    expect(model.receiving, 1);
    expect(find.text('123 456'), findsOneWidget);
  });

  testWidgets('sin wifi: se dice y «Intentar de nuevo» reintenta',
      (tester) async {
    final model = _Model(state: ConectarMovilState.noWifi);
    await _mount(tester, model);
    expect(
        find.text('Esta tele no está en la wifi de casa. Conéctala y prueba '
            'de nuevo.'),
        findsOneWidget);
    await tester.tap(find.byKey(_k('reintentar')));
    expect(model.retried, 1);
  });

  testWidgets('ningún teléfono: explicación, nunca una lista vacía; tras '
      'restaurar una copia, «Conecta de nuevo tus aparatos»', (tester) async {
    final model = _Model();
    await _mount(tester, model);
    expect(find.text('Ningún teléfono conectado todavía'), findsOneWidget);
    expect(find.textContaining('aparecerá aquí'), findsOneWidget);
    expect(find.byKey(_k('todos')), findsNothing);
    model
      ..restored = true
      ..state = ConectarMovilState.ready;
    await tester.pump();
    expect(find.text('Conecta de nuevo tus aparatos'), findsOneWidget);
    expect(find.textContaining('no vuelven'), findsOneWidget);
  });

  testWidgets('móviles recordados con su último uso; «Olvidar este móvil» '
      'pide confirmación con el foco en «Cancelar» y, al aceptar, corta y lo '
      'dice', (tester) async {
    final model = _Model(sessions: [
      _phone('Pixel de Ana', const Duration(minutes: 5)),
      _phone('Navegador de Luis', const Duration(hours: 3),
          role: CommandRole.web, face: CommandFace.web),
      _phone('Visita', const Duration(seconds: 10), role: CommandRole.guest),
    ]);
    await _mount(tester, model);
    expect(find.text('TELÉFONOS CONECTADOS'), findsOneWidget);
    expect(find.text('Último uso: hace 5 min'), findsOneWidget);
    expect(find.text('Navegador · Último uso: hace 3 h'), findsOneWidget);
    expect(find.textContaining('Visita: caduca a las'), findsOneWidget);

    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(_focusIn(tester, _k('movil:0')), isTrue);
    await press(tester, LogicalKeyboardKey.select);
    // El panel del aparato: lo que puede y «Olvidar este móvil».
    expect(find.text('Qué puede hacer ${handoffName('Pixel de Ana')}'),
        findsOneWidget);
    expect(_focusIn(tester, _k('permiso:send')), isTrue);
    for (var i = 0; i < 3; i++) {
      await press(tester, LogicalKeyboardKey.arrowDown);
    }
    expect(_focusIn(tester, _k('olvidar')), isTrue);
    await press(tester, LogicalKeyboardKey.select);
    expect(find.text('¿Olvidar ${handoffName('Pixel de Ana')}?'),
        findsOneWidget);
    // El OK sin mirar cae en «Cancelar».
    await press(tester, LogicalKeyboardKey.select);
    expect(model.forgotten, isEmpty);
    expect(_focusIn(tester, _k('movil:0')), isTrue,
        reason: 'el foco vuelve a la fila');

    await press(tester, LogicalKeyboardKey.select);
    for (var i = 0; i < 3; i++) {
      await press(tester, LogicalKeyboardKey.arrowDown);
    }
    await press(tester, LogicalKeyboardKey.select);
    await press(tester, LogicalKeyboardKey.arrowRight);
    await press(tester, LogicalKeyboardKey.select);
    expect(model.forgotten, ['Pixel de Ana']);
    expect(find.text('Pixel de Ana'), findsNothing);
    expect(
        find.text('${handoffName('Pixel de Ana')} ya no puede enviar ni '
            'traer nada aquí'),
        findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('permiso por aparato: se quita «Llevarse lo que se ve aquí» y '
      'queda dicho; Atrás cierra el panel sin olvidar', (tester) async {
    final model = _Model(sessions: [
      _phone('Pixel de Ana', const Duration(minutes: 5)),
    ])..connected.add('Pixel de Ana');
    await _mount(tester, model);
    expect(find.text('Conectado ahora'), findsOneWidget);
    await press(tester, LogicalKeyboardKey.arrowDown);
    await press(tester, LogicalKeyboardKey.select);
    expect(find.text('Enviar cosas a esta tele'), findsOneWidget);
    expect(find.text('Manejar esta tele'), findsOneWidget);
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(_focusIn(tester, _k('permiso:bring')), isTrue);
    await press(tester, LogicalKeyboardKey.select);
    expect(model.allowedLog.single, {'send', 'control'});
    expect(allowedOf(model.sessions.single), {'send', 'control'});
    await press(tester, LogicalKeyboardKey.select);
    expect(model.allowedLog.last, {'send', 'bring', 'control'});
    await press(tester, LogicalKeyboardKey.escape);
    expect(find.text('Enviar cosas a esta tele'), findsNothing);
    expect(model.forgotten, isEmpty);
    expect(_focusIn(tester, _k('movil:0')), isTrue);
  });

  testWidgets('«Desconectar todos» con más de uno, también con confirmación',
      (tester) async {
    final model = _Model(sessions: [
      _phone('Pixel', const Duration(minutes: 1)),
      _phone('Tele del dormitorio', const Duration(days: 3),
          face: CommandFace.tv),
    ]);
    await _mount(tester, model);
    expect(find.text('OTRAS TELES CONECTADAS A ESTA'), findsOneWidget);
    expect(find.textContaining('29 dic'), findsOneWidget,
        reason: 'pasado un día se dice la fecha');
    await tester.ensureVisible(find.byKey(_k('todos')));
    await tester.tap(find.byKey(_k('todos')));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('¿Desconectar todos?'), findsOneWidget);
    await press(tester, LogicalKeyboardKey.arrowRight);
    await press(tester, LogicalKeyboardKey.select);
    expect(model.all, 1);
    expect(find.text('Todos desconectados'), findsOneWidget);
    expect(find.text('Ningún teléfono conectado todavía'), findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('el código cambia en pantalla cuando cambia', (tester) async {
    final model = _Model();
    await _mount(tester, model);
    model
      ..code = '987654'
      ..state = ConectarMovilState.ready;
    await tester.pump();
    expect(find.text('987 654'), findsOneWidget);
  });

  testWidgets('Atrás vuelve a donde se estaba, con su foco', (tester) async {
    await _mount(tester, _Model());
    await tester.binding.handlePopRoute(); // Atrás del mando
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(ConectarMovilScreen), findsNothing);
    expect(_focusIn(tester, _back), isTrue);
  });

  testWidgets('«Mis aparatos» se enlaza, no se duplica', (tester) async {
    var opened = 0;
    HandoffLinks.openMyDevices = (_) => opened++;
    addTearDown(() => HandoffLinks.openMyDevices = null);
    await _mount(tester, _Model());
    await tester.ensureVisible(find.byKey(_k('mis-aparatos')));
    await tester.tap(find.byKey(_k('mis-aparatos')));
    expect(opened, 1);
  });

  for (final lang in ['es', 'de', 'ru', 'ar', 'hi', 'zh']) {
    testWidgets('$lang · ×1,3 en la TV: nada se desborda en ningún estado',
        (tester) async {
      final model = _Model(sessions: [
        _phone('Samsung Galaxy S24 Ultra de Maximiliano',
            const Duration(minutes: 59)),
        _phone('Firefox', const Duration(hours: 23),
            role: CommandRole.web, face: CommandFace.web),
        _phone('Visita', const Duration(days: 2), role: CommandRole.guest),
        _phone('Dormitorio de invitados', const Duration(days: 40),
            face: CommandFace.tv),
      ])..web();
      await _mount(tester, model, locale: Locale(lang), textScale: 1.3);
      expect(tester.takeException(), isNull);
      for (final state in ConectarMovilState.values) {
        model.state = state;
        await tester.pump();
        expect(tester.takeException(), isNull, reason: '$lang · $state');
      }
      model.on = false;
      model.state = ConectarMovilState.off;
      await tester.pump();
      expect(tester.takeException(), isNull);
    });
  }

  // Una TV de 1080p (densidad 2) y una de 720p (densidad 1,33) dan a la app
  // la misma pantalla: 960 × 540 dp. Con el navegador encendido, TODO lo que
  // hace falta para conectar (los dos códigos, el QR entero y la dirección)
  // se ve sin bajar: esa mitad no tiene nada que enfocar con el mando.
  group('con el navegador encendido, en la TV cabe todo sin bajar', () {
    const screen = Rect.fromLTWH(0, 0, 960, 540);
    const needed = [
      ValueKey('conectar-movil:codigo'),
      ValueKey('conectar-movil:qr'),
      ValueKey('conectar-movil:direccion'),
      ValueKey('conectar-movil:codigo-web'),
      ValueKey('conectar-movil:esperando'),
    ];
    bool inside(Rect r) =>
        r.left >= screen.left - 0.01 &&
        r.top >= screen.top - 0.01 &&
        r.right <= screen.right + 0.01 &&
        r.bottom <= screen.bottom + 0.01;

    for (final lang in ['en', 'es', 'de', 'fr', 'pt', 'tr', 'ru', 'hi', 'ar', 'zh']) {
      for (final scale in [1.0, 1.3]) {
        testWidgets('$lang · ×$scale', (tester) async {
          final model = _Model(sessions: [
            _phone('Samsung Galaxy S24 Ultra de Maximiliano',
                const Duration(minutes: 59)),
            _phone('Firefox', const Duration(hours: 23),
                role: CommandRole.web, face: CommandFace.web),
            _phone('Visita', const Duration(days: 2), role: CommandRole.guest),
            _phone('Dormitorio de invitados', const Duration(days: 40),
                face: CommandFace.tv),
          ])
            ..web()
            ..tvName = 'Televisor grande del salón de abajo';
          await _mount(tester, model, locale: Locale(lang), textScale: scale);
          expect(tester.takeException(), isNull);
          expect(find.byKey(const ValueKey('conectar-movil:fija')),
              findsOneWidget);
          for (final key in needed) {
            final rect = tester.getRect(find.byKey(key));
            expect(inside(rect), isTrue,
                reason: '$key queda fuera de la pantalla: $rect');
          }
          // El QR, entero, cuadrado y de un tamaño que se escanea desde el
          // sofá; las cifras, de las que se leen a 3 m.
          final qr = tester.getRect(find.byKey(needed[1]));
          expect(qr.width, closeTo(qr.height, 0.01));
          expect(qr.width, greaterThanOrEqualTo(scale == 1.0 ? 200 : 150),
              reason: 'QR de ${qr.width} dp');
          for (final code in [needed[0], needed[3]]) {
            expect(tester.getRect(find.byKey(code)).height,
                greaterThanOrEqualTo(scale == 1.0 ? 40 : 32),
                reason: 'cifras pequeñas: $code');
          }
          // Con el mando se llega a todas las filas, cada una a la vista, y
          // lo de conectar no se mueve de su sitio mientras tanto.
          final seen = <String>{};
          for (var i = 0; i < 12; i++) {
            final focus = FocusManager.instance.primaryFocus!.context!;
            final row = focus.findAncestorWidgetOfExactType<RensiListRow>();
            seen.add('${row?.key}');
            expect(inside(focusedRect(tester)), isTrue,
                reason: 'fila ${row?.key} fuera de la pantalla');
            await press(tester, LogicalKeyboardKey.arrowDown);
          }
          expect(seen, contains('${_k('navegador')}'));
          expect(seen, contains('${_k('movil:0')}'));
          expect(seen, contains('${_k('tele:0')}'));
          expect(seen, contains('${_k('todos')}'));
          expect(tester.getRect(find.byKey(needed[1])), qr,
              reason: 'el QR sigue a la vista al bajar por la lista');
          expect(tester.takeException(), isNull);
        });
      }
    }

    testWidgets('sin el navegador, y en cada estado, tampoco se sale nada',
        (tester) async {
      final model = _Model();
      await _mount(tester, model, locale: const Locale('ru'), textScale: 1.3);
      expect(inside(tester.getRect(
              find.byKey(const ValueKey('conectar-movil:codigo')))), isTrue);
      expect(inside(tester.getRect(
              find.byKey(const ValueKey('conectar-movil:esperando')))), isTrue);
      model.state = ConectarMovilState.needsReceive;
      await tester.pump();
      expect(inside(tester.getRect(find.byKey(_k('recibir')))), isTrue);
      model.state = ConectarMovilState.noWifi;
      await tester.pump();
      expect(inside(tester.getRect(find.byKey(_k('reintentar')))), isTrue);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('en el teléfono (360 dp) tampoco se desborda', (tester) async {
    final model = _Model(sessions: [
      _phone('Pixel de Ana', const Duration(minutes: 5)),
    ]);
    await _mount(tester, model,
        surface: const Size(360, 720), textScale: 1.3, locale: const Locale('de'));
    expect(tester.takeException(), isNull);
  });

  group('sobre el receptor de verdad', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('la preferencia nace apagada y está declarada para viajar en la copia',
        () {
      for (final name in [
        RuntimeConectarMovil.prefKey,
        RuntimeConectarMovil.webPrefKey,
      ]) {
        final key = PrefsRegistry.keys.where((k) => k.name == name).single;
        expect(key.defaultValue, isFalse, reason: name);
        expect(key.scope.travels, isTrue, reason: name);
      }
      final handoff =
          PrefsRegistry.keys.where((k) => k.name == 'cast_handoff').single;
      expect(handoff.defaultValue, isFalse,
          reason: '«Enviar a otro aparato y traer aquí» nace apagado');
    });

    test('las confianzas no viajan en la copia: los pases que guarda quien '
        'envía y los que emite esta TV son secretos «de este aparato»', () {
      // Las dos claves reales del almacén cifrado.
      final stores = {
        'lib/services/cast/cast_trust_store.dart': 'cast.trust.v1',
        'lib/widgets/cast/cast_receiver_runtime.dart': 'cast.tv.tokens',
      };
      for (final e in stores.entries) {
        expect(File(e.key).readAsStringSync(), contains("'${e.value}'"),
            reason: '${e.key} ya no guarda en ${e.value}: revisa esta prueba');
        final owners = PrefsRegistry.secrets
            .where((s) => s.family
                ? e.value.startsWith(s.name)
                : s.name == e.value)
            .toList();
        expect(owners, hasLength(1), reason: e.value);
        expect(owners.single.scope.travels, isFalse, reason: e.value);
      }
      // Y ninguna preferencia corriente (las que sí viajan) guarda pases.
      for (final k in PrefsRegistry.keys.where((k) => k.scope.travels)) {
        expect(k.name.contains('trust') || k.name.contains('token'), isFalse,
            reason: k.name);
      }
    });

    testWidgets('apagada de fábrica; encenderla se guarda; sin pases tras '
        'restaurar una copia se dice', (tester) async {
      final runtime = CastReceiverRuntime(advertise: false);
      final model = RuntimeConectarMovil(runtime);
      await tester.pump();
      expect(model.on, isFalse);
      expect(model.state, ConectarMovilState.off);
      expect(model.webAvailable, isFalse);
      expect(model.webOn, isFalse);
      expect(model.invite, isNull);
      expect(model.restored, isFalse);
      model.dispose();

      SharedPreferences.setMockInitialValues(
          {'companion_control': true, 'backup_restored_at': 1798837200000});
      final restored = RuntimeConectarMovil(runtime);
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)));
      expect(restored.on, isTrue, reason: 'el interruptor sí viaja');
      expect(restored.sessions, isEmpty, reason: 'los pases no');
      expect(restored.restored, isTrue);
      restored.dispose();
    });
  });

  testWidgets('«último uso» sin plurales: ahora, minutos, horas y fecha',
      (tester) async {
    late BuildContext context;
    await pumpDesign(
        tester, Builder(builder: (c) { context = c; return const SizedBox(); }));
    String at(Duration ago) =>
        phoneLastUsed(context, _now.subtract(ago), now: _now);
    expect(at(const Duration(seconds: 20)), 'Último uso: ahora mismo');
    expect(at(const Duration(minutes: 1)), 'Último uso: hace 1 min');
    expect(at(const Duration(minutes: 59)), 'Último uso: hace 59 min');
    expect(at(const Duration(hours: 1)), 'Último uso: hace 1 h');
    expect(at(const Duration(hours: 23)), 'Último uso: hace 23 h');
    expect(at(const Duration(days: 2)),
        allOf(startsWith('Último uso: '), contains('30 dic')));
  });
}
