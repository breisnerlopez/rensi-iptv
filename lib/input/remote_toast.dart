import 'dart:async';

import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/services/app_navigator.dart';
import 'package:rensi_iptv/utils/app_themes.dart';

/// Aviso breve que confirma lo que hizo una tecla. Va en el Overlay raíz y no en
/// un SnackBar: sobre el vídeo a pantalla completa no siempre hay Scaffold.
abstract final class RemoteToast {
  static OverlayEntry? _entry;
  static Timer? _timer;

  static void show(String Function(BuildContext) text) {
    final overlay = appNavigatorKey.currentState?.overlay;
    if (overlay == null || !overlay.mounted) return;
    hide();
    final entry = OverlayEntry(
      builder: (context) => Positioned(
        left: 48,
        right: 48,
        bottom: 40,
        child: IgnorePointer(
          child: Center(
            child: Semantics(
              liveRegion: true,
              // Sobre el vídeo la superficie es oscura también en el tema claro.
              child: RensiDarkScope(child: Builder(builder: (context) {
                final colors = RensiColors.of(context);
                return DecoratedBox(
                  decoration: BoxDecoration(
                    color: colors.overVideo,
                    borderRadius: RensiRadius.controlAll,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 20, vertical: 12),
                    child: Text(
                      text(context),
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                            color: colors.text,
                            fontSize: AppThemes.bodySize,
                          ),
                    ),
                  ),
                );
              })),
            ),
          ),
        ),
      ),
    );
    _entry = entry;
    overlay.insert(entry);
    _timer = Timer(const Duration(milliseconds: 2500), hide);
  }

  static void hide() {
    _timer?.cancel();
    _timer = null;
    _entry?.remove();
    _entry?.dispose();
    _entry = null;
  }
}
