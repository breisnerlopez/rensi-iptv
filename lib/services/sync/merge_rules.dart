import 'dart:convert';
import 'dart:math';

/// Un elemento sincronizable: su contenido y cuándo cambió. Sin contenido es
/// una lápida: alguien lo quitó a propósito.
class SyncRecord {
  const SyncRecord(this.at, this.data);

  /// Milisegundos desde 1970.
  final int at;
  final Map<String, dynamic>? data;

  bool get isDeleted => data == null;

  bool sameData(SyncRecord other) =>
      jsonEncode(data) == jsonEncode(other.data);

  Map<String, dynamic> toJson() => {'a': at, if (data != null) 'd': data};

  static SyncRecord? tryParse(Object? j) {
    if (j is! Map || j['a'] is! int) return null;
    final d = j['d'];
    if (d != null && d is! Map<String, dynamic>) return null;
    return SyncRecord(j['a'] as int, d as Map<String, dynamic>?);
  }
}

typedef SyncRecords = Map<String, SyncRecord>;

/// Lo que hay ahora mismo en el aparato: contenido y, si la app la guarda, la
/// fecha real del cambio.
typedef SyncLocalItem = ({Map<String, dynamic> data, int? at});

/// Gana el más reciente. A igual fecha gana conservar, y entre dos contenidos,
/// uno fijo: todos los aparatos deben elegir lo mismo.
SyncRecord newerRecord(SyncRecord a, SyncRecord b) {
  if (a.at != b.at) return a.at > b.at ? a : b;
  if (a.isDeleted != b.isDeleted) return a.isDeleted ? b : a;
  return jsonEncode(a.data).compareTo(jsonEncode(b.data)) >= 0 ? a : b;
}

SyncRecords mergeRecords(Iterable<SyncRecords> sources) {
  final out = <String, SyncRecord>{};
  for (final s in sources) {
    s.forEach((k, r) {
      final mine = out[k];
      out[k] = mine == null ? r : newerRecord(mine, r);
    });
  }
  return out;
}

/// Pasa las fechas de otro reloj al nuestro.
SyncRecords shiftClock(SyncRecords records, int byMs) => byMs == 0
    ? records
    : records.map((k, r) => MapEntry(k, SyncRecord(r.at + byMs, r.data)));

/// Una caída de más de esto, y de más de la mitad, no se toma por una decisión
/// sobre cada elemento (se vació la lista, se restauró otra copia…).
const _massDrop = 5;
const _tombstoneLife = Duration(days: 180);

class SyncObservation {
  const SyncObservation(this.records, this.ignored);

  final SyncRecords records;

  /// Lo que desapareció de aquí sin ser una baja explícita: no se borra en los
  /// demás aparatos, pero tampoco vuelve a este salvo que cambie.
  final Map<String, int> ignored;
}

/// Compara lo que hay con lo que había tras la última sincronización.
///
/// [deletionsTravel] dice si la falta de un elemento es una baja que deba llegar
/// a los demás aparatos. [firstSeenAt] fecha lo que nunca se había visto y no
/// trae fecha propia.
SyncObservation observeLocal({
  required SyncRecords previous,
  required Map<String, SyncLocalItem> current,
  required int now,
  Map<String, int> ignored = const {},
  bool deletionsTravel = true,
  int? firstSeenAt,
}) {
  final out = <String, SyncRecord>{};
  current.forEach((key, item) {
    final was = previous[key];
    final record = SyncRecord(item.at ?? now, item.data);
    if (was == null) {
      out[key] = item.at == null && firstSeenAt != null
          ? SyncRecord(firstSeenAt, item.data)
          : record;
    } else if (was.isDeleted) {
      // Se volvió a añadir: tiene que ganar a su propia lápida.
      out[key] = SyncRecord(max(record.at, was.at + 1), item.data);
    } else if (was.sameData(record) || record.at <= was.at) {
      out[key] = was;
    } else {
      out[key] = record;
    }
  });

  final gone = [
    for (final MapEntry(:key, :value) in previous.entries)
      if (!value.isDeleted && !current.containsKey(key)) key,
  ];
  final alive = previous.values.where((r) => !r.isDeleted).length;
  final mass = gone.length > _massDrop && gone.length * 2 > alive;
  final skipped = {
    for (final MapEntry(:key, :value) in ignored.entries)
      if (!current.containsKey(key)) key: value,
  };
  for (final key in gone) {
    if (deletionsTravel && !mass) {
      out[key] = SyncRecord(max(now, previous[key]!.at + 1), null);
    } else {
      skipped[key] = now;
    }
  }
  final oldest = now - _tombstoneLife.inMilliseconds;
  previous.forEach((key, r) {
    if (r.isDeleted && r.at > oldest) out.putIfAbsent(key, () => r);
  });
  return SyncObservation(out, skipped);
}

/// Lo que hay que cambiar aquí para quedar como [merged].
SyncRecords changesToApply({
  required SyncRecords merged,
  required SyncObservation local,
}) =>
    {
      for (final MapEntry(:key, value: r) in merged.entries)
        if (r.at > (local.records[key]?.at ?? -1) &&
            r.at > (local.ignored[key] ?? -1) &&
            !(local.records[key]?.sameData(r) ?? false))
          key: r,
    };
