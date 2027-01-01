// «Seguir viendo» y «Ver después» (que es Mi lista) de la TV, vistos y
// cambiados desde el móvil.
//
// Es historial: no se le cuenta a una visita. Lo que el control parental o el
// modo privado ocultan en la TV tampoco sale por aquí.
//
// Dart puro (sin Flutter).
import '../../cast/cast_protocol_v2.dart';
import '../app_commands.dart';
import 'companion_commands.dart';

abstract class LibraryHost {
  /// Lo empezado y sin terminar, lo último primero. null = sin lista activa.
  Future<List<CatalogEntry>?> continueWatching(
      int limit, String Function(String url) urlKey);

  /// «Ver después» (Mi lista), lo último primero. null = sin lista activa.
  Future<List<CatalogEntry>?> later(
      int limit, String Function(String url) urlKey);

  /// Pone ([on]) o quita [key] de «Ver después». Devuelve cómo quedó, o null
  /// si ese título no está en la lista activa de la TV.
  Future<bool?> save(
      CatalogKey key, bool on, String Function(String url) urlKey);

  /// Si [key] está en «Ver después»; null si no está en la lista activa.
  Future<bool?> isSaved(CatalogKey key, String Function(String url) urlKey);
}

abstract final class LibraryCommands {
  /// `{limit?}` → `{items}` (con `pos` y `dur`) · error `no_source`.
  static const continueWatching = 'library.continue';

  /// `{limit?}` → `{items}` · error `no_source`.
  static const later = 'library.later';

  /// `{ref}` o `{show}`, `{on}` → `{saved}` · error `not_found`.
  static const save = 'library.save';

  /// `{ref}` o `{show}` → `{saved}` · error `not_found`.
  static const saved = 'library.saved';

  static const names = [continueWatching, later, save, saved];
  static const maxLimit = 60;
}

List<AppCommand> libraryCommands(LibraryHost host) {
  AppCommand list(
          String name,
          Future<List<CatalogEntry>?> Function(int, String Function(String))
              read) =>
      AppCommand(
        name: name,
        roles: CommandRoles.members,
        mutates: false,
        args: const {'limit': CommandArg(ArgType.integer)},
        run: (c, a) async {
          final items = await read(
              wireInt(a['limit'], 20).clamp(1, LibraryCommands.maxLimit),
              urlKeyOf(c));
          if (items == null) {
            return const CommandResult.error(CompanionCode.noSource);
          }
          return CommandResult.ok({'items': entriesToWire(items)});
        },
      );
  return [
    list(LibraryCommands.continueWatching, host.continueWatching),
    list(LibraryCommands.later, host.later),
    AppCommand(
      name: LibraryCommands.save,
      roles: CommandRoles.members,
      args: const {
        ...CatalogKey.args,
        'on': CommandArg(ArgType.boolean, required: true),
      },
      run: (c, a) async {
        final key = CatalogKey.fromArgs(a);
        if (key == null) return const CommandResult.error(CommandError.bad);
        final saved = await host.save(key, wireBool(a['on']), urlKeyOf(c));
        return saved == null
            ? const CommandResult.error(CompanionCode.notFound)
            : CommandResult.ok({'saved': saved});
      },
    ),
    AppCommand(
      name: LibraryCommands.saved,
      roles: CommandRoles.members,
      mutates: false,
      args: CatalogKey.args,
      run: (c, a) async {
        final key = CatalogKey.fromArgs(a);
        if (key == null) return const CommandResult.error(CommandError.bad);
        final saved = await host.isSaved(key, urlKeyOf(c));
        return saved == null
            ? const CommandResult.error(CompanionCode.notFound)
            : CommandResult.ok({'saved': saved});
      },
    ),
  ];
}
