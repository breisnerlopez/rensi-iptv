import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:rensi_iptv/input/input.dart';
import 'package:rensi_iptv/screens/file_browser_screen.dart';
import 'package:rensi_iptv/services/app_navigator.dart';
import 'package:rensi_iptv/services/player_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../input/support.dart';

class _Paths extends PathProviderPlatform {
  _Paths(this.root);
  final String root;

  @override
  Future<List<String>?> getExternalStoragePaths(
          {StorageDirectory? type}) async =>
      [root];
}

void main() {
  late Directory root;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    root = Directory.systemTemp.createTempSync('explorador');
    Directory('${root.path}/copias').createSync();
    File('${root.path}/copias/a.rensi').createSync();
    PathProviderPlatform.instance = _Paths(root.path);
    RemoteKeyInterceptor.instance.install();
  });
  tearDown(() {
    RemoteKeyInterceptor.instance.uninstall();
    root.deleteSync(recursive: true);
  });

  Future<void> io(WidgetTester tester) async {
    for (var i = 0; i < 25; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)));
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// Lo que no se consume al soltar, Android lo vuelve un ATRÁS de ruta.
  Future<void> back(WidgetTester tester) async {
    final b = RemoteButton.of(RemoteKeys.back)..down();
    await tester.pump(const Duration(milliseconds: 100));
    if (!b.up()) await tester.binding.handlePopRoute();
    await io(tester);
  }

  testWidgets('ATRÁS sube una carpeta y, en la raíz, cierra el explorador',
      (tester) async {
    await tester.pumpWidget(remoteApp(const Scaffold(body: Text('origen'))));
    appNavigatorKey.currentState!.push(MaterialPageRoute<void>(
        builder: (_) => const FileBrowserScreen(
            title: 'Explorador', extensions: ['rensi'])));
    await io(tester);
    await tester.tap(find.text('copias'));
    await io(tester);
    expect(find.text('a.rensi'), findsOneWidget);

    await tester.tapKey(RemoteKeys.down);
    await back(tester);
    expect(find.text('copias'), findsOneWidget, reason: 'sube, no se cierra');

    await tester.tapKey(RemoteKeys.down);
    await back(tester);
    expect(find.text('Explorador'), findsNothing);
    expect(find.text('origen'), findsOneWidget);
  });

  testWidgets('un panel cerrado con ATRÁS no se come el siguiente',
      (tester) async {
    await tester.pumpWidget(remoteApp(Focus(
      autofocus: true,
      onKeyEvent: (_, e) {
        if (e is! KeyDownEvent) return KeyEventResult.ignored;
        PlayerState.overlayClosedByBack = true;
        return KeyEventResult.handled;
      },
      child: const SizedBox(),
    )));
    await tester.pump();
    final b = RemoteButton.of(RemoteKeys.back)..down();
    expect(b.up(), isTrue);
    expect(PlayerState.overlayClosedByBack, isFalse);
  });
}
