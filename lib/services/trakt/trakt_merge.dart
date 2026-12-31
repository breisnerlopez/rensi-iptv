import 'package:flutter/foundation.dart';

import 'trakt_models.dart';

/// Estado de un título en este aparato.
@immutable
class TraktLocalState {
  const TraktLocalState({
    required this.position,
    required this.total,
    required this.at,
  });
  final Duration position;
  final Duration total;
  final DateTime at;

  double get fraction => total.inMilliseconds <= 0
      ? 0
      : (position.inMilliseconds / total.inMilliseconds).clamp(0.0, 1.0);

  bool get watched => fraction >= kTraktWatchedFraction;

  /// Mismo umbral que «Continuar viendo»: 30 s o el 2 %. Por debajo es un
  /// título abierto sin querer y no debe pisar nada.
  bool get started => position.inSeconds >= 30 || fraction > 0.02;
}

/// Estado del mismo título en Trakt.
@immutable
class TraktRemoteState {
  const TraktRemoteState({this.watchedAt, this.progress, this.pausedAt});
  final DateTime? watchedAt;

  /// 0–1.
  final double? progress;
  final DateTime? pausedAt;

  /// Hay una reanudación posterior a la última vez que se vio entero.
  bool get resumable {
    final p = progress, at = pausedAt, w = watchedAt;
    return p != null &&
        at != null &&
        // Como en el historial: menos es haberlo abierto sin querer.
        p > 0.02 &&
        p < kTraktWatchedFraction &&
        (w == null || at.isAfter(w));
  }
}

enum TraktMergeAction {
  none,

  /// Escribir en el historial local.
  applyWatched,
  applyPosition,

  /// Falta en Trakt.
  uploadWatched,
  uploadPosition,
}

/// Regla de fusión: los vistos son la UNIÓN (ninguno se pierde) y la posición
/// es la más reciente por fecha; con la misma fecha, la más avanzada.
///
/// [reconciled]: este aparato y Trakt ya coincidieron alguna vez en el título.
/// Trakt fecha las pausas al recibirlas, así que en el primer cruce una
/// posición «de hoy» puede ser de hace semanas: si es menor que la de aquí, se
/// deja cada una como está y no se pierde nada.
TraktMergeAction mergeTraktTitle(
  TraktLocalState? local,
  TraktRemoteState remote, {
  bool reconciled = true,
}) {
  const none = TraktMergeAction.none;
  final watchedAt = remote.watchedAt;

  if (local == null || (!local.started && !local.watched)) {
    if (remote.resumable) return TraktMergeAction.applyPosition;
    return watchedAt == null ? none : TraktMergeAction.applyWatched;
  }

  if (local.watched) {
    if (watchedAt == null) return TraktMergeAction.uploadWatched;
    // Lo está volviendo a ver en otro aparato; el visto ya consta en Trakt.
    return remote.resumable && _after(remote.pausedAt!, local.at)
        ? TraktMergeAction.applyPosition
        : none;
  }

  if (remote.resumable) {
    // Menos de un 1 % de diferencia es la misma posición: reescribirla solo
    // cambiaría fechas y reordenaría «Continuar viendo».
    if ((remote.progress! - local.fraction).abs() < 0.01) return none;
    if (_after(remote.pausedAt!, local.at)) {
      return reconciled || remote.progress! > local.fraction
          ? TraktMergeAction.applyPosition
          : none;
    }
    if (_after(local.at, remote.pausedAt!)) {
      return TraktMergeAction.uploadPosition;
    }
    return remote.progress! > local.fraction
        ? TraktMergeAction.applyPosition
        : TraktMergeAction.uploadPosition;
  }

  if (watchedAt != null && !_after(local.at, watchedAt)) {
    return TraktMergeAction.applyWatched;
  }
  return TraktMergeAction.uploadPosition;
}

/// Trakt redondea las fechas al minuto: menos de un minuto es «a la vez».
bool _after(DateTime a, DateTime b) =>
    a.difference(b) >= const Duration(minutes: 1);

/// Resultado de cruzar dos listas de seguimiento con la última copia común.
class TraktWishMerge {
  const TraktWishMerge({
    required this.addLocal,
    required this.removeLocal,
    required this.addRemote,
    required this.removeRemote,
  });
  final Set<String> addLocal, removeLocal, addRemote, removeRemote;
}

/// Fusión a tres bandas de «Deseos» y la lista de seguimiento de Trakt.
///
/// Un vaciado repentino (reinstalación, copia antigua, respuesta incompleta)
/// no es una orden de borrar: si desaparece más de la mitad de la lista y son
/// más de cinco títulos, se trata como si nunca hubiera habido copia común.
TraktWishMerge mergeTraktWishlist({
  required Set<String> base,
  required Set<String> local,
  required Set<String> remote,
}) {
  bool wiped(Set<String> gone) =>
      gone.length > 5 && gone.length * 2 > base.length;
  final goneLocal = base.difference(local);
  final goneRemote = base.difference(remote);
  final removeRemote =
      wiped(goneLocal) ? <String>{} : goneLocal.intersection(remote);
  final removeLocal =
      wiped(goneRemote) ? <String>{} : goneRemote.intersection(local);
  return TraktWishMerge(
    addLocal: remote.difference(local).difference(removeRemote),
    removeLocal: removeLocal,
    addRemote: local.difference(remote).difference(removeLocal),
    removeRemote: removeRemote,
  );
}
