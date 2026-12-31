import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/widgets/tv/tv_overlay_actions.dart';

void main() {
  testWidgets('quita el foco al reproductor, se maneja con D-pad y lo devuelve',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux; // isDesktopOrTV
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final player = FocusNode(debugLabel: 'player');
    addTearDown(player.dispose);
    final pressed = <String>[];
    Widget app(bool overlay) => MaterialApp(
          home: Stack(children: [
            Focus(focusNode: player, autofocus: true, child: const SizedBox()),
            if (overlay)
              Center(
                child: TvOverlayActions(
                  returnFocusTo: player,
                  primary: (node) => FilledButton(
                      focusNode: node,
                      onPressed: () => pressed.add('retry'),
                      child: const Text('retry')),
                  secondary: TextButton(
                      onPressed: () => pressed.add('play'),
                      child: const Text('play')),
                ),
              ),
          ]),
        );
    await tester.pumpWidget(app(false));
    await tester.pump();
    expect(player.hasPrimaryFocus, isTrue);

    await tester.pumpWidget(app(true));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(pressed, ['retry', 'play']);

    await tester.pumpWidget(app(false));
    await tester.pumpAndSettle();
    expect(player.hasPrimaryFocus, isTrue);
    debugDefaultTargetPlatformOverride = null;
  });
}
