import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/navigation/app_section.dart';
import 'package:rensi_iptv/navigation/home_shell.dart';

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

const allSections = AppSection.values;
