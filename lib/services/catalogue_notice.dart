import 'package:flutter/material.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/services/app_navigator.dart';

/// Tells the user, wherever they are, about something odd in a synchronisation.
abstract final class CatalogueNotice {
  static DateTime? _last;

  /// The provider sent an empty catalogue and the stored one was kept. Said
  /// once per synchronisation, which asks for several lists.
  static void emptyAnswerIgnored() {
    // A message must never be what makes a synchronisation fail.
    try {
      _show();
    } catch (e) {
      debugPrint('[CatalogueNotice] ${e.runtimeType}');
    }
  }

  static void _show() {
    final context = appNavigatorKey.currentContext;
    if (context == null) return;
    final now = DateTime.now();
    final last = _last;
    if (last != null && now.difference(last) < const Duration(minutes: 1)) {
      return;
    }
    final text = AppLocalizations.of(context)?.dat_empty_catalogue_kept;
    if (text == null) return;
    _last = now;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(text), duration: const Duration(seconds: 8)),
    );
  }

  @visibleForTesting
  static void reset() => _last = null;
}
