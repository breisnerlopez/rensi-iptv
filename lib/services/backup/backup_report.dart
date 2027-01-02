import '../../models/playlist_model.dart';
import 'backup_format.dart';

/// Public stats returned by the backup service so the UI can localize the
/// outcome message without having to inspect internal state.
class BackupImportResult {
  /// Listas creadas, actualizadas y dejadas como estaban.
  final int created;
  final int updated;
  final int skipped;

  const BackupImportResult({
    this.created = 0,
    this.updated = 0,
    this.skipped = 0,
  });

  int get total => created + updated;
}

/// Qué hacer con lo que ya hay en el aparato al restaurar.
enum BackupMergeStrategy {
  /// Combina: lo que trae la copia sustituye a lo mismo de aquí; lo demás se
  /// queda.
  overwrite,

  /// Combina: solo añade lo que aquí no existe.
  keepLocal,

  /// Deja el aparato como la copia: lo que no está en ella se quita.
  replace,
}

/// Resultado de una restauración.
class BackupReport extends BackupImportResult {
  const BackupReport({
    super.created,
    super.updated,
    super.skipped,
    required this.header,
    this.removed = 0,
    this.settings = 0,
    this.accounts = 0,
    this.history = 0,
    this.favorites = 0,
    this.reminders = 0,
    this.otherRows = 0,
    this.ignoredKeys = const [],
    this.invalidItems = 0,
    this.waitingForModels = const [],
    this.adjustedForDevice = const [],
    this.canUndo = false,
  });

  final BackupHeader header;

  /// Listas quitadas por no estar en la copia (solo con
  /// [BackupMergeStrategy.replace]).
  final int removed;
  final int settings;
  final int accounts;
  final int history;
  final int favorites;
  final int reminders;
  final int otherRows;

  /// Claves que esta versión no conoce.
  final List<String> ignoredKeys;

  /// Datos dañados o de otro tipo que se saltaron.
  final int invalidItems;

  /// Modelos cuyos ajustes propios (rutas, nombre en la red) quedaron
  /// guardados sin aplicar.
  final List<String> waitingForModels;

  /// Ajustes de vídeo elegidos en otro aparato que en este no valen y se han
  /// dejado en «Automático» (`DeviceFit`).
  final List<String> adjustedForDevice;

  /// Hay una instantánea del estado anterior a la que se puede volver.
  final bool canUndo;

  BackupReport withUndo(bool canUndo) => BackupReport(
        created: created,
        updated: updated,
        skipped: skipped,
        header: header,
        removed: removed,
        settings: settings,
        accounts: accounts,
        history: history,
        favorites: favorites,
        reminders: reminders,
        otherRows: otherRows,
        ignoredKeys: ignoredKeys,
        invalidItems: invalidItems,
        waitingForModels: waitingForModels,
        adjustedForDevice: adjustedForDevice,
        canUndo: canUndo,
      );
}

/// Lo que contiene una copia, sin tocar nada.
class BackupPreview {
  const BackupPreview({
    required this.header,
    required this.encrypted,
    required this.playlists,
    required this.settings,
    required this.accounts,
    required this.history,
    required this.favorites,
    required this.reminders,
    required this.hasParentalPin,
    required this.sameDevice,
    required this.invalidItems,
  });

  final BackupHeader header;
  final bool encrypted;
  final List<Playlist> playlists;
  final int settings;
  final int accounts;
  final int history;
  final int favorites;
  final int reminders;
  final bool hasParentalPin;

  /// Se hizo en un aparato de este mismo modelo.
  final bool sameDevice;
  final int invalidItems;
}
