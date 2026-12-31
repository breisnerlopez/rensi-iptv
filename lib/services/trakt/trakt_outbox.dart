import 'dart:math';

import 'trakt_client.dart';
import 'trakt_models.dart';
import 'trakt_store.dart';

/// Cola persistente de escrituras. Sobrevive a cierres y a la falta de red, y
/// no duplica: si no se sabe si un envío llegó, primero se pregunta a Trakt.
class TraktOutbox {
  TraktOutbox({
    required this.store,
    required this.client,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final TraktStore store;
  final TraktClient client;
  final DateTime Function() _now;

  static const _batch = 100;

  /// Protección de la cuenta: el primer día, como mucho 100 vistos antiguos.
  static const firstDayCap = 100;
  static const _pauseTtl = Duration(days: 7);

  int _failures = 0;
  DateTime? _notBefore;
  Future<void>? _running;

  /// Cuándo tiene sentido volver a intentarlo, o null si no hay nada pendiente.
  DateTime? get nextAttempt {
    final ready = store.outbox.any((o) => !o.bulk || _bulkAllowance() > 0);
    if (ready) return _notBefore ?? _now();
    if (store.outbox.isEmpty) return null;
    return store.firstUploadAt!.add(const Duration(days: 1));
  }

  int _bulkAllowance() {
    final first = store.firstUploadAt;
    if (first == null) return firstDayCap;
    if (_now().difference(first) >= const Duration(days: 1)) return 1 << 30;
    return max(0, firstDayCap - store.firstDayUploads);
  }

  /// Añade [op] fusionándola con lo que ya espera para el mismo título.
  void add(TraktOp op) {
    final q = store.outbox;
    bool same(TraktOp o, TraktOpType t) => o.type == t && o.target == op.target;
    switch (op.type) {
      case TraktOpType.pause:
        q.removeWhere((o) => same(o, TraktOpType.pause));
      case TraktOpType.history:
        // Verlo entero deja sin sentido la posición pendiente.
        q.removeWhere((o) => same(o, TraktOpType.pause));
        final dup = q.any((o) =>
            same(o, TraktOpType.history) &&
            o.at.difference(op.at).abs() < const Duration(minutes: 30));
        if (dup) return;
      case TraktOpType.historyRemove:
        q.removeWhere((o) =>
            same(o, TraktOpType.history) || same(o, TraktOpType.pause));
      case TraktOpType.wishAdd:
      case TraktOpType.wishRemove:
        q.removeWhere((o) =>
            same(o, TraktOpType.wishAdd) || same(o, TraktOpType.wishRemove));
    }
    q.add(op);
    while (q.length > TraktStore.maxOutbox) {
      // Primero se sacrifica lo que menos vale: una posición; después, un visto
      // antiguo, que la siguiente sincronización vuelve a calcular.
      var i = q.indexWhere((o) => o.type == TraktOpType.pause);
      if (i < 0) i = q.indexWhere((o) => o.bulk);
      q.removeAt(i < 0 ? 0 : i);
    }
  }

  /// Vacía la cola hasta terminar o hasta el primer fallo pasajero. Lanza el
  /// error que obliga a actuar (sesión caducada, cuenta bloqueada).
  Future<void> flush({bool force = false}) =>
      _running ??= _flush(force).whenComplete(() => _running = null);

  Future<void> _flush(bool force) async {
    final wait = _notBefore;
    if (!force && wait != null && _now().isBefore(wait)) return;
    store.outbox.removeWhere((o) =>
        o.type == TraktOpType.pause && _now().difference(o.at) > _pauseTtl);
    try {
      while (true) {
        final batch = _nextBatch();
        if (batch.isEmpty) break;
        await _send(batch);
        _failures = 0;
        _notBefore = null;
        await store.save();
      }
    } on TraktException catch (e) {
      if (e.isTransient) {
        _failures++;
        final backoff = Duration(
          seconds: min(3600, 30 * pow(2, min(_failures - 1, 7)).toInt()),
        );
        _notBefore = _now().add(e.retryAfter ?? backoff);
        await store.save();
        return;
      }
      await store.save();
      rethrow;
    }
  }

  List<TraktOp> _nextBatch() {
    var bulkLeft = _bulkAllowance();
    final out = <TraktOp>[];
    // Se juntan las del mismo tipo aunque haya otras en medio, pero nunca se
    // adelanta una escritura a otra anterior del mismo título.
    final seen = <String>{};
    for (final op in store.outbox) {
      if (op.bulk && bulkLeft <= 0) continue;
      final repeated = !seen.add(op.target);
      if (repeated || (out.isNotEmpty && op.type != out.first.type)) continue;
      out.add(op);
      if (op.bulk) bulkLeft--;
      if (out.length >= (op.type == TraktOpType.pause ? 1 : _batch)) break;
    }
    return out;
  }

  Future<void> _send(List<TraktOp> batch) async {
    final type = batch.first.type;
    try {
      switch (type) {
        case TraktOpType.history:
          await _sendHistory(batch);
        case TraktOpType.pause:
          await _sendPause(batch.single);
        case TraktOpType.historyRemove:
          await client.removeHistory([for (final o in batch) if (o.ref case final TraktRef r) r]);
        case TraktOpType.wishAdd:
        case TraktOpType.wishRemove:
          await client.changeWatchlist(
            [
              for (final o in batch)
                if (TraktTitle.fromWishKey(o.target) case final TraktTitle t) t,
            ],
            add: type == TraktOpType.wishAdd,
          );
          final keys = [for (final o in batch) o.target];
          type == TraktOpType.wishAdd
              ? store.wishBase.addAll(keys)
              : store.wishBase.removeAll(keys);
      }
    } on TraktException catch (e) {
      if (e.isAmbiguous) {
        for (final o in batch) {
          o.ambiguous = true;
        }
      }
      switch (e.kind) {
        case TraktErrorKind.accountLimit:
          // Lista llena: se avisa una vez y se sigue solo en este aparato.
          store.accountLimitHit = true;
        case TraktErrorKind.invalid:
        case TraktErrorKind.notFound:
        case TraktErrorKind.conflict:
          break; // repetirlo daría lo mismo
        default:
          rethrow;
      }
    }
    _count(batch);
    store.outbox.removeWhere(batch.contains);
  }

  void _count(List<TraktOp> batch) {
    final bulk = batch.where((o) => o.bulk).length;
    if (bulk == 0) return;
    store.firstUploadAt ??= _now();
    store.firstDayUploads += bulk;
  }

  Future<void> _sendHistory(List<TraktOp> batch) async {
    var pending = batch;
    final doubtful = batch.where((o) => o.ambiguous).toList();
    if (doubtful.isNotEmpty) {
      final present = await _alreadyThere(doubtful);
      pending = [for (final o in batch) if (!present.contains(o)) o];
      for (final o in present) {
        _log(o);
      }
    }
    if (pending.isEmpty) return;
    final result = await client.addHistory([
      for (final o in pending)
        if (o.ref case final TraktRef ref) (ref, o.at),
    ]);
    for (final o in pending) {
      if (result.notFound.contains(o.target)) {
        store.excluded.add(o.target);
      } else {
        _log(o);
      }
    }
  }

  void _log(TraktOp o) => store.sent.add(TraktSent(
        key: o.target,
        title: o.ref?.label ?? o.title,
        watchedAt: o.at,
        session: store.session,
      ));

  /// Busca en el historial de Trakt cada visto dudoso. Un `stop` que sí llegó
  /// queda con la hora del servidor: de ahí el margen de diez minutos.
  Future<Set<TraktOp>> _alreadyThere(List<TraktOp> ops) async {
    const margin = Duration(minutes: 10);
    final out = <TraktOp>{};
    final sorted = [...ops]..sort((a, b) => a.at.compareTo(b.at));
    for (var i = 0; i < sorted.length;) {
      // Agrupa los cercanos para no hacer una consulta por título.
      var j = i;
      while (j + 1 < sorted.length &&
          sorted[j + 1].at.difference(sorted[j].at) <
              const Duration(hours: 12)) {
        j++;
      }
      final found = await client.history(
        sorted[i].at.subtract(margin),
        sorted[j].at.add(margin),
      );
      for (final o in sorted.sublist(i, j + 1)) {
        if (found.any((h) =>
            h.ref.key == o.target &&
            h.watchedAt.difference(o.at).abs() <= margin)) {
          out.add(o);
        }
      }
      i = j + 1;
    }
    return out;
  }

  Future<void> _sendPause(TraktOp op) async {
    final ref = op.ref;
    if (ref == null) return;
    // Trakt fecha la pausa al recibirla: una posición guardada sin conexión no
    // debe tapar algo más nuevo hecho desde otro aparato.
    final there = store.remote.playback[ref.key]?.pausedAt;
    final seen = store.remote.watched[ref.key];
    if ((there != null && there.isAfter(op.at)) ||
        (seen != null && seen.isAfter(op.at))) {
      return;
    }
    await client.scrobble('pause', ref, op.progress);
  }
}
