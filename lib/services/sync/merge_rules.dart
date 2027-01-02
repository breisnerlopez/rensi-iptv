import 'dart:convert';
import 'dart:math';

/// Un elemento sincronizable. Lleva tres fechas independientes (milisegundos
/// desde 1970, en la hora de Google) y cada una solo crece, así que fusionar es
/// quedarse con la mayor de cada una: da igual el orden, repetir no cambia nada
/// y ningún aparato puede deshacer por antigüedad lo que hizo otro.
class SyncRecord {
  const SyncRecord({this.at = 0, this.data, this.del = 0, this.rev = 0});

  /// Cuándo cambió el contenido.
  final int at;
  final Map<String, dynamic>? data;

  /// Cuándo lo quitó el usuario a propósito; 0 = nunca. La ausencia en un
  /// aparato NUNCA es una baja: solo lo es el borrado que hizo la persona.
  final int del;

  /// Cuándo reapareció (se volvió a añadir o lo trajo una copia restaurada).
  final int rev;

  int get stamp => max(at, rev);
  bool get isAlive => data != null && stamp >= del;

  SyncRecord copyWith({int? del, int? rev}) => SyncRecord(
      at: at, data: data, del: del ?? this.del, rev: rev ?? this.rev);

  // Lo borrado se guarda sin contenido: quitar algo del historial lo quita
  // también del archivo de Drive.
  Map<String, dynamic> toJson() => {
        if (isAlive) ...{'a': at, 'd': data},
        if (del > 0) 'x': del,
        if (rev > 0 && isAlive) 'r': rev,
      };

  /// Límites de lo que se acepta de fuera (el archivo de otro aparato, de
  /// otra versión o tocado a mano). Lo que no cabe no es un registro: se
  /// descarta ese, y solo ese.
  ///
  /// Fechas hasta el año 2100: una mayor ganaría a todos para siempre.
  static const maxTime = 4102444800000;
  static const maxKeyLength = 1024;
  static const maxDepth = 6;
  static const maxNodes = 2000;
  static const maxTextLength = 64 * 1024;

  /// Enteros que cualquier plataforma representa sin perder.
  static const _maxInt = 9007199254740991;

  /// Si [key] puede ser la clave de un registro.
  static bool validKey(Object? key) =>
      key is String && key.isNotEmpty && key.length <= maxKeyLength;

  /// El contenido, si cabe en los límites. Recorre sin recursión: un JSON
  /// anidado cientos de miles de niveles no puede agotar la pila.
  static bool _bounded(Map<String, dynamic> data) {
    var nodes = 0, text = 0;
    final pending = <(Object?, int)>[(data, 1)];
    while (pending.isNotEmpty) {
      final (value, depth) = pending.removeLast();
      if (++nodes > maxNodes) return false;
      switch (value) {
        case null || bool():
          break;
        case final int v:
          if (v.abs() > _maxInt) return false;
        case final double v:
          if (!v.isFinite) return false;
        case final String v:
          if ((text += v.length) > maxTextLength) return false;
        case final List<dynamic> v:
          if (depth >= maxDepth) return false;
          for (final e in v) {
            pending.add((e, depth + 1));
          }
        case final Map<dynamic, dynamic> v:
          if (depth > maxDepth) return false;
          for (final e in v.entries) {
            final k = e.key;
            if (k is! String) return false;
            if ((text += k.length) > maxTextLength) return false;
            pending.add((e.value, depth + 1));
          }
        default:
          return false;
      }
    }
    return true;
  }

  /// [latest]: la fecha más tardía creíble (ahora más un margen). Lo de otro
  /// aparato fechado después no es un registro: ganaría a todo para siempre.
  static SyncRecord? tryParse(Object? j, {int? latest}) {
    if (j is! Map) return null;
    final limit = latest == null ? maxTime : min(latest, maxTime);
    int? time(String k) {
      final v = j[k] ?? 0;
      return v is int && v >= 0 && v <= limit ? v : null;
    }

    final at = time('a'), del = time('x'), rev = time('r'), d = j['d'];
    if (at == null || del == null || rev == null) return null;
    if (d != null && d is! Map<String, dynamic>) return null;
    if (d == null && del == 0) return null;
    if (d != null && !_bounded(d as Map<String, dynamic>)) return null;
    return SyncRecord(
        at: at, data: d as Map<String, dynamic>?, del: del, rev: rev);
  }
}

typedef SyncRecords = Map<String, SyncRecord>;

/// Lo que hay ahora mismo en el aparato: contenido y, si la app la guarda, la
/// fecha real del cambio.
typedef SyncLocalItem = ({Map<String, dynamic> data, int? at});

SyncRecord mergeRecord(SyncRecord a, SyncRecord b) {
  final SyncRecord content;
  if (a.data == null || b.data == null) {
    content = a.data == null ? b : a;
  } else if (a.at != b.at) {
    content = a.at > b.at ? a : b;
  } else {
    // A igual fecha, uno fijo: todos los aparatos deben elegir lo mismo.
    content =
        jsonEncode(a.data).compareTo(jsonEncode(b.data)) >= 0 ? a : b;
  }
  return SyncRecord(
    at: content.at,
    data: content.data,
    del: max(a.del, b.del),
    rev: max(a.rev, b.rev),
  );
}

SyncRecords mergeRecords(Iterable<SyncRecords> sources) {
  final out = <String, SyncRecord>{};
  for (final s in sources) {
    s.forEach((k, r) {
      final mine = out[k];
      out[k] = mine == null ? r : mergeRecord(mine, r);
    });
  }
  return out;
}

/// Si dos contenidos son el mismo para el usuario. Lo que cada aparato rellena a
/// su manera (la nota de una ficha, la forma de una dirección) no cuenta: si
/// contara, cada uno corregiría al otro sin fin.
typedef SyncSame = bool Function(Map<String, dynamic> a, Map<String, dynamic> b);

bool _identical(Map<String, dynamic> a, Map<String, dynamic> b) =>
    jsonEncode(a) == jsonEncode(b);

/// La base de datos guarda segundos: una diferencia menor no es un cambio.
const _rounding = 2000;
const syncTombstoneLife = Duration(days: 180);

/// Lo que un aparato recuerda de una familia de elementos.
class SyncMemory {
  const SyncMemory({
    this.records = const {},
    this.ignored = const {},
    this.pending = const {},
  });

  final SyncRecords records;

  /// Lo que falta aquí sin que nadie lo borrara a propósito (se restauró una
  /// copia sin ello, se vació por otra vía): en los demás aparatos sigue, y
  /// aquí solo vuelve si allí cambia después de esta fecha.
  final Map<String, int> ignored;

  /// Lo que se conoce pero ahora no se puede tener: falta su fuente o el
  /// catálogo que da su identificador. Se pondrá cuando se pueda.
  final Set<String> pending;
}

/// Pone al día lo que se recuerda con lo que hay en el aparato.
class SyncObservation {
  const SyncObservation(this.records, this.localAt, this.ignored, this.pending);

  final SyncRecords records;

  /// Fecha del contenido que hay de verdad en el aparato, por elemento
  /// presente.
  final Map<String, int> localAt;
  final Map<String, int> ignored;
  final Set<String> pending;
}

/// [removed] devuelve cuándo borró el usuario un elemento que ya no está, o
/// null si no consta. [unavailable] dice que un elemento puede faltar solo
/// porque su fuente no está lista. [restored]: se restauró una copia desde la
/// última vez, y lo que trajo vence a cualquier borrado anterior. [firstSeenAt]
/// fecha lo nunca visto que no debe imponerse a los demás.
SyncObservation observeLocal({
  required SyncMemory previous,
  required Map<String, SyncLocalItem> current,
  required int now,
  int? Function(String key)? removed,
  bool Function(String key)? unavailable,
  bool restored = false,
  int? firstSeenAt,
  SyncSame same = _identical,
}) {
  final out = <String, SyncRecord>{};
  final localAt = <String, int>{};
  final ignored = <String, int>{};
  final pending = <String>{};

  current.forEach((key, item) {
    final was = previous.records[key];
    // Un reloj adelantado no puede ganar a todos durante un año.
    final own = item.at == null ? null : min(item.at!, now);
    // Al sumarse (o ampliarse lo que la colección abarca), lo que aquí aún
    // no estaba y solo se conocía por otro aparato también se ve por primera
    // vez: no es un cambio del usuario sobre lo del otro.
    final joining = firstSeenAt != null &&
        own == null &&
        previous.pending.contains(key);
    if (was == null || was.data == null || joining) {
      final record = SyncRecord(
        at: own ?? firstSeenAt ?? now,
        data: item.data,
        del: was?.del ?? 0,
        // Con fecha propia (lo visto, un favorito) cuenta cuándo se hizo, no
        // cuándo se supo: lo que otro aparato quitó DESPUÉS sigue quitado
        // aunque este se sume más tarde con su copia antigua.
        rev: firstSeenAt == null
            ? max(was == null ? own ?? now : now, (was?.del ?? 0) + 1)
            : 0,
      );
      out[key] = record;
      localAt[key] = record.at;
      return;
    }
    var next = was;
    if (!same(was.data!, item.data)) {
      if (own == null) {
        next = SyncRecord(
          at: max(now, was.at + 1),
          data: item.data,
          del: was.del,
          rev: was.rev,
        );
      } else if (own > was.at + _rounding) {
        next = SyncRecord(
            at: own, data: item.data, del: was.del, rev: was.rev);
      } else if (own < was.at - _rounding) {
        // Más viejo que lo conocido (lo trajo una copia): no se pierde el
        // avance; se volverá a poner lo más reciente.
        localAt[key] = own;
      }
    }
    if (!next.isAlive || (restored && firstSeenAt == null)) {
      next = next.copyWith(rev: max(now, next.del + 1));
    }
    out[key] = next;
    localAt.putIfAbsent(key, () => next.at);
  });

  previous.records.forEach((key, r) {
    if (current.containsKey(key)) return;
    if (!r.isAlive) {
      // Se volvió a añadir y se volvió a quitar sin sincronizar entre medias:
      // el borrado es posterior al que constaba, y otro aparato puede tener
      // una vuelta intermedia que este nunca vio.
      final again = removed?.call(key);
      out[key] = again == null || min(again, now) <= r.del
          ? r
          : r.copyWith(del: min(again, now));
      return;
    }
    final at = removed?.call(key);
    if (at != null) {
      out[key] = r.copyWith(del: max(min(at, now), r.stamp + 1));
    } else if (previous.pending.contains(key) ||
        (unavailable?.call(key) ?? false)) {
      out[key] = r;
      pending.add(key);
    } else {
      ignored[key] = r.stamp;
    }
  });
  previous.ignored.forEach((key, at) {
    if (!current.containsKey(key) && !out.containsKey(key)) ignored[key] = at;
  });
  return SyncObservation(out, localAt, ignored, pending);
}

/// Quita las lápidas viejas. Una se queda, por vieja que sea, mientras el
/// archivo de otro aparato (quizá uno que ya nadie usa) conserve el elemento:
/// sin ella, volvería.
SyncRecords withoutOldTombstones(
  SyncRecords merged,
  Iterable<SyncRecords> others,
  int now,
) {
  final oldest = now - syncTombstoneLife.inMilliseconds;
  return {
    for (final MapEntry(:key, value: r) in merged.entries)
      if (r.isAlive ||
          r.del > oldest ||
          others.any((o) => o[key]?.data != null))
        key: r,
  };
}

/// Lo que hay que cambiar en el aparato para quedar como [merged].
/// [returns]: si lo que se quitó de aquí vuelve cuando cambia en otro.
SyncRecords changesToApply({
  required SyncRecords merged,
  required SyncObservation local,
  required Map<String, SyncLocalItem> current,
  bool returns = true,
  SyncSame same = _identical,
  int? firstSeenAt,
  Set<String>? kept,
}) {
  final out = <String, SyncRecord>{};
  merged.forEach((key, r) {
    final here = current[key];
    if (here == null) {
      if (!r.isAlive) return;
      final skipped = local.ignored[key];
      if (skipped != null && (!returns || r.stamp <= skipped)) return;
      out[key] = r;
    } else if (!r.isAlive) {
      out[key] = r;
    } else if (!same(r.data!, here.data)) {
      final at = local.localAt[key]!;
      // Ninguno de los dos lo ha cambiado desde que se juntaron ([firstSeenAt]
      // en ambos): no hay a quién dar la razón, y mezclarlos a suertes le
      // cambiaría a cada uno la mitad de lo suyo. Cada cual conserva lo suyo
      // hasta un cambio de verdad.
      if (firstSeenAt != null && r.at == firstSeenAt && at == firstSeenAt) {
        kept?.add(key);
        return;
      }
      // A igual fecha solo manda el otro si ganó el desempate.
      if (r.at > at ||
          (r.at == at && !same(r.data!, local.records[key]!.data!))) {
        out[key] = r;
      }
    }
  });
  return out;
}

/// Lo que se recuerda tras fusionar y aplicar.
SyncMemory memoryAfter({
  required SyncRecords merged,
  required SyncObservation local,
  required SyncRecords changes,
  required Set<String> applied,
}) {
  final records = <String, SyncRecord>{};
  final ignored = <String, int>{...local.ignored};
  final pending = <String>{};
  merged.forEach((key, r) {
    if (changes.containsKey(key) && !applied.contains(key)) {
      // No se pudo poner aquí todavía. Lo que hay en el aparato sigue siendo
      // lo propio; lo que no está, queda pendiente.
      final own = local.records[key];
      if (local.localAt.containsKey(key)) {
        records[key] = own!;
      } else {
        records[key] = r;
        pending.add(key);
      }
      return;
    }
    if (ignored.containsKey(key) && !applied.contains(key) && r.isAlive) {
      return;
    }
    ignored.remove(key);
    records[key] = r;
  });
  return SyncMemory(records: records, ignored: ignored, pending: pending);
}
