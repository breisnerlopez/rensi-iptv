import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/input/input.dart';
import 'package:rensi_iptv/input/remote_key_capture.dart';
import 'package:rensi_iptv/input/remote_toast.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/services/app_navigator.dart';
import 'package:rensi_iptv/utils/app_themes.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Tecla de Android tal como la entrega el motor de Flutter: con su tecla lógica
/// si la conoce y, si no, en el «plano Android» con el código dentro.
class RemoteButton {
  RemoteButton(this.code, {this.scan = 0});
  RemoteButton.of(RemoteKey key) : this(key.code!);

  final int code;
  final int scan;

  late final LogicalKeyboardKey logical = kAndroidToLogicalKey[code] ??
      LogicalKeyboardKey(0x1100000000 | code);
  late final PhysicalKeyboardKey physical = kAndroidToPhysicalKey[scan] ??
      PhysicalKeyboardKey(0x1100000000 | (scan == 0 ? code : scan));

  /// Por el mismo camino que un evento real. Devuelve si alguien lo consumió
  /// (con false, Android seguiría con su comportamiento propio).
  bool _send(KeyEvent e) {
    HardwareKeyboard.instance.handleKeyEvent(e);
    // ignore: deprecated_member_use
    return ServicesBinding.instance.keyEventManager.keyMessageHandler!(
        // ignore: deprecated_member_use
        KeyMessage([e], null));
  }

  bool down() => _send(KeyDownEvent(
      physicalKey: physical, logicalKey: logical, timeStamp: Duration.zero));
  bool repeat() => _send(KeyRepeatEvent(
      physicalKey: physical, logicalKey: logical, timeStamp: Duration.zero));
  bool up() => _send(KeyUpEvent(
      physicalKey: physical, logicalKey: logical, timeStamp: Duration.zero));
}

extension RemoteTester on WidgetTester {
  Future<void> tapKey(RemoteKey key) => pressButton(RemoteButton.of(key));

  Future<void> pressButton(RemoteButton b) async {
    b.down();
    await pump(const Duration(milliseconds: 40));
    b.up();
    await pump();
    await pump(const Duration(milliseconds: 350));
  }

  Future<void> hold(RemoteKey key,
      [Duration time = const Duration(milliseconds: 600)]) async {
    final b = RemoteButton.of(key)..down();
    await pump(time);
    b.up();
    await pump();
    await pump(const Duration(milliseconds: 350));
  }

  /// Baja hasta que [finder] tiene el foco.
  Future<void> focusDownTo(Finder finder, {int max = 80}) async {
    for (var i = 0; i < max; i++) {
      if (finder.evaluate().isNotEmpty && hasFocus(finder)) return;
      await tapKey(RemoteKeys.down);
    }
    fail('ABAJO no llega a $finder');
  }

  bool hasFocus(Finder finder) {
    final at = FocusManager.instance.primaryFocus?.context;
    if (at == null) return false;
    final target = element(finder);
    var found = at == target;
    at.visitAncestorElements((e) {
      found = found || e == target;
      return !found;
    });
    // O dentro del control enfocado: el rótulo de un botón.
    target.visitAncestorElements((e) {
      found = found || e == at;
      return !found;
    });
    return found;
  }

  void useSurface(Size logical, double dpr) {
    view.physicalSize = logical * dpr;
    view.devicePixelRatio = dpr;
    addTearDown(view.reset);
  }

  void useTv() => useSurface(const Size(960, 540), 2);
  void usePhone() => useSurface(const Size(390, 844), 3);
}

const rawKeysChannel = RemoteKeyPlatform.channel;

/// Preferencias limpias y, con [model], un lado nativo que responde.
Future<List<String>> setUpRemote({
  Map<String, Object> prefs = const {},
  String? model,
}) async {
  SharedPreferences.setMockInitialValues(prefs);
  final log = <String>[];
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(
    rawKeysChannel,
    // Sin lado nativo se responde null y no se deja sin simular: la respuesta
    // real llegaría fuera del reloj falso y el test esperaría para siempre.
    model == null
        ? (_) async => null
        : (call) async => switch (call.method) {
              'deviceInfo' => {
                  'model': model,
                  'remotes': ['RC-Prueba'],
                  'declared': [4, 19, 172],
                },
              'setActive' => true,
              'log' => () {
                  log.add('${call.arguments}');
                  return null;
                }(),
              _ => null,
            },
  );
  addTearDown(() => messenger.setMockMethodCallHandler(rawKeysChannel, null));
  addTearDown(RemoteToast.hide);
  await RemoteBindingsStore.instance.reload();
  return log;
}

/// La aplicación con el mismo tema de TV que `main.dart`.
Widget remoteApp(Widget home, {String locale = 'es'}) => MaterialApp(
      navigatorKey: appNavigatorKey,
      locale: Locale(locale),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: AppThemes.themeFor(Brightness.dark),
      builder: (context, child) => Theme(
        data: AppThemes.applyTvOverrides(Theme.of(context)),
        child: child!,
      ),
      home: home,
    );
