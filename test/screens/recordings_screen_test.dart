// «Grabaciones»: se ven, se abren y se borran.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/screens/recordings_screen.dart';
import 'package:rensi_iptv/services/dvr_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late Directory dir;
  final realFree = DvrService.instance.freeSpace;
  final dvr = DvrService.instance;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('grab');
    dvr.internalDirectory = () async => dir;
    dvr.freeSpace = (_) async => 12 * 1024 * 1024 * 1024;
    SharedPreferences.setMockInitialValues({});
  });
  tearDown(() {
    dvr.internalDirectory = null;
    dvr.freeSpace = realFree;
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  /// Deja terminar lo que lee del disco o abre el servidor local (de verdad).
  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 100; i++) {
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)));
      await t.pump();
      if (i > 1 && find.byType(CircularProgressIndicator).evaluate().isEmpty) {
        break;
      }
    }
    await t.pumpAndSettle();
  }

  Future<void> pump(WidgetTester t) async {
    await t.pumpWidget(MaterialApp(
      locale: const Locale('es'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: const RecordingsScreen(),
    ));
    await settle(t);
  }

  void put(String name, int bytes) =>
      File('${dir.path}/$name').writeAsBytesSync(List.filled(bytes, 0));

  testWidgets('vacía: dice cómo grabar', (t) async {
    await pump(t);
    expect(find.textContaining('OK › Grabar'), findsOneWidget);
  });

  testWidgets('lista con canal y tamaño; ver abre el archivo; borrar pide confirmación',
      (t) async {
    put('Canal_Uno-${DateTime(2027, 1, 1, 21).millisecondsSinceEpoch}.ts',
        3 * 1024 * 1024);
    put('Canal_Dos-${DateTime(2027, 1, 1, 22).millisecondsSinceEpoch}.ts', 100);
    await pump(t);
    expect(find.text('Canal Uno'), findsOneWidget);
    expect(find.text('Canal Dos'), findsOneWidget);
    expect(find.text('3 MB'), findsOneWidget);
    // La más reciente, arriba.
    expect(t.getTopLeft(find.text('Canal Dos')).dy,
        lessThan(t.getTopLeft(find.text('Canal Uno')).dy));

    final opened = <ContentItem>[];
    final real = recordingPlayer;
    addTearDown(() => recordingPlayer = real);
    recordingPlayer = (item) {
      opened.add(item);
      return const Scaffold(body: Text('reproductor'));
    };
    await t.tap(find.text('Canal Uno'));
    await t.pumpAndSettle();
    await t.tap(find.text('Ver'));
    await settle(t);
    // Por el servidor local, como una película (ver RecordingServer).
    expect(opened.single.url, startsWith('http://127.0.0.1:'));
    expect(opened.single.url, endsWith('/g.ts'));
    expect(opened.single.name, 'Canal Uno');
    t.state<NavigatorState>(find.byType(Navigator)).pop();
    await t.pumpAndSettle();

    await t.tap(find.text('Canal Uno'));
    await t.pumpAndSettle();
    await t.tap(find.text('Borrar'));
    await t.pumpAndSettle();
    expect(find.text('¿Borrar «Canal Uno»?'), findsOneWidget);
    await t.tap(find.text('Borrar').last);
    await settle(t);
    await t.pumpAndSettle(const Duration(seconds: 1));
    expect(find.text('Canal Uno'), findsNothing);
    expect(find.text('Canal Dos'), findsOneWidget);
    expect(dir.listSync(), hasLength(1));
    await t.pump(const Duration(seconds: 8)); // el aviso se va solo
  });

  testWidgets('cada fila dice fecha, duración y tamaño; arriba, lo grabado y '
      'lo libre', (t) async {
    File('${dir.path}/Canal_Uno-20270101-210000.ts').writeAsBytesSync(
        File('test/fixtures/directo_dos_pistas.ts').readAsBytesSync());
    put('Canal_Dos-20270101-220000.ts', 2 * 1024 * 1024); // sin relojes
    await pump(t);
    expect(
        t.widget<Text>(find.byKey(const ValueKey('recordings_summary'))).data,
        'Grabado: 3 MB · Libre: 12,0 GB');
    final real = find.descendant(
        of: find.byKey(ValueKey('recording:${dir.path}/Canal_Uno-20270101-210000.ts')),
        matching: find.textContaining(RegExp(r'21:00 · \d\d:\d\d$')));
    expect(real, findsOneWidget, reason: 'fecha · hora · duración');
    // La que no se sabe cuánto dura: solo la fecha.
    expect(
        find.descendant(
            of: find.byKey(
                ValueKey('recording:${dir.path}/Canal_Dos-20270101-220000.ts')),
            matching: find.textContaining(RegExp(r'22:00$'))),
        findsOneWidget);
    expect(recordingLength(const Duration(hours: 1, minutes: 2, seconds: 35)),
        '1:02:35');
    expect(recordingLength(const Duration(minutes: 2, seconds: 5)), '02:05');
  });

  testWidgets('con el mando: foco en la primera, OK abre, ATRÁS cierra sin '
      'tocar nada, OK en «Ver» abre el reproductor de la app', (t) async {
    Future<void> key(LogicalKeyboardKey k) async {
      if (k == LogicalKeyboardKey.goBack) {
        // ATRÁS del mando llega como «volver» del sistema.
        await t.binding.handlePopRoute();
        await t.pumpAndSettle();
        return;
      }
      await t.sendKeyDownEvent(k);
      await t.pump(const Duration(milliseconds: 20));
      await t.sendKeyUpEvent(k);
      await t.pumpAndSettle();
    }

    // Con una lista Xtream activa (lo normal): la grabación se abre como el
    // archivo que es, no como una película del proveedor.
    final before = AppState.currentPlaylist;
    addTearDown(() => AppState.currentPlaylist = before);
    AppState.currentPlaylist = Playlist(
      id: 'x',
      name: 'Panel',
      type: PlaylistType.xtream,
      url: 'http://panel.example:8080',
      username: 'u',
      password: 'p',
      createdAt: DateTime(2026),
    );
    put('Canal_Uno-20270101-210000.ts', 3 * 1024 * 1024);
    put('Canal_Dos-20270101-220000.ts', 2 * 1024 * 1024);
    await pump(t);
    final opened = <ContentItem>[];
    final real = recordingPlayer;
    addTearDown(() => recordingPlayer = real);
    recordingPlayer = (item) {
      opened.add(item);
      return const Scaffold(body: Text('reproductor'));
    };
    bool focused(String text) {
      final focus = FocusManager.instance.primaryFocus?.context;
      if (focus == null) return false;
      return find
          .descendant(of: find.byWidget(focus.widget), matching: find.text(text))
          .evaluate()
          .isNotEmpty ||
          find
              .ancestor(of: find.text(text), matching: find.byWidget(focus.widget))
              .evaluate()
              .isNotEmpty;
    }

    // El foco nace en la más reciente.
    expect(focused('Canal Dos'), isTrue);
    await key(LogicalKeyboardKey.arrowDown);
    expect(focused('Canal Uno'), isTrue);
    // OK abre las acciones; ATRÁS las cierra sin borrar ni abrir nada.
    await key(LogicalKeyboardKey.select);
    expect(find.text('Ver'), findsOneWidget);
    expect(find.text('Borrar'), findsOneWidget);
    await key(LogicalKeyboardKey.goBack);
    expect(find.text('Ver'), findsNothing);
    expect(opened, isEmpty);
    expect(dir.listSync(), hasLength(2));
    expect(focused('Canal Uno'), isTrue, reason: 'el foco vuelve a su fila');
    // OK, y OK en «Ver» (la primera): el reproductor de la app con el archivo.
    await key(LogicalKeyboardKey.select);
    await key(LogicalKeyboardKey.select);
    await settle(t);
    expect(opened.single.name, 'Canal Uno');
    expect(opened.single.id, '${dir.path}/Canal_Uno-20270101-210000.ts');
    expect(opened.single.url, startsWith('http://127.0.0.1:'));
    expect(find.text('reproductor'), findsOneWidget);
    expect(AppState.currentPlaylist?.type, PlaylistType.m3u,
        reason: 'mientras se ve, sin lista del proveedor');
    // ATRÁS vuelve a la lista.
    await key(LogicalKeyboardKey.goBack);
    expect(find.text('Canal Uno'), findsOneWidget);
    expect(AppState.currentPlaylist?.id, 'x', reason: 'y la lista vuelve');
  });
}
