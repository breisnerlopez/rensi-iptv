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
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/services/dvr/recording_card.dart';
import 'package:rensi_iptv/services/dvr_service.dart';
import 'package:rensi_iptv/widgets/player_widget.dart';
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
    // La lista sale primero; las duraciones se leen después (cada paso de
    // lectura del disco necesita su vuelta).
    for (var i = 0; i < 40; i++) {
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)));
      await t.pump();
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

  Future<void> press(WidgetTester t, LogicalKeyboardKey k) async {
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

  /// El texto de la fila (o el botón) que tiene el foco.
  bool onFocus(String text) {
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

  String file(String channel, int hour) =>
      '${dir.path}/$channel-20270101-${hour.toString().padLeft(2, '0')}0000.ts';

  /// Una grabación con su ficha.
  String rec(String channel, int hour, {RecordingCard? card, int bytes = 1024 * 1024}) {
    final path = file(channel, hour);
    File(path).writeAsBytesSync(List.filled(bytes, 0));
    card?.write(path);
    return path;
  }

  testWidgets('la fila se llama como el programa de la guía y dice el canal; '
      'sin guía, el canal; y por qué terminó, si no la paraste tú', (t) async {
    rec('La_1', 21,
        card: const RecordingCard(
            channel: 'La 1 HD', program: 'Telediario', end: RecordingEnd.limit));
    rec('Canal_Dos', 20, card: const RecordingCard(end: RecordingEnd.stopped));
    rec('Canal_Tres', 19, card: const RecordingCard(end: RecordingEnd.killed));
    rec('Canal_Cuatro', 18); // sin ficha (de una versión anterior)
    await pump(t);
    expect(find.text('Telediario'), findsOneWidget);
    expect(find.textContaining('La 1 HD · '), findsOneWidget);
    expect(find.textContaining('Llegó a la duración máxima'), findsOneWidget);
    expect(find.text('Canal Dos'), findsOneWidget);
    expect(find.textContaining('Recuperada tras un cierre inesperado'),
        findsOneWidget);
    expect(find.text('Canal Cuatro'), findsOneWidget);
    // Parada a mano o sin ficha: nada que contar.
    for (final path in [file('Canal_Dos', 20), file('Canal_Cuatro', 18)]) {
      final row = t.widget<RensiListRow>(find.byKey(ValueKey('recording:$path')));
      expect(row.subtitle, isNot(contains('\n')));
    }
    // Para el lector de pantalla, todo en una frase.
    final row = t.widget<RensiListRow>(
        find.byKey(ValueKey('recording:${file('La_1', 21)}')));
    expect(row.semanticValue, contains('La 1 HD'));
    expect(row.semanticValue, contains('Llegó a la duración máxima'));
    expect(row.semanticValue, contains('1 MB'));
  });

  testWidgets('empezó por lo ya visto y le falta un trozo: la fila lo dice '
      '(también al lector), junto al motivo de fin si lo hay; a las demás, '
      'nada', (t) async {
    rec('La_1', 21, card: const RecordingCard(channel: 'La 1 HD', gap: true));
    rec('Canal_Dos', 20,
        card: const RecordingCard(partial: true, end: RecordingEnd.limit));
    rec('Canal_Tres', 19, card: const RecordingCard(end: RecordingEnd.stopped));
    await pump(t);
    const missing = 'Le falta un trozo de lo ya visto';
    final one = t.widget<RensiListRow>(
        find.byKey(ValueKey('recording:${file('La_1', 21)}')));
    expect(one.subtitle, contains(missing));
    expect(one.semanticValue, contains(missing));
    final two = t.widget<RensiListRow>(
        find.byKey(ValueKey('recording:${file('Canal_Dos', 20)}')));
    expect(two.subtitle,
        contains('Llegó a la duración máxima · $missing'));
    final three = t.widget<RensiListRow>(
        find.byKey(ValueKey('recording:${file('Canal_Tres', 19)}')));
    expect(three.subtitle, isNot(contains(missing)));
    for (final locale in AppLocalizations.supportedLocales) {
      final loc = lookupAppLocalizations(locale);
      expect(recordingMissingText(const RecordingCard(gap: true), loc),
          isNotEmpty);
      expect(recordingMissingText(const RecordingCard(), loc), isNull);
      expect(recordingMissingText(null, loc), isNull);
    }
  });

  testWidgets('cada motivo de fin tiene su texto en los 10 idiomas', (t) async {
    for (final locale in AppLocalizations.supportedLocales) {
      final loc = lookupAppLocalizations(locale);
      final texts = {
        for (final end in RecordingEnd.values) end: recordingEndText(end, loc),
      };
      expect(texts[RecordingEnd.stopped], isNull);
      final said = texts.values.nonNulls.toSet();
      expect(said, hasLength(RecordingEnd.values.length - 1),
          reason: '$locale: un texto distinto por motivo');
    }
  });

  testWidgets('tras un cierre a la fuerza: «Recuperamos 1 grabación», una vez',
      (t) async {
    rec('Canal_Uno', 21, bytes: 188 * 50);
    File('${file('Canal_Uno', 21)}${DvrService.markerSuffix}')
        .writeAsStringSync('');
    await pump(t);
    expect(find.text('Recuperamos 1 grabación tras un cierre inesperado.'),
        findsOneWidget);
    expect(find.textContaining('Recuperada tras un cierre inesperado'),
        findsOneWidget);
    expect(dvr.recovered.value, 0);
    await t.pump(const Duration(seconds: 8));
    expect(find.text('Recuperamos 1 grabación tras un cierre inesperado.'),
        findsNothing);
  });

  testWidgets('continuar donde se dejó: la ficha guarda la posición; vista '
      'hasta el final queda como «Vista» y vuelve a empezar', (t) async {
    final path = rec('Canal_Uno', 21);
    final opened = <(ContentItem, int)>[];
    final realPlayer = recordingPlayer, realProgress = takeRecordingProgress;
    addTearDown(() {
      recordingPlayer = realPlayer;
      takeRecordingProgress = realProgress;
    });
    recordingPlayer = (item, startMs) {
      opened.add((item, startMs));
      return const Scaffold(body: Text('reproductor'));
    };
    (Duration, Duration)? progress =
        (const Duration(minutes: 12, seconds: 30), const Duration(minutes: 40));
    takeRecordingProgress = (p) async {
      expect(p, path);
      return progress;
    };
    await pump(t);

    // Primera vez: «Ver», desde el principio.
    await press(t, LogicalKeyboardKey.select);
    expect(find.text('Ver'), findsOneWidget);
    expect(find.textContaining('Continuar desde'), findsNothing);
    await press(t, LogicalKeyboardKey.select);
    await settle(t);
    expect(opened.single.$2, 0);
    await press(t, LogicalKeyboardKey.goBack);
    await settle(t);
    expect(RecordingCard.read(path)!.watched,
        const Duration(minutes: 12, seconds: 30));
    expect(find.textContaining('Vas por 12:30'), findsOneWidget);
    expect(onFocus('Canal Uno'), isTrue, reason: 'el foco vuelve a su fila');

    // Segunda: el foco está en «Continuar desde 12:30».
    await press(t, LogicalKeyboardKey.select);
    expect(onFocus('Continuar desde 12:30'), isTrue);
    expect(find.text('Ver desde el principio'), findsOneWidget);
    progress = (const Duration(minutes: 39, seconds: 50), const Duration(minutes: 40));
    await press(t, LogicalKeyboardKey.select);
    await settle(t);
    expect(opened.last.$2, const Duration(minutes: 12, seconds: 30).inMilliseconds);
    await press(t, LogicalKeyboardKey.goBack);
    await settle(t);
    final card = RecordingCard.read(path)!;
    expect(card.seen, isTrue);
    expect(card.watched, Duration.zero);
    expect(find.textContaining('Vista'), findsOneWidget);

    // Ya vista: otra vez «Ver», desde el principio. Y «Ver desde el
    // principio» existe cuando hay por dónde seguir.
    await press(t, LogicalKeyboardKey.select);
    expect(find.text('Ver'), findsOneWidget);
    expect(find.textContaining('Continuar desde'), findsNothing);
    // Si el reproductor no guardó nada (se salió al instante), no se toca.
    progress = null;
    await press(t, LogicalKeyboardKey.select);
    await settle(t);
    await press(t, LogicalKeyboardKey.goBack);
    await settle(t);
    expect(RecordingCard.read(path)!.seen, isTrue);
  });

  testWidgets('borrar varias con el mando: se eligen, se confirma con lo que '
      'se libera, y el foco queda en la vecina; ATRÁS deja de elegir',
      (t) async {
    final a = rec('Canal_A', 23, bytes: 2 * 1024 * 1024);
    final b = rec('Canal_B', 22, bytes: 3 * 1024 * 1024);
    final c = rec('Canal_C', 21);
    final d = rec('Canal_D', 20);
    await pump(t);
    expect(onFocus('Canal A'), isTrue);
    await press(t, LogicalKeyboardKey.arrowUp);
    expect(onFocus('Borrar varias'), isTrue);
    await press(t, LogicalKeyboardKey.select);
    expect(find.text('Elegir cuáles'), findsOneWidget);
    expect(find.textContaining('ya vista'), findsNothing,
        reason: 'no hay ninguna vista');
    await press(t, LogicalKeyboardKey.select);
    await settle(t);
    // Eligiendo: el foco en la primera; OK marca y desmarca.
    expect(onFocus('Canal A'), isTrue);
    final delete = find.byKey(const ValueKey('recordings:delete_picked'));
    expect(t.widget<RensiListRow>(delete).enabled, isFalse);
    expect(find.text('Borrar 0 grabaciones'), findsOneWidget);
    await press(t, LogicalKeyboardKey.select);
    expect(find.byKey(ValueKey('recording:check:on:$a')), findsOneWidget);
    expect(find.text('Borrar 1 grabación'), findsOneWidget);
    await press(t, LogicalKeyboardKey.select);
    expect(find.byKey(ValueKey('recording:check:off:$a')), findsOneWidget);
    await press(t, LogicalKeyboardKey.select);
    expect(find.text('Borrar 1 grabación'), findsOneWidget);
    expect(onFocus('Canal A'), isTrue, reason: 'marcar no mueve el foco');
    await press(t, LogicalKeyboardKey.arrowDown);
    expect(onFocus('Canal B'), isTrue);
    await press(t, LogicalKeyboardKey.select);
    expect(find.text('Borrar 2 grabaciones'), findsOneWidget);
    // ATRÁS: deja de elegir, sigue en la pantalla, no borra nada.
    await press(t, LogicalKeyboardKey.goBack);
    expect(find.byKey(const ValueKey('recordings:delete_picked')), findsNothing);
    expect(find.text('Canal A'), findsOneWidget);
    expect(dir.listSync().where((f) => f.path.endsWith('.ts')), hasLength(4));

    // Otra vez, ahora hasta el final.
    while (!onFocus('Borrar varias')) {
      await press(t, LogicalKeyboardKey.arrowUp);
    }
    await press(t, LogicalKeyboardKey.select);
    await press(t, LogicalKeyboardKey.select);
    await settle(t);
    await press(t, LogicalKeyboardKey.select); // A
    await press(t, LogicalKeyboardKey.arrowDown);
    await press(t, LogicalKeyboardKey.select); // B
    while (!onFocus('Borrar 2 grabaciones')) {
      await press(t, LogicalKeyboardKey.arrowUp);
    }
    await press(t, LogicalKeyboardKey.select);
    expect(find.text('¿Borrar 2 grabaciones?'), findsOneWidget);
    expect(find.text('Se liberan 5 MB.'), findsOneWidget);
    await t.tap(find.text('Borrar').last);
    await settle(t);
    await t.pumpAndSettle(const Duration(seconds: 1));
    expect(find.text('2 grabaciones borradas'), findsOneWidget);
    expect(File(a).existsSync() || File(b).existsSync(), isFalse);
    expect(File(c).existsSync() && File(d).existsSync(), isTrue);
    expect(onFocus('Canal C'), isTrue, reason: 'la vecina de las borradas');
    expect(find.byKey(const ValueKey('recordings:delete_picked')), findsNothing);
    await t.pump(const Duration(seconds: 8));
  });

  testWidgets('«Borrar las ya vistas»: solo esas, con confirmación', (t) async {
    final seen = rec('Canal_A', 23, card: const RecordingCard(seen: true));
    final seen2 = rec('Canal_B', 22, card: const RecordingCard(seen: true));
    final half = rec('Canal_C', 21,
        card: const RecordingCard(watched: Duration(minutes: 3)));
    await pump(t);
    await t.tap(find.text('Borrar varias'));
    await t.pumpAndSettle();
    await t.tap(find.text('Borrar las ya vistas (2)'));
    await t.pumpAndSettle();
    expect(find.text('¿Borrar 2 grabaciones?'), findsOneWidget);
    await t.tap(find.text('Borrar').last);
    await settle(t);
    await t.pumpAndSettle(const Duration(seconds: 1));
    expect(File(seen).existsSync() || File(seen2).existsSync(), isFalse);
    expect(File(half).existsSync(), isTrue);
    expect(File('$seen.json').existsSync(), isFalse, reason: 'ni su ficha');
    // Con una sola no hay «Borrar varias».
    expect(find.text('Borrar varias'), findsNothing);
    await t.pump(const Duration(seconds: 8));
  });

  testWidgets('borrar una: el foco pasa a la de al lado (la anterior si era '
      'la última)', (t) async {
    rec('Canal_A', 23);
    rec('Canal_B', 22);
    await pump(t);
    await press(t, LogicalKeyboardKey.arrowDown);
    expect(onFocus('Canal B'), isTrue);
    await press(t, LogicalKeyboardKey.select);
    await t.tap(find.text('Borrar'));
    await t.pumpAndSettle();
    await t.tap(find.text('Borrar').last);
    await settle(t);
    await t.pumpAndSettle(const Duration(seconds: 1));
    expect(find.text('Grabación borrada'), findsOneWidget);
    expect(onFocus('Canal A'), isTrue);
    await t.pump(const Duration(seconds: 8));
  });

  testWidgets('cambiar el nombre: en el teléfono sí, en la TV no se ofrece',
      (t) async {
    final path = rec('Canal_Uno', 21,
        card: const RecordingCard(channel: 'Canal Uno', program: 'Cine'));
    await pump(t);
    await t.tap(find.text('Cine'));
    await t.pumpAndSettle();
    expect(find.text('Cambiar nombre'), findsOneWidget);
    await t.tap(find.text('Cambiar nombre'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), 'La final');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    if (find.byType(TextField).evaluate().isNotEmpty) {
      await t.tap(find.text('Guardar'));
      await t.pumpAndSettle();
    }
    await settle(t);
    expect(RecordingCard.read(path)!.title, 'La final');
    expect(find.text('La final'), findsOneWidget);
    expect(find.textContaining('Canal Uno · '), findsOneWidget);

    final real = recordingsOnTv;
    addTearDown(() => recordingsOnTv = real);
    recordingsOnTv = () => true;
    await t.tap(find.text('La final'));
    await t.pumpAndSettle();
    expect(find.text('Ver'), findsOneWidget);
    expect(find.text('Cambiar nombre'), findsNothing);
  });

  testWidgets('los tamaños se dicen con los números y unidades del idioma',
      (t) async {
    AppLocalizations l(String code) => lookupAppLocalizations(Locale(code));
    const gb = 1024 * 1024 * 1024;
    expect(recordingSize(3 * gb ~/ 2, l('es')), '1,5 GB');
    expect(recordingSize(3 * gb ~/ 2, l('en')), '1.5 GB');
    expect(recordingSize(3 * gb ~/ 2, l('fr')), '1,5 Go');
    expect(recordingSize(3 * gb ~/ 2, l('ru')), '1,5 ГБ');
    expect(recordingSize(5 * 1024 * 1024, l('fr')), '5 Mo');
    expect(recordingRoughTime(const Duration(minutes: 134), l('es')), '2 h 10 min');
    expect(recordingRoughTime(const Duration(minutes: 45), l('es')), '45 min');
  });

  for (final (name, size, scale) in [
    ('TV 960×540, letra ×1,3', const Size(960, 540), 1.3),
    ('teléfono 360 dp, letra ×2', const Size(360, 760), 2.0),
  ]) {
    testWidgets('no se desborda ni se corta en los 10 idiomas ($name); en '
        'árabe va en espejo', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = size;
      addTearDown(t.view.reset);
      rec('La_1', 21,
          bytes: 3 * 1024 * 1024,
          card: const RecordingCard(
              channel: 'La 1 HD',
              program: 'Telediario segunda edición, con el tiempo',
              end: RecordingEnd.fileLimit,
              watched: Duration(minutes: 12)));
      rec('Canal_Dos', 20, card: const RecordingCard(seen: true));
      for (final locale in AppLocalizations.supportedLocales) {
        await t.pumpWidget(MaterialApp(
          key: ValueKey(locale),
          locale: locale,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: const RecordingsScreen(),
        ));
        await settle(t);
        expect(t.takeException(), isNull, reason: '$locale');
        final loc = lookupAppLocalizations(locale);
        expect(find.text(loc.ret_rec_manage), findsOneWidget,
            reason: '$locale');
        final row = find.byKey(ValueKey('recording:${file('La_1', 21)}'));
        expect(row, findsOneWidget);
        final r = t.getRect(row);
        expect(r.left >= 0 && r.right <= size.width, isTrue, reason: '$locale');
        if (locale.languageCode == 'ar') {
          // En espejo: el título a la derecha, el tamaño a la izquierda.
          final title = t.getCenter(find.descendant(
              of: row, matching: find.textContaining('Telediario')));
          final value = t.getCenter(find.descendant(
              of: row, matching: find.text(recordingSize(3 * 1024 * 1024, loc))));
          expect(title.dx, greaterThan(value.dx));
        }
        // Eligiendo varias tampoco.
        await t.tap(find.text(loc.ret_rec_manage));
        await t.pumpAndSettle();
        await t.tap(find.text(loc.ret_rec_pick));
        await settle(t);
        await t.tap(row);
        await t.pumpAndSettle();
        expect(find.text(loc.ret_rec_delete_n(1)), findsOneWidget,
            reason: '$locale');
        expect(t.takeException(), isNull, reason: '$locale eligiendo');
      }
    });
  }

  testWidgets('fila «Grabando ahora»: arriba, con el foco, con lo que lleva; '
      'OK pregunta; «Parar» la cierra y pasa a la lista', (t) async {
    rec('Canal_Dos', 20, card: const RecordingCard(end: RecordingEnd.stopped));
    final path = file('La_1', 21);
    File(path).writeAsBytesSync(List.filled(188 * 6000, 0x47));
    final begun = DateTime(2027, 1, 1, 21);
    var now = begun.add(const Duration(minutes: 12, seconds: 3));
    final realClock = dvr.clock, realStop = dvr.relayStop, realBusy = dvr.relayBusy;
    final stopped = <String>[];
    dvr
      ..clock = (() => now)
      ..relayStop = (u) async {
        stopped.add(u);
        return 188 * 6000;
      }
      ..relayBusy = (_) => false;
    addTearDown(() async {
      if (dvr.isRecording) await dvr.stop(null);
      dvr
        ..clock = realClock
        ..relayStop = realStop
        ..relayBusy = realBusy;
    });
    dvr.debugRecording(path, channel: 'La 1 HD', begun: begun);
    await pump(t);

    final row = find.byKey(const ValueKey('recordings:now'));
    expect(row, findsOneWidget);
    expect(find.descendant(of: row, matching: find.text('La 1 HD')),
        findsOneWidget);
    expect(find.descendant(of: row, matching: find.text('Grabando ahora · 12:03')),
        findsOneWidget);
    expect(onFocus('La 1 HD'), isTrue, reason: 'el foco empieza en ella');
    // Va por encima de las ya grabadas.
    expect(t.getTopLeft(row).dy, lessThan(t.getTopLeft(find.text('Canal Dos')).dy));
    // El segundero.
    now = now.add(const Duration(seconds: 5));
    await t.pump(const Duration(seconds: 1));
    expect(find.text('Grabando ahora · 12:08'), findsOneWidget);

    // OK: pregunta. «Seguir grabando» no toca nada.
    await press(t, LogicalKeyboardKey.select);
    expect(find.text('¿Parar la grabación de La 1 HD?'), findsOneWidget);
    expect(onFocus('Parar'), isTrue);
    await t.tap(find.text('Seguir grabando'));
    await t.pumpAndSettle();
    expect(dvr.isRecording, isTrue);
    expect(stopped, isEmpty);

    // OK, OK: parada, a dos pulsaciones.
    await press(t, LogicalKeyboardKey.select);
    await t.sendKeyEvent(LogicalKeyboardKey.select);
    await settle(t);
    expect(stopped, hasLength(1));
    expect(dvr.isRecording, isFalse);
    expect(row, findsNothing);
    expect(find.textContaining('Grabación guardada'), findsOneWidget);
    // Ya es una grabación más de la lista.
    expect(find.byKey(ValueKey('recording:$path')), findsOneWidget);
    await t.pump(const Duration(seconds: 12));
  });

  testWidgets('grabando la primera: no dice «aún no hay grabaciones»',
      (t) async {
    final path = file('La_1', 21);
    File(path).writeAsBytesSync(List.filled(188 * 100, 0x47));
    final realStop = dvr.relayStop, realBusy = dvr.relayBusy;
    dvr
      ..relayStop = ((_) async => 18800)
      ..relayBusy = (_) => false;
    addTearDown(() async {
      if (dvr.isRecording) await dvr.stop(null);
      dvr
        ..relayStop = realStop
        ..relayBusy = realBusy;
    });
    dvr.debugRecording(path, channel: 'La 1 HD');
    await pump(t);
    expect(find.byKey(const ValueKey('recordings:now')), findsOneWidget);
    expect(find.byKey(const ValueKey('recordings:go_live')), findsNothing);
  });

  testWidgets('grabación protegida: sin PIN no dice ni canal ni programa; '
      'para verla pide el PIN, y sin él no se abre', (t) async {
    RecordingCard.privateDir = '${dir.path}/.fichas';
    final path = rec('Grabacion', 21,
        card: const RecordingCard(
            channel: 'Canal Secreto',
            program: 'Programa Privado',
            locked: true,
            end: RecordingEnd.stopped));
    final realAsk = RecordingsScreen.askPin;
    var asked = 0;
    RecordingsScreen.askPin = (_) async {
      asked++;
      return false;
    };
    addTearDown(() => RecordingsScreen.askPin = realAsk);
    await pump(t);
    expect(find.text('Grabación protegida'), findsOneWidget);
    expect(find.textContaining('Secreto'), findsNothing);
    expect(find.textContaining('Privado'), findsNothing);
    // OK: el menú tampoco dice qué es.
    await t.tap(find.byKey(ValueKey('recording:$path')));
    await t.pumpAndSettle();
    expect(find.textContaining('Secreto'), findsNothing);
    // «Ver» pide el PIN; sin él no se abre nada.
    await t.tap(find.text('Ver'));
    await settle(t);
    expect(asked, 1);
    expect(find.byType(PlayerWidget), findsNothing);
    expect(find.textContaining('Secreto'), findsNothing);
  });

  testWidgets('vacía: dice cómo grabar', (t) async {
    await pump(t);
    expect(find.text('Aún no hay grabaciones. Abre un canal y pulsa «Grabar».'),
        findsOneWidget);
    // Con un botón para ir a por una.
    expect(find.text('Ir a TV en vivo'), findsOneWidget);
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
    recordingPlayer = (item, startMs) {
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
    recordingPlayer = (item, startMs) {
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
