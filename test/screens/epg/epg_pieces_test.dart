import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/screens/epg/epg_mini_guide.dart';
import 'package:rensi_iptv/screens/epg/epg_number_pad.dart';
import 'package:rensi_iptv/screens/epg/epg_reminders.dart';
import 'package:rensi_iptv/services/epg/epg_models.dart';
import 'package:rensi_iptv/services/reminder_service.dart';
import 'package:rensi_iptv/widgets/epg_guide_sheet.dart';

import '../../design/design_harness.dart';
import 'guide_support.dart';

void main() {
  setUpAll(loadDesignFonts);

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)));
      await tester.pump(const Duration(milliseconds: 120));
    }
  }

  Future<void> prepare(WidgetTester tester) async {
    await tester.runAsync(() => setUpGuide(channels: 10));
    addTearDown(() => tester.runAsync(tearDownGuide));
    addTearDown(() => tester.pumpWidget(const SizedBox()));
  }

  ReminderData reminder(int i, DateTime start) => ReminderData(
        id: 'r$i',
        channelId: '$i',
        playlistId: guidePlaylist.id,
        title: 'Final $i',
        start: start,
        notificationId: i,
      );

  group('miniguía', () {
    testWidgets('ahora y siguiente; cambia con el canal', (tester) async {
      await prepare(tester);
      final store = FakeEpgStore();
      Widget guide(String key) => EpgMiniGuide(
          playlist: guidePlaylist,
          channelKey: key,
          store: store,
          clock: () => guideNow);
      await pumpDesign(tester, guide('1'));
      await settle(tester);
      expect(find.text('P1-20'), findsOneWidget);
      expect(find.text('P1-21'), findsOneWidget);
      expect(find.text('P1-22'), findsNothing);
      expect(find.byType(RensiProgressBar), findsOneWidget);
      await pumpDesign(tester, guide('7'));
      await settle(tester);
      expect(find.text('Sin información'), findsOneWidget);
    });

    testWidgets('con onSelect se recorre con la cruceta', (tester) async {
      await prepare(tester);
      EpgProgramme? chosen;
      await pumpDesign(
          tester,
          EpgMiniGuide(
              playlist: guidePlaylist,
              channelKey: '1',
              items: 3,
              autofocus: true,
              store: FakeEpgStore(),
              clock: () => guideNow,
              onSelect: (p) => chosen = p));
      await settle(tester);
      await press(tester, LogicalKeyboardKey.arrowDown);
      await press(tester, LogicalKeyboardKey.select);
      expect(chosen!.title, 'P1-21');
    });
  });

  group('programación de un canal', () {
    Widget sheet(String key, {VoidCallback? onWatch}) => Align(
          alignment: Alignment.bottomCenter,
          child: SizedBox(
            height: 460,
            child: EpgGuideSheet(
              channelId: 'canal$key.es',
              playlistId: guidePlaylist.id,
              channelName: 'Canal $key',
              streamId: key,
              store: FakeEpgStore(),
              clock: () => guideNow,
              onWatch: onWatch,
            ),
          ),
        );

    for (final (name, surface) in [
      ('TV', tvSurface),
      ('móvil', phoneSurface),
    ]) {
      testWidgets('$name: días, y el foco en lo que se emite', (tester) async {
        await prepare(tester);
        var watched = 0;
        await pumpDesign(tester, sheet('1', onWatch: () => watched++),
            surface: surface);
        await settle(tester);
        expect(find.text('Hoy'), findsOneWidget);
        expect(find.text('Mañana'), findsOneWidget);
        expect(find.text('P1-20'), findsOneWidget);
        await press(tester, LogicalKeyboardKey.select);
        expect(watched, 1);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('sin guía lo dice', (tester) async {
      await prepare(tester);
      await pumpDesign(tester, sheet('7'));
      await settle(tester);
      expect(find.text('Este canal no tiene programación'), findsOneWidget);
    });
  });

  testWidgets('teclado de números: 1, 2 e Ir', (tester) async {
    int? number;
    await pumpDesign(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () async =>
              number = await showEpgNumberPad(context, max: 100),
          child: const Text('abrir'),
        ),
      ),
    );
    await tester.tap(find.text('abrir'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await press(tester, LogicalKeyboardKey.select);
    await press(tester, LogicalKeyboardKey.arrowRight);
    await press(tester, LogicalKeyboardKey.select);
    expect(find.text('12'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(const ValueKey('f:numero:ir')));
    await tester.pump(const Duration(milliseconds: 500));
    expect(number, 12);
  });

  group('recordatorios', () {
    testWidgets('OK lo quita y la fila ofrece deshacer', (tester) async {
      await prepare(tester);
      await tester.runAsync(() => guideDb.upsertReminder(
          reminder(4, guideNow.add(const Duration(hours: 2)))
              .toCompanion(true)));
      await pumpDesign(tester, EpgRemindersList(clock: () => guideNow));
      await settle(tester);
      expect(find.text('Final 4'), findsOneWidget);
      expect(find.textContaining('Canal 4'), findsOneWidget);
      await press(tester, LogicalKeyboardKey.select);
      await settle(tester);
      expect(find.text('Deshacer'), findsOneWidget);
      expect(await tester.runAsync(guideDb.getAllReminders), isEmpty);
    });

    testWidgets('el aviso en pantalla empieza en «Ahora no»', (tester) async {
      await prepare(tester);
      final r = reminder(4, DateTime.now().add(const Duration(minutes: 4)));
      await tester
          .runAsync(() => guideDb.upsertReminder(r.toCompanion(true)));
      late BuildContext home;
      await pumpDesign(tester, Builder(builder: (context) {
        home = context;
        return const SizedBox.expand();
      }));
      EpgReminderAlerts.show(home, r);
      await settle(tester);
      expect(find.text('Final 4'), findsOneWidget);
      expect(find.text('Ver canal'), findsOneWidget);
      expect(find.textContaining('Empieza en 4 min'), findsOneWidget);
      await press(tester, LogicalKeyboardKey.select);
      await settle(tester);
      expect(find.text('Final 4'), findsNothing);
      expect(await tester.runAsync(guideDb.getAllReminders), isEmpty);
    });
  });

  group('vigilante', () {
    setUp(() => setUpGuide(channels: 10));
    tearDown(tearDownGuide);

    test('avisa una vez, cinco minutos antes, y limpia lo pasado', () async {
      final due = <String>[];
      await guideDb.upsertReminder(
          reminder(1, guideNow.add(const Duration(minutes: 4)))
              .toCompanion(true));
      await guideDb.upsertReminder(
          reminder(2, guideNow.add(const Duration(minutes: 40)))
              .toCompanion(true));
      await guideDb.upsertReminder(
          reminder(3, guideNow.subtract(const Duration(hours: 3)))
              .toCompanion(true));
      final w = ReminderWatcher(
          ReminderService(guideDb), (r) => due.add(r.id),
          clock: () => guideNow)
        ..start();
      await Future<void>.delayed(const Duration(milliseconds: 200));
      ReminderService.changes.value++;
      await Future<void>.delayed(const Duration(milliseconds: 200));
      w.stop();
      expect(due, ['r1']);
      expect((await guideDb.getAllReminders()).map((r) => r.id),
          unorderedEquals(['r1', 'r2']));
    });
  });
}
