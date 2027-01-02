import 'dart:async';

import 'package:rensi_iptv/utils/credential_scrubber.dart';

class PlayerErrorHandler {
  Timer? _errorTimer;
  int _retryCount = 0;
  static const int _maxRetryCount = 5;
  static const int _baseDelayMs = 1000; // 1 saniye başlangıç

  /// Advisory (non-fatal) mpv error substrings. mpv reports some conditions on
  /// the same error stream as genuine failures even though playback is fine —
  /// most notably a seek it cannot honour on a live stream ("Cannot seek …
  /// force it with '--force-seekable=yes'"). These are hints, not failures, and
  /// must NEVER trigger a reopen loop or the fatal error screen. Matched
  /// case-insensitively.
  static const List<String> _nonFatalSubstrings = <String>[
    'force-seekable',
    'cannot seek',
  ];

  /// Whether [error] is an advisory hint that should be ignored rather than
  /// retried or surfaced as a fatal error.
  static bool isNonFatal(String error) {
    final lower = error.toLowerCase();
    return _nonFatalSubstrings.any(lower.contains);
  }

  /// mpv no pudo descodificar un trozo de audio o de vídeo. Suelto no es un
  /// fallo: sigue con el siguiente.
  static bool isDecodeGlitch(String error) {
    final lower = error.toLowerCase();
    return lower.contains('error decoding audio') ||
        lower.contains('error decoding video') ||
        lower.contains('error while decoding frame');
  }

  /// Sin tope de reintentos.
  static const int unlimited = 1 << 30;

  /// Reintentos hechos desde el último [reset].
  int get retries => _retryCount;

  /// Lo que falta como poco para el próximo intento.
  Duration get nextDelay => Duration(
      milliseconds: (_baseDelayMs * (1 << _retryCount)).clamp(1000, 30000));

  /// [retry]: se reintenta aunque no sea «Failed to open», con la misma espera y
  /// el mismo tope. [after]: la espera, si no es la de siempre.
  void handleError(String error, Function() onRetry, Function(String) showSnackBar,
      {bool isLive = false,
      bool retry = false,
      int? maxRetries,
      Duration? after}) {
    // Advisory hint (e.g. force-seekable) on a LIVE stream: clean no-op. Return
    // BEFORE cancelling any pending retry so a genuine in-flight "Failed to
    // open" backoff is preserved, and without reopening or setting hasError.
    // Scoped to live ONLY: on VOD/series a "cannot seek" can be a real
    // resume-seek failure that must still surface, not be silently swallowed.
    if (isLive && isNonFatal(error)) return;

    _errorTimer?.cancel();

    // Exponential backoff (1s, 2s, 4s, 8s, 16s)
    final delay = after ?? nextDelay;

    if ((retry || error.contains('Failed to open')) &&
        _retryCount < (maxRetries ?? _maxRetryCount)) {
      _errorTimer = Timer(delay, () {
        _retryCount++;
        onRetry();
      });
    } else {
      // libmpv reports the failing URL verbatim ("Failed to open http://…"),
      // which for Xtream contains the account. Scrub at this boundary so every
      // present and future caller is covered.
      showSnackBar(scrubCredentials(error));
    }
  }

  /// Hay un reintento en espera.
  bool get hasPending => _errorTimer?.isActive ?? false;

  /// Anula el reintento en espera, sin perder la cuenta. Verdadero si lo había.
  bool cancelPending() {
    final waiting = hasPending;
    _errorTimer?.cancel();
    return waiting;
  }

  void reset() {
    _errorTimer?.cancel();
    _retryCount = 0;
  }
}