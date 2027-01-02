import 'dart:async';

import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/groups/group_service.dart';
import 'package:rensi_iptv/utils/credential_scrubber.dart';
import 'package:rensi_iptv/widgets/groups/group_catalog.dart';
import 'package:rensi_iptv/widgets/groups/group_parts.dart';
import 'package:rensi_iptv/widgets/groups/group_scope.dart';

/// Una tarjeta de «De tu grupo»: un título recomendado que SÍ está en mi
/// catálogo.
@immutable
class GroupShelfCard {
  const GroupShelfCard(this.item, this.target);
  final GroupListItem item;
  final GroupTarget target;

  String get key => 'grupo:${item.key}';

  /// Solo para pintar; para abrir, [GroupShelf.open].
  ContentItem get content => target.card;

  /// Apodo de quien lo recomendó, ya saneado.
  String get by => groupNick(item.by);
}

/// La fila «De tu grupo» del Inicio: lo recomendado que se puede abrir en MI
/// proveedor, y cuántos títulos quedan fuera. Se rehace sola cuando cambia la
/// lista del grupo, el catálogo o el control parental.
///
/// Sin servicio inyectado ([GroupScope]) o sin grupo, [visible] es falso y el
/// Inicio no pinta nada: la función nace apagada.
class GroupShelf extends ChangeNotifier {
  GroupShelf({GroupService? service, GroupCatalog? catalog})
      : _fixed = service,
        _fixedCatalog = catalog {
    if (_fixed == null) GroupScope.listenable.addListener(_onScope);
    _subs = [
      EventBus().on<dynamic>('catalogue_changed').listen((_) => load()),
    ];
    _bind();
  }

  /// Cuántas carátulas como mucho; detrás va la tarjeta que abre la lista.
  static const int limit = 12;

  final GroupService? _fixed;
  final GroupCatalog? _fixedCatalog;
  late final List<StreamSubscription<dynamic>> _subs;
  GroupService? _bound;
  bool _disposed = false;
  int _turn = 0;
  String _loadedFor = '\u0000';

  List<GroupShelfCard> cards = const [];

  /// Recomendados que mi proveedor no tiene (sin contar lo que el control
  /// parental no deja asomar).
  int missing = 0;

  /// La lista tiene algo que se pueda enseñar aquí.
  bool get hasList => cards.isNotEmpty || missing > 0;

  GroupService? get service {
    final s = _fixed ?? GroupScope.service;
    return s != null && s.isConfigured && s.hasGroup ? s : null;
  }

  /// Hay grupo, la función está encendida y ya se sabe qué enseñar: la fila
  /// existe (aunque sea solo con la tarjeta que abre la lista). Hasta el
  /// primer cruce con el catálogo no se pinta, para que no nazca diciendo
  /// «Aún no hay recomendaciones» y cambie bajo el foco.
  bool get visible => _ready && service != null;
  bool _ready = false;

  void _onScope() {
    _bind();
    unawaited(load());
  }

  void _bind() {
    final next = _fixed ?? GroupScope.listenable.value;
    if (identical(next, _bound)) return;
    _bound?.removeListener(_onService);
    _bound = next;
    next?.addListener(_onService);
  }

  void _onService() {
    final s = service;
    final signature =
        s == null ? '' : [for (final i in s.list) '${i.key}:${i.by}'].join(',');
    // La fila solo depende de la lista y de si hay grupo: lo demás que cuenta
    // el servicio (estado, quién está) no repinta el Inicio.
    if (signature != _loadedFor || (s != null) != _hadGroup) unawaited(load());
  }

  /// Al volver al Inicio: el PIN o lo oculto pudieron cambiar.
  Future<void> refresh() => load();

  Future<void> load() async {
    final turn = ++_turn;
    if (_fixed == null) await GroupScope.ensure();
    final s = _fixed ?? GroupScope.listenable.value;
    try {
      await s?.load();
    } catch (_) {
      // Sin lo guardado no hay grupo que enseñar.
    }
    final active = service;
    if (active == null) {
      if (_disposed || turn != _turn) return;
      _loadedFor = '';
      _hadGroup = false;
      _publish(const [], 0);
      return;
    }
    final items = active.list;
    final signature = [for (final i in items) '${i.key}:${i.by}'].join(',');
    GroupCross cross;
    var failed = false;
    try {
      cross = await (_fixedCatalog ?? GroupCatalog(active)).crossList(items);
    } catch (e) {
      debugPrint('Grupo: fila de Inicio (${scrubCredentials(e)})');
      // Sin saber qué se puede enseñar, nada; y se vuelve a intentar con el
      // siguiente aviso del servicio o del catálogo.
      cross = GroupCross(hidden: {for (final i in items) i.key});
      failed = true;
    }
    if (_disposed || turn != _turn) return;
    final open = <GroupShelfCard>[];
    var out = 0;
    for (final i in items) {
      if (!cross.shows(i.key)) continue;
      final target = cross.open[i.key];
      if (target == null) {
        // Con el catálogo sin cargar no se sabe si falta: no se cuenta.
        if (cross.known) out++;
      } else if (open.length < limit) {
        open.add(GroupShelfCard(i, target));
      }
    }
    _loadedFor = failed ? '\u0000' : signature;
    _hadGroup = true;
    _ready = true;
    _publish(open, out);
  }

  bool _hadGroup = false;
  String _shown = 'false\u00010';

  /// Avisa solo si cambia lo que se pinta: el Inicio entero se rehace con cada
  /// aviso, y [refresh] se llama cada vez que se vuelve a él (también para
  /// quien no usa grupos).
  void _publish(List<GroupShelfCard> next, int out) {
    final stamp = [
      visible,
      out,
      for (final c in next)
        '${c.key}|${c.by}|${c.target.playlistId}|${c.target.id}|'
            '${c.content.name}|${c.content.imagePath}',
    ].join('\u0001');
    cards = next;
    missing = out;
    if (stamp == _shown) return;
    _shown = stamp;
    notifyListeners();
  }

  /// Abre la ficha de [card] en su lista.
  Future<void> open(BuildContext context, GroupShelfCard card,
      FutureOr<void> Function(ContentItem) onOpen) async {
    final ok = await GroupCatalog.open(card.target, onOpen);
    if (!ok && context.mounted) {
      RensiToast.show(context, context.loc.grp_lista_gone_playlist,
          isError: true);
      unawaited(load());
    }
  }


  /// Rótulo de la tarjeta final: lo que falta, o el camino a la lista.
  String tileLabel(BuildContext context) {
    final loc = context.loc;
    if (missing > 0) return loc.grp_fila_missing(missing);
    return cards.isEmpty ? loc.grp_lista_empty_title : loc.grp_fila_see_all;
  }

  @override
  void dispose() {
    _disposed = true;
    if (_fixed == null) GroupScope.listenable.removeListener(_onScope);
    _bound?.removeListener(_onService);
    for (final s in _subs) {
      s.cancel();
    }
    super.dispose();
  }
}

/// La tarjeta que cierra «De tu grupo»: «No está en tu proveedor (3)» o el
/// camino a la lista entera. Del tamaño de una carátula; nunca un hueco vacío.
class GroupShelfTile extends StatelessWidget {
  const GroupShelfTile({
    super.key,
    required this.label,
    required this.onTap,
    required this.width,
    required this.height,
    this.node,
    this.reveal = const RensiReveal.minimal(),
  });

  final String label;
  final VoidCallback onTap;
  final double width, height;
  final FocusNode? node;
  final RensiReveal reveal;

  @override
  Widget build(BuildContext context) {
    final t = RensiType.of(context);
    final c = RensiColors.of(context);
    return RensiFocusable(
      key: const ValueKey('f:home:grupo:lista'),
      focusNode: node,
      kind: RensiFocusKind.ring,
      reveal: reveal,
      onPressed: onTap,
      semanticLabel: '${context.loc.grp_lista_title}, $label',
      child: Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          color: c.surface2,
          borderRadius: RensiRadius.imageAll,
        ),
        padding: const EdgeInsets.all(RensiSpace.s2),
        child: ExcludeSemantics(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(RensiIcons.chevronEnd, size: 28, color: c.text2),
              const SizedBox(height: RensiSpace.s2),
              Text(label,
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: t.bodyStrong.copyWith(color: c.text)),
            ],
          ),
        ),
      ),
    );
  }
}
