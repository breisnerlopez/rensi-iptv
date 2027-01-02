import 'package:rensi_iptv/services/sync/merge_rules.dart';

/// Registros de la fusión común ([SyncRecord]) hacia y desde JSON.
Map<String, dynamic> encodeRecords(SyncRecords records) =>
    records.map((k, v) => MapEntry(k, v.toJson()));

/// Lo que no se entiende se salta: un registro raro no estropea los demás.
SyncRecords decodeRecords(Object? json) => {
      if (json is Map)
        for (final e in json.entries)
          if (SyncRecord.tryParse(e.value) case final r?) '${e.key}': r,
    };
