// La tarjeta compacta del código de emparejar es una pregunta de esta
// pantalla: mientras se ve, lo que maneja la TV desde fuera contesta «busy».
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/services/commands/app_commands.dart';
import 'package:rensi_iptv/services/commands/tv_only_prompts.dart';
import 'package:rensi_iptv/utils/app_themes.dart';
import 'package:rensi_iptv/widgets/cast/cast_tv_overlays.dart';

void main() {
  setUp(TvOnlyPrompts.reset);
  tearDown(TvOnlyPrompts.reset);

  testWidgets('con la tarjeta visible, nav.key contesta busy; al retirarla, no',
      (t) async {
    final nav = GlobalKey<NavigatorState>();
    await t.pumpWidget(MaterialApp(
      navigatorKey: nav,
      theme: AppThemes.darkTheme,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: const Scaffold(body: Text('fondo')),
    ));
    final commands = AppCommands()
      ..register(AppCommand(
          name: 'nav.key',
          roles: CommandRoles.members,
          yieldsToPrompts: true,
          run: (_, __) => const CommandResult.ok()));
    const who = CommandContext(role: CommandRole.device);
    final pin = CastPinPresenter();

    expect(TvOnlyPrompts.active, isFalse);
    pin.show(nav.currentState!, '123456', compact: true, onClosed: () {});
    await t.pump();
    expect(
        find.byWidgetPredicate((w) => '${w.runtimeType}' == '_PinCard'),
        findsOneWidget);
    expect(TvOnlyPrompts.active, isTrue);
    expect((await commands.dispatch(who, 'nav.key')).error, CommandError.busy);

    pin.hide();
    await t.pump();
    expect(TvOnlyPrompts.active, isFalse);
    expect((await commands.dispatch(who, 'nav.key')).ok, isTrue);
    // Retirarla dos veces no deja nada abierto ni falla.
    pin.hide();
    expect(TvOnlyPrompts.active, isFalse);
  });
}
