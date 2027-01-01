// Buscar en el catálogo de la TV desde el móvil, elegir episodio y abrir una
// ficha en la TV. Abrir para verlo es `item.open` (handoff_commands.dart) con
// la referencia que devuelve la búsqueda.
//
// Busca la TV en SU catálogo: el móvil no necesita la lista ni se conecta al
// proveedor. Lo que el control parental oculta no sale.
//
// Dart puro (sin Flutter).
import '../../cast/cast_protocol_v2.dart';
import '../app_commands.dart';
import 'companion_commands.dart';

/// Una página de resultados.
class SearchPage {
  const SearchPage(this.items, {this.more = false});
  final List<CatalogEntry> items;
  final bool more;
}

/// La búsqueda de la app de la TV.
abstract class SearchHost {
  /// Resultados de [type] ([SearchCommands.types]) para [query]. null = la TV
  /// no tiene ninguna lista activa.
  Future<SearchPage?> search(
    String query, {
    required String type,
    required int offset,
    required int limit,
    required String Function(String url) urlKey,
  });

  /// Los episodios de una serie, en orden. null = esa serie no está en la
  /// lista activa de la TV.
  Future<List<CatalogEntry>?> episodes(ShowKey show);

  /// Abre en la TV la ficha de [key]. Devuelve `opened` o un código de
  /// [CompanionCode] (`not_found`, `parental`, `in_player`, `no_source`).
  Future<String> showDetail(
      CatalogKey key, String Function(String url) urlKey,
      {String from = ''});
}

abstract final class SearchCommands {
  /// `{q, type, offset?, limit?}` → `{items, more}` · error `no_source`.
  static const query = 'search.query';

  /// `{show:{sid,src}}` → `{items}` · error `not_found`.
  static const episodes = 'search.episodes';

  /// `{ref}` o `{show}` → `{code: opened}` · error `not_found`, `parental`,
  /// `in_player`, `no_source`.
  static const detail = 'item.detail';

  static const names = [query, episodes, detail];

  static const types = {CatalogEntry.vod, CatalogEntry.show, CatalogEntry.live};
  static const maxLimit = 40;
  static const opened = 'opened';
}

List<AppCommand> searchCommands(SearchHost host) => [
      AppCommand(
        name: SearchCommands.query,
        roles: CommandRoles.everyone,
        mutates: false,
        args: const {
          'q': CommandArg(ArgType.string, required: true, max: 120),
          'type': CommandArg(ArgType.string, required: true, max: 8),
          'offset': CommandArg(ArgType.integer),
          'limit': CommandArg(ArgType.integer),
        },
        run: (c, a) async {
          final type = wireString(a['type']);
          if (!SearchCommands.types.contains(type)) {
            return const CommandResult.error(CommandError.bad);
          }
          final q = wireString(a['q']).trim();
          if (q.isEmpty) return const CommandResult.ok({'items': <Object>[]});
          final page = await host.search(
            q,
            type: type,
            offset: wireInt(a['offset']).clamp(0, 2000),
            limit: wireInt(a['limit'], 20).clamp(1, SearchCommands.maxLimit),
            urlKey: urlKeyOf(c),
          );
          if (page == null) {
            return const CommandResult.error(CompanionCode.noSource);
          }
          return CommandResult.ok({
            'items': entriesToWire(page.items),
            if (page.more) 'more': true,
          });
        },
      ),
      AppCommand(
        name: SearchCommands.episodes,
        roles: CommandRoles.everyone,
        mutates: false,
        args: const {'show': CommandArg(ArgType.map, required: true, max: 4)},
        run: (c, a) async {
          final show = ShowKey.fromJson(wireMap(a['show']));
          if (show == null) return const CommandResult.error(CommandError.bad);
          final items = await host.episodes(show);
          if (items == null) {
            return const CommandResult.error(CompanionCode.notFound);
          }
          return CommandResult.ok({'items': entriesToWire(items)});
        },
      ),
      AppCommand(
        name: SearchCommands.detail,
        // Mueve la pantalla de la TV: no para una visita.
        roles: CommandRoles.members,
        args: CatalogKey.args,
        run: (c, a) async {
          final key = CatalogKey.fromArgs(a);
          if (key == null) return const CommandResult.error(CommandError.bad);
          final code =
              await host.showDetail(key, urlKeyOf(c), from: c.deviceName);
          return code == SearchCommands.opened
              ? const CommandResult.ok({'code': SearchCommands.opened})
              : CommandResult.error(code);
        },
      ),
    ];
