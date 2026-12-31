import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/repositories/prefs/ajustes_prefs.dart';
import 'package:rensi_iptv/services/app_lock.dart';
import 'package:rensi_iptv/services/app_navigator.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/parental_service.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';
import 'package:rensi_iptv/widgets/parental_pin_dialog.dart';
import 'package:rensi_iptv/widgets/tv/tv_pin_pad.dart';

/// Los dos ajustes que afectan a la app ENTERA: los márgenes de pantalla en TV
/// y el PIN al abrir Rensi. Va una vez, en `MaterialApp.builder`, alrededor de
/// todo:
///
/// ```dart
/// builder: (context, child) => SettingsAppFrame(child: …),
/// ```
///
/// Mientras no esté puesto, Ajustes no ofrece esas dos filas ([isMounted]).
class SettingsAppFrame extends StatefulWidget {
  const SettingsAppFrame({super.key, required this.child});

  final Widget child;

  static int _mounted = 0;
  static bool get isMounted => _mounted > 0;

  /// Margen vigente, en % de cada lado. Se puede mover en vivo; quien lo cambia
  /// lo guarda.
  static final ValueNotifier<double> overscan = ValueNotifier(0);

  /// Relee el margen guardado (al arrancar y tras restaurar una copia).
  static Future<void> reload() async =>
      overscan.value = await tvOverscan.read();

  @override
  State<SettingsAppFrame> createState() => _SettingsAppFrameState();
}

class _SettingsAppFrameState extends State<SettingsAppFrame>
    with WidgetsBindingObserver {
  /// Null mientras no se sabe: no se enseña nada que quizá esté protegido.
  bool? _locked;

  /// La app ya se montó alguna vez; a partir de ahí nunca se desmonta.
  bool _started = false;

  /// Dónde estaba el foco al bloquear.
  FocusNode? _before;

  /// La ruta de debajo, que ATRÁS no debe cerrar mientras no se ve.
  (ModalRoute<Object?>, _LeaveApp)? _held;

  @override
  void initState() {
    super.initState();
    SettingsAppFrame._mounted++;
    WidgetsBinding.instance.addObserver(this);
    SettingsAppFrame.reload();
    AppLock.attach(_check);
    AppLock.set(true); // hasta saber si lo está
    unawaited(AppLock.check());
  }

  @override
  void dispose() {
    SettingsAppFrame._mounted--;
    _release();
    AppLock.detach();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(AppLock.check());
  }

  Future<void> _check() async {
    var locked = false;
    try {
      locked = await ParentalService.instance.asksFor(ParentalScope.app);
    } catch (_) {
      // Sin almacenamiento seguro no hay PIN con el que comparar.
    }
    if (!mounted) return;
    if (locked == _locked) {
      // La pantalla de debajo pudo cambiar (el teléfono paró el envío).
      if (locked) {
        _release();
        _hold();
      }
      return;
    }
    if (!locked) return _open();
    _before = FocusManager.instance.primaryFocus;
    setState(() => _locked = true);
    AppLock.set(true);
    // Lo que se estuviera viendo no puede seguir sonando debajo.
    EventBus().emit('player_pause', true);
    _hold();
  }

  void _hold() {
    if (_held != null) return;
    Route<Object?>? top;
    appNavigatorKey.currentState?.popUntil((route) {
      top = route;
      return true;
    });
    if (top case final ModalRoute<Object?> route) {
      final entry = _LeaveApp();
      route.registerPopEntry(entry);
      _held = (route, entry);
    }
  }

  void _release() {
    if (_held case (final route, final entry)) {
      route.unregisterPopEntry(entry);
      entry.canPopNotifier.dispose();
    }
    _held = null;
  }

  void _open() {
    _release();
    setState(() {
      _locked = false;
      _started = true;
    });
    // Después de que la app vuelva a verse: lo que esperaba abre pantallas.
    WidgetsBinding.instance.addPostFrameCallback((_) => AppLock.set(false));
    final before = _before;
    _before = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (before?.context != null) before!.requestFocus();
    });
  }

  @override
  Widget build(BuildContext context) {
    final locked = _locked ?? true;
    final app = Stack(
      fit: StackFit.expand,
      children: [
        // Tras arrancar sigue montada debajo, para volver a donde estaba.
        if (_started)
          ExcludeFocus(
            excluding: locked,
            child: Offstage(offstage: locked, child: widget.child),
          )
        else
          ColoredBox(color: RensiColors.of(context).bg),
        if (_locked ?? false) ParentalLockScreen(onUnlocked: _open),
      ],
    );
    if (!ResponsiveHelper.isTenFoot(context)) return app;
    return ValueListenableBuilder<double>(
      valueListenable: SettingsAppFrame.overscan,
      child: app,
      builder: (context, percent, child) {
        final media = MediaQuery.of(context);
        final inset = EdgeInsets.symmetric(
          horizontal: media.size.width * percent / 100,
          vertical: media.size.height * percent / 100,
        );
        // Lo de dentro cree que la pantalla es más pequeña: paneles, foco y
        // rejillas se calculan con ese tamaño.
        return ColoredBox(
          color: RensiColors.dark().bg,
          child: Padding(
            padding: inset,
            child: MediaQuery(
              data: media.copyWith(size: inset.deflateSize(media.size)),
              child: child!,
            ),
          ),
        );
      },
    );
  }
}

/// ATRÁS bajo el bloqueo: se sale de la app, no de la pantalla que hay debajo.
class _LeaveApp extends PopEntry<Object?> {
  @override
  final ValueNotifier<bool> canPopNotifier = ValueNotifier(false);

  @override
  void onPopInvokedWithResult(bool didPop, Object? result) {
    if (!didPop) leaveLockedApp();
  }
}

/// Se marcha sin dar el PIN.
void leaveLockedApp() {
  AppLock.abandon();
  // Un PIN a medio comprobar ya no abre.
  ParentalService.instance.relock();
  unawaited(SystemNavigator.pop());
}

/// PIN a pantalla completa. No usa diálogos: se pinta por encima del navegador.
class ParentalLockScreen extends StatefulWidget {
  const ParentalLockScreen({super.key, required this.onUnlocked});

  final VoidCallback onUnlocked;

  @override
  State<ParentalLockScreen> createState() => _ParentalLockScreenState();
}

class _ParentalLockScreenState extends State<ParentalLockScreen>
    with ParentalPinEntry {
  String _value = '';

  @override
  void onPinAccepted() => widget.onUnlocked();

  Future<void> _submit() async {
    if (_value.isEmpty) return;
    if (!await submitPin(_value) && mounted) setState(() => _value = '');
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    return RensiTextScale(
      child: Builder(builder: (context) {
        final c = RensiColors.of(context);
        final t = RensiType.of(context);
        final error = pinError(loc);
        return Material(
          color: c.bg,
          child: FocusScope(
            autofocus: true,
            // Como tecla, para que el sistema no la reparta además a la
            // pantalla de debajo.
            onKeyEvent: (_, event) {
              if (event.logicalKey != LogicalKeyboardKey.goBack &&
                  event.logicalKey != LogicalKeyboardKey.escape) {
                return KeyEventResult.ignored;
              }
              if (event is KeyDownEvent) leaveLockedApp();
              return KeyEventResult.handled;
            },
            child: FocusTraversalGroup(
              policy: RensiTraversalPolicy(),
              child: Center(
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(RensiIcons.lock, size: 32, color: c.accentText),
                      const SizedBox(height: RensiSpace.s2),
                      Text(loc.aju_app_locked,
                          textAlign: TextAlign.center, style: t.title),
                      const SizedBox(height: RensiSpace.s2),
                      Semantics(
                        liveRegion: true,
                        child: Text(
                          error ?? pinPrompt(loc),
                          style: t.body.copyWith(
                              color: error == null ? c.text2 : c.errorText),
                        ),
                      ),
                      const SizedBox(height: RensiSpace.s2),
                      PinProgress(visible: pinChecking),
                      const SizedBox(height: RensiSpace.s1),
                      TvPinPad(
                        value: _value,
                        onChanged: (v) {
                          if (pinBusy) return;
                          setState(() {
                            clearPinError();
                            _value = v;
                          });
                        },
                        onSubmit: _submit,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      }),
    );
  }
}
