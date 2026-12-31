import 'dart:math';

import 'trakt_client.dart';
import 'trakt_clock.dart';
import 'trakt_models.dart';
import 'trakt_store.dart';

/// Cola persistente de escrituras. Sobrevive a cierres y a la falta de red, y
/// no duplica: si no se sabe si un envío llegó, primero se pregunta a Trakt.
class TraktOutbox {
  TraktOutbox({
    required this.store,
    required this.client,
    this.refresh,
    this.elapsed = monotonic,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final TraktStore store;
  final TraktClient client;

  /// Baja vistos y posiciones. Se llama antes de enviar una pausa pendiente:
  /// Trakt la fecharía ahora y taparía lo que otro aparato hizo después.
  final Future<void> Function()? refresh;
  final DateTime Function() _now;
  final Elapsed elapsed;

  static const _batch = 100;

  /// Protección de la cuenta: el primer día, como mucho 100 vistos antiguos.
  static const firstDayCap = 100;
  static const _pauseTtl = Duration(days: 7);

  /// Espera cuando Trakt rechaza a la app o a la cuenta entera.
  static const blockedWait = Duration(hours: 6);

  int _failures = 0;
  Duration? _notBefore;
  Future<void>? _running;

  /// Cuándo tiene sentido volver a intentarlo, o null si no hay nada pendiente.
  DateTime? get nextAttempt {
    final ready = store.outbox.any((o) => !o.bulk || _bulkAllowance() > 0);
    if (ready) {
      final wait = (_notBefore ?? Duration.zero) - elapsed();
      return _now().add(wait > Duration.zero ? wait : Duration.zero);
    }
    if (store.outbox.isEmpty) return null;
    return store.firstUploadAt!.add(const Duration(days: 1));
  }

  int _bulkAllowance() {
    final first = store.firstUploadAt;
    if (first == null) return firstDayCap;
    if (_now().difference(first) >= const Duration(days: 1)) return 1 << 30;
    return max(0, firstDayCap - store.firstDayUploads);
  }

  /// ¿Puede [op] llegar a enviarse? Con el envío apagado, nada. Encendido, solo
  /// lo ocurrido desde que se encendió, salvo que el usuario lo aprobara
  /// expresamente en una vista previa ([TraktOp.session]).
  bool admits(TraktOp op) {
    if (!client.mayWrite()) return false;
    if (op.session != 0) return true;
    final from = store.sendFrom;
    return switch (op.type) {
      TraktOpType.history ||
      TraktOpType.pause =>
        from == null || op.at.isAfter(store.toServer(from)),
      TraktOpType.wishAdd => !store.mutedAdds.contains(op.target),
      TraktOpType.wishRemove => !store.mutedRemovals.contains(op.target),
      TraktOpType.historyRemove => true,
    };
  }

  /// Añade [op] fusionándola con lo que ya espera para el mismo título. Lo que
  /// no se admite (ver [admits]) no entra: ni ahora ni al volver a encender.
  /// [asked]: el usuario lo pide ahora, aunque la fecha del visto sea anterior.
  void add(TraktOp op, {bool asked = false}) {
    if (asked ? !client.mayWrite() : !admits(op)) return;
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
  /// [fresh]: la copia de Trakt se acaba de bajar.
  Future<void> flush({bool fresh = false}) =>
      _running ??= _flush(fresh).whenComplete(() => _running = null);

  /// Termina cuando no hay ningún envío en marcha.
  Future<void> get idle async {
    try {
      await _running;
    } on TraktException {
      // Ya lo atendió quien lo lanzó.
    }
  }

  /// Olvida la espera (cuenta nueva, o el usuario pide probar ya).
  void retryNow() {
    _notBefore = null;
    _failures = 0;
  }

  Future<void> _flush(bool fresh) async {
    if (!client.mayWrite()) return;
    final wait = _notBefore;
    if (wait != null && elapsed() < wait) return;
    // Una fecha futura es que el reloj se atrasó: no alargar el primer día.
    final first = store.firstUploadAt;
    if (first != null && first.isAfter(_now())) store.firstUploadAt = _now();
    final now = store.toServer(_now());
    store.outbox.removeWhere((o) =>
        o.type == TraktOpType.pause && now.difference(o.at) > _pauseTtl);
    try {
      if (!fresh && store.outbox.any((o) => o.type == TraktOpType.pause)) {
        await refresh?.call();
      }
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
        _notBefore = elapsed() + (e.retryAfter ?? backoff);
        await store.save();
        return;
      }
      if (e.isBlocked) _notBefore = elapsed() + blockedWait;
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
          await _split(batch, (ops) => client.removeHistory([
                for (final o in ops)
                  if (o.ref case final TraktRef r) r,
              ]));
        case TraktOpType.wishAdd:
        case TraktOpType.wishRemove:
          final add = type == TraktOpType.wishAdd;
          final bad = await _split(
            batch,
            (ops) => client.changeWatchlist(
              [
                for (final o in ops)
                  if (TraktTitle.fromWishKey(o.target) case final TraktTitle t)
                    t,
              ],
              add: add,
            ),
          );
          final keys = [
            for (final o in batch)
              if (!bad.contains(o)) o.target,
          ];
          add
              ? store.wishBase.addAll(keys)
              : store.wishBase.removeAll(keys);
          add
              ? (store.remote.wishes ??= {}).addAll(keys)
              : store.remote.wishes?.removeAll(keys);
          if (add) store.excluded.addAll(bad.map((o) => o.target));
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
          break; // (pausa) repetirla daría lo mismo
        default:
          rethrow;
      }
    }
    _count([...batch.where(store.outbox.contains)]);
    store.outbox.removeWhere(batch.contains);
  }

  /// Envía [ops] y, si Trakt rechaza el lote por su contenido, lo va partiendo
  /// hasta aislar lo que no acepta, que devuelve. Prueba todos los trozos de un
  /// tamaño antes de partirlos más, para dar pronto con uno bueno.
  ///
  /// Tras varios rechazos sin ningún acierto quizá el problema no sean los
  /// títulos: se deja para más tarde sin descartar nada, con los rechazados al
  /// final de la cola para que la próxima vez se prueben otros.
  Future<Set<TraktOp>> _split(
    List<TraktOp> ops,
    Future<void> Function(List<TraktOp>) send,
  ) async {
    final bad = <TraktOp>{};
    var accepted = false;
    final todo = [ops];
    while (todo.isNotEmpty) {
      final part = todo.removeAt(0);
      try {
        await send(part);
        accepted = true;
      } on TraktException catch (e) {
        if (e.kind != TraktErrorKind.invalid &&
            e.kind != TraktErrorKind.notFound) {
          rethrow;
        }
        if (part.length == 1) {
          bad.add(part.single);
          if (!accepted && bad.length >= 5) {
            store.outbox
              ..removeWhere(bad.contains)
              ..addAll(bad);
            throw TraktException(TraktErrorKind.server, status: e.status);
          }
        } else {
          final half = part.length ~/ 2;
          todo
            ..add(part.sublist(0, half))
            ..add(part.sublist(half));
        }
      }
    }
    return bad;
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
    // Se apunta parte a parte: si la red cae a mitad, lo ya aceptado consta.
    final bad = await _split(pending, (ops) async {
      final result = await client.addHistory([
        for (final o in ops)
          if (o.ref case final TraktRef ref) (ref, o.at),
      ]);
      for (final o in ops) {
        result.notFound.contains(o.target)
            ? store.excluded.add(o.target)
            : _log(o);
      }
      if (ops.length < pending.length) {
        _count(ops);
        store.outbox.removeWhere(ops.contains);
      }
    });
    store.excluded.addAll(bad.map((o) => o.target));
  }

  void _log(TraktOp o) {
    store.sent.add(TraktSent(
      key: o.target,
      title: o.ref?.label ?? o.title,
      watchedAt: o.at,
      session: o.session,
    ));
    final had = store.remote.watched[o.target];
    if (had == null || had.isBefore(o.at)) {
      store.remote.watched[o.target] = o.at;
    }
  }

  /// Busca en el historial de Trakt cada visto dudoso. Un `stop` que sí llegó
  /// queda con la hora que ponga Trakt, y no está documentado si es la del
  /// aviso o la de cuando empezó: de ahí las cuatro horas hacia atrás.
  Future<Set<TraktOp>> _alreadyThere(List<TraktOp> ops) async {
    const margin = Duration(minutes: 10);
    Duration back(TraktOp o) => o.bulk ? margin : const Duration(hours: 4);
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
        sorted[i].at.subtract(const Duration(hours: 4)),
        sorted[j].at.add(margin),
      );
      for (final o in sorted.sublist(i, j + 1)) {
        if (found.any((h) =>
            h.ref.key == o.target &&
            !h.watchedAt.isBefore(o.at.subtract(back(o))) &&
            !h.watchedAt.isAfter(o.at.add(margin)))) {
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
    store.agree(ref.key, op.at);
    store.remote.playback[ref.key] = TraktPlayback(
      ref: ref,
      progress: op.progress,
      pausedAt: store.toServer(_now()),
      runtimeMinutes: store.remote.runtimeOf(ref),
    );
  }
}
