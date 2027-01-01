// Buscar en el catálogo de la TV desde el móvil, elegir episodio y abrir una
// ficha en la TV. Abrir para verlo es `item.open` (handoff_commands.dart) con
// la referencia que devuelve la búsqueda.
//
// Busca la TV en SU catálogo: el móvil no necesita la lista ni se conecta al
// proveedor. Lo que el control parental oculta no sale.
//
// Dart puro (sin Flutter).
import '../../cast/cast_handoff.dart';
import '../../cast/cast_protocol_v2.dart';
import '../app_commands.dart';
import '../provider_gate.dart';
import 'companion_commands.dart';

export '../provider_gate.dart';

/// Una página de resultados.
class SearchPage {
  const SearchPage(this.items, {this.more = false});
  final List<CatalogEntry> items;
  final bool more;
}

/// El tope de consultas al proveedor no deja contestar ahora (`rate`).
class ProviderLimited implements Exception {
  const ProviderLimited();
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
  ///
  /// [session] dice quién pregunta: lo que haya que pedir al proveedor para
  /// contestar va con tope por quien pregunta ([ProviderGate]).
  Future<List<CatalogEntry>?> episodes(ShowKey show, {String session = ''});

  /// «Ver en la TV»: abre [ref] aquí, sustituyendo lo que hubiera. Devuelve
  /// `opened` o por qué no (`parental`, `not_found`, `no_source`,
  /// `other_source`, `rejected`).
  Future<String> watch(
    HandoffRef ref, {
    required int posMs,
    required String Function(String url) urlKey,
    String from = '',
    String session = '',
  });

  /// Abre en la TV la ficha de [key]. Devuelve `opened` o un código de
  /// [CompanionCode] (`not_found`, `parental`, `in_player`, `no_source`), o
  /// `rate` si abrirla haría preguntar al proveedor por encima del tope.
  Future<String> showDetail(
      CatalogKey key, String Function(String url) urlKey,
      {String from = '', String session = ''});
}

abstract final class SearchCommands {
  /// `{q, type, offset?, limit?}` → `{items, more}` · error `no_source`.
  static const query = 'search.query';

  /// `{show:{sid,src}}` → `{items}` · error `not_found`.
  static const episodes = 'search.episodes';

  /// `{ref}` o `{show}` → `{code: opened}` · error `not_found`, `parental`,
  /// `in_player`, `no_source`.
  static const detail = 'item.detail';

  /// «Ver en la TV»: `{ref, pos?}` → `{code: opened}` · error `parental`,
  /// `no_source`, `other_source`, `not_found`, `rejected`, `busy`. Hace lo
  /// mismo que `item.open`, con el interruptor de «Conectar el móvil».
  static const watch = 'item.watch';

  static const names = [query, episodes, detail, watch];

  static const types = {CatalogEntry.vod, CatalogEntry.show, CatalogEntry.live};
  static const maxLimit = 40;
  static const opened = 'opened';
}

List<AppCommand> searchCommands(SearchHost host) {
  // De una en una: dos a la vez dejarían dos reproductores (dos conexiones).
  var opening = false;
  return [
      AppCommand(
        name: SearchCommands.watch,
        roles: CommandRoles.everyone,
        args: const {
          'ref': CommandArg(ArgType.map, required: true, max: 16),
          'pos': CommandArg(ArgType.integer),
        },
        run: (c, a) async {
          final ref = HandoffRef.fromJson(wireMap(a['ref']));
          if (ref == null) return const CommandResult.error(CommandError.bad);
          if (opening) return const CommandResult.error(HandoffCode.busy);
          opening = true;
          try {
            final code = await host.watch(ref,
                posMs: wireInt(a['pos']).clamp(0, 1 << 40),
                urlKey: urlKeyOf(c),
                from: c.deviceName,
                session: sessionOf(c));
            return code == SearchCommands.opened
                ? const CommandResult.ok({'code': SearchCommands.opened})
                : CommandResult.error(code);
          } finally {
            opening = false;
          }
        },
      ),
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
          final List<CatalogEntry>? items;
          try {
            items = await host.episodes(show, session: sessionOf(c));
          } on ProviderLimited {
            // No es «sin episodios»: es «ahora no se puede preguntar».
            return const CommandResult.error(CommandError.rate);
          }
          if (items == null) {
            return const CommandResult.error(CompanionCode.notFound);
          }
          return CommandResult.ok({'items': entriesToWire(items)});
        },
      ),
      // Mueve la pantalla de la TV: no para una visita.
      AppCommand(
        name: SearchCommands.detail,
        roles: CommandRoles.members,
        args: CatalogKey.args,
        run: (c, a) async {
          final key = CatalogKey.fromArgs(a);
          if (key == null) return const CommandResult.error(CommandError.bad);
          // Lo que la TV pregunta al que está delante no se tapa con una ficha.
          if (TvOnlyPrompts.active) {
            return const CommandResult.error(HandoffCode.busy);
          }
          final code = await host.showDetail(key, urlKeyOf(c),
              from: c.deviceName, session: sessionOf(c));
          return code == SearchCommands.opened
              ? const CommandResult.ok({'code': SearchCommands.opened})
              : CommandResult.error(code);
        },
      ),
    ];
}
