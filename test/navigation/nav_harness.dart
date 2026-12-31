import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/models/epg_entry.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/navigation/app_section.dart';
import 'package:rensi_iptv/navigation/guide_bridge.dart';
import 'package:rensi_iptv/navigation/home_shell.dart';
import 'package:rensi_iptv/navigation/resume_point.dart';

import '../integration/harness.dart';

export '../integration/harness.dart';

const Size tv960 = Size(960, 540);
const Size phone390 = Size(390, 844);

/// Monta [home] en la superficie REAL de la TV (960×540 con dpr 2) o del
/// teléfono, y no en la de 1280 del arnés común.
Future<void> pumpAt(WidgetTester tester, Widget home, Size size,
    {Locale locale = const Locale('es')}) async {
  tester.view.devicePixelRatio = 2;
  tester.view.physicalSize = size * 2;
  addTearDown(tester.view.reset);
  await pumpScreen(tester, home, size: null, locale: locale);
  await tester.pump(const Duration(milliseconds: 400));
}

/// Una pulsación: baja, sube y deja que todo se asiente.
Future<void> key(WidgetTester tester, LogicalKeyboardKey k,
    {int times = 1}) async {
  for (var i = 0; i < times; i++) {
    await tester.sendKeyEvent(k);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }
}

const kUp = LogicalKeyboardKey.arrowUp;
const kDown = LogicalKeyboardKey.arrowDown;
const kLeft = LogicalKeyboardKey.arrowLeft;
const kRight = LogicalKeyboardKey.arrowRight;
const kOk = LogicalKeyboardKey.select;

/// ATRÁS como llega en Android: nadie consume la tecla y el sistema pide cerrar
/// la ruta.
Future<void> androidBack(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

/// La clave `f:…` del elemento enfocado, o null.
String? focusedKey() {
  final context = FocusManager.instance.primaryFocus?.context;
  if (context == null) return null;
  String? found;
  bool check(Element e) {
    final k = e.widget.key;
    if (k is ValueKey<String> && k.value.startsWith('f:')) {
      found = k.value;
      return false;
    }
    return true;
  }

  if (check(context as Element)) context.visitAncestorElements(check);
  return found;
}

HomeShellState shell(WidgetTester tester) =>
    tester.state<HomeShellState>(find.byType(HomeShell));

/// Registra las salidas de la app (`SystemNavigator.pop`).
List<String> recordExits(WidgetTester tester) {
  final calls = <String>[];
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'SystemNavigator.pop') calls.add(call.method);
    return null;
  });
  addTearDown(() =>
      messenger.setMockMethodCallHandler(SystemChannels.platform, null));
  return calls;
}

final Playlist fakePlaylist = Playlist(
  id: 'p1',
  name: 'Mi lista',
  type: PlaylistType.xtream,
  url: 'http://example.test',
  username: 'u',
  password: 'p',
  createdAt: DateTime(2026),
);

/// Sin guía guardada: los tests no dependen de la base de la que salga.
class NoGuide implements GuideStore {
  const NoGuide();
  @override
  Listenable? get changes => null;
  @override
  Future<List<EpgEntry>> range(ContentItem _, DateTime __, DateTime ___) async =>
      const [];
}

/// Guía y arranque como si la app acabara de abrirse.
void resetNavigation() {
  GuideBridge.open = (_, {channel}) async {};
  GuideBridge.store = (_) => const NoGuide();
  ResumePoint.reset();
  ResumePoint.process = 'este';
}

const allSections = AppSection.values;

/// El elemento enfocado se ve: tiene caja, está en pantalla y a la derecha del
/// raíl.
void expectFocusVisible(WidgetTester tester, String where) {
  final focus = FocusManager.instance.primaryFocus;
  expect(focus, isNotNull, reason: '$where: nada enfocado');
  expect(focus, isNot(isA<FocusScopeNode>()),
      reason: '$where: el foco está en el aire');
  final screen = Offset.zero & tester.view.physicalSize / 2;
  expect(focus!.rect.isFinite && !focus.rect.isEmpty, isTrue,
      reason: '$where: lo enfocado no ocupa sitio (${focus.rect})');
  expect(focus.rect.overlaps(screen), isTrue,
      reason: '$where: lo enfocado (${focus.rect}) no se ve');
}

/// CONTRATO armazón ↔ sección, para cualquier sección en TV. Deja el foco en
/// el raíl.
///
///  1. OK en el raíl la abre y el foco queda en un elemento que SE VE, sin
///     pulsar nada más ([first], si se dice cuál);
///  2. las flechas mueven el foco (si hay más de un elemento);
///  3. IZQUIERDA acaba en la entrada activa del raíl;
///  4. DERECHA vuelve al contenido.
Future<void> expectSectionContract(WidgetTester tester, AppSection section,
    {String? first}) async {
  final where = section.name;
  Future<void> toRail() async {
    for (var i = 0; i < 12 && focusedKey()?.startsWith('f:rail:') != true; i++) {
      await key(tester, kLeft);
    }
    expect(focusedKey(), startsWith('f:rail:'),
        reason: '$where: IZQUIERDA no llega al raíl');
  }

  await toRail();
  final target = 'f:rail:${section.name}';
  for (final k in [kUp, kDown]) {
    for (var i = 0; i < 9 && focusedKey() != target; i++) {
      await key(tester, k);
    }
  }
  expect(focusedKey(), target);
  await key(tester, kOk);
  await settle(tester);
  await tester.pump(const Duration(milliseconds: 400));
  await settle(tester);
  expect(shell(tester).current, section);
  expect(focusedKey()?.startsWith('f:rail:'), isNot(isTrue),
      reason: '$where: el foco sigue en el raíl');
  expectFocusVisible(tester, where);
  if (first != null) expect(focusedKey(), first);

  final entered = FocusManager.instance.primaryFocus;
  final scope = entered!.nearestScope!;
  if (scope.traversalDescendants.length > 1) {
    await key(tester, kDown);
    if (FocusManager.instance.primaryFocus == entered) await key(tester, kUp);
    if (FocusManager.instance.primaryFocus == entered) {
      await key(tester, kRight);
    }
    expect(FocusManager.instance.primaryFocus, isNot(entered),
        reason: '$where: las flechas no mueven nada');
    expectFocusVisible(tester, where);
  }
  await toRail();
  expect(focusedKey(), target, reason: '$where: vuelve a su entrada');
  await key(tester, kRight);
  expect(focusedKey()?.startsWith('f:rail:'), isNot(isTrue));
  expectFocusVisible(tester, '$where, al volver');
  await toRail();
}
