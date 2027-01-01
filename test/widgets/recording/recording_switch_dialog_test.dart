// «Estás grabando {canal}.»: lo que se ofrece, dónde empieza el foco y qué
// hace ATRÁS. En los 10 idiomas, sin desbordar.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/services/dvr/recording_switch.dart';
import 'package:rensi_iptv/widgets/recording/recording_switch_dialog.dart';

void main() {
  Future<Future<RecordingSwitchChoice>> open(WidgetTester t,
      RecordingSwitchPlan plan,
      {String locale = 'es', Size size = const Size(960, 540)}) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    late BuildContext ctx;
    await t.pumpWidget(MaterialApp(
      locale: Locale(locale),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Builder(builder: (c) {
        ctx = c;
        return const Scaffold();
      }),
    ));
    final answer = askRecordingSwitch(ctx, channel: 'La 1 HD', plan: plan);
    await t.pumpAndSettle();
    return answer;
  }

  bool focused(String text) {
    final focus = FocusManager.instance.primaryFocus?.context;
    if (focus == null) return false;
    return find
        .descendant(of: find.byWidget(focus.widget), matching: find.text(text))
        .evaluate()
        .isNotEmpty;
  }

  Future<void> key(WidgetTester t, LogicalKeyboardKey k) async {
    await t.sendKeyEvent(k);
    await t.pumpAndSettle();
  }

  testWidgets('con sitio en la cuenta: tres opciones, foco en «Parar y '
      'cambiar», y OK lo elige', (t) async {
    final answer =
        await open(t, const RecordingSwitchPlan(max: 3, needed: 2));
    expect(find.text('Estás grabando La 1 HD.'), findsOneWidget);
    expect(find.text('Parar y cambiar'), findsOneWidget);
    expect(find.text('Seguir grabando (usa 2 de tus 3 conexiones)'),
        findsOneWidget);
    expect(find.text('Quedarme aquí'), findsOneWidget);
    expect(focused('Parar y cambiar'), isTrue);
    await key(t, LogicalKeyboardKey.select);
    expect(await answer, RecordingSwitchChoice.stop);
  });

  testWidgets('«Seguir grabando» se alcanza con el mando y se elige',
      (t) async {
    final answer =
        await open(t, const RecordingSwitchPlan(max: 3, needed: 2));
    for (var i = 0; i < 4 && !focused('Seguir grabando (usa 2 de tus 3 conexiones)'); i++) {
      await key(t, i.isEven ? LogicalKeyboardKey.arrowDown : LogicalKeyboardKey.arrowRight);
    }
    expect(focused('Seguir grabando (usa 2 de tus 3 conexiones)'), isTrue);
    await key(t, LogicalKeyboardKey.select);
    expect(await answer, RecordingSwitchChoice.keep);
  });

  testWidgets('ATRÁS es quedarse: ni para ni cambia', (t) async {
    final answer =
        await open(t, const RecordingSwitchPlan(max: 3, needed: 2));
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(await answer, RecordingSwitchChoice.stay);
  });

  testWidgets('sin dato de conexiones: se pregunta igual, sin ofrecer seguir, '
      'y se dice por qué', (t) async {
    final answer =
        await open(t, const RecordingSwitchPlan(max: null, needed: 2));
    expect(find.textContaining('Seguir grabando'), findsNothing);
    expect(
        find.text('Tu lista no dice cuántas conexiones tienes: para cambiar '
            'hay que parar la grabación.'),
        findsOneWidget);
    expect(focused('Parar y cambiar'), isTrue);
    await t.tap(find.text('Quedarme aquí'));
    await t.pumpAndSettle();
    expect(await answer, RecordingSwitchChoice.stay);
  });

  testWidgets('sin conexión libre (1 de 1, o descargas): tampoco se ofrece',
      (t) async {
    await open(t, const RecordingSwitchPlan(max: 1, needed: 2));
    expect(find.textContaining('Seguir grabando'), findsNothing);
    expect(
        find.text('No queda ninguna conexión libre en tu cuenta (máximo: 1): '
            'para cambiar hay que parar la grabación.'),
        findsOneWidget);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
  });

  for (final locale in AppLocalizations.supportedLocales) {
    for (final (name, size) in const [
      ('tv', Size(960, 540)),
      ('teléfono', Size(360, 640)),
    ]) {
      testWidgets('no desborda en ${locale.languageCode} ($name), con un '
          'nombre de canal largo', (t) async {
        t.view.physicalSize = size;
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        late BuildContext ctx;
        await t.pumpWidget(MaterialApp(
          locale: locale,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(builder: (c) {
            ctx = c;
            return const Scaffold();
          }),
        ));
        for (final plan in const [
          RecordingSwitchPlan(max: 3, needed: 2),
          RecordingSwitchPlan(max: null, needed: 2),
          RecordingSwitchPlan(max: 1, needed: 2),
        ]) {
          final answer = askRecordingSwitch(ctx,
              channel: 'Canal de Deportes Internacional 24 Horas FHD',
              plan: plan);
          await t.pumpAndSettle();
          expect(t.takeException(), isNull);
          await t.binding.handlePopRoute();
          await t.pumpAndSettle();
          expect(await answer, RecordingSwitchChoice.stay);
        }
      });
    }
  }
}
