import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/redesign/search_redesign.dart';
import 'package:rensi_iptv/screens/groups_content/group_activity_screen.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/groups/group_backend.dart';
import 'package:rensi_iptv/services/groups/group_service.dart';
import 'package:rensi_iptv/utils/adult_content.dart';
import 'package:rensi_iptv/utils/credential_scrubber.dart';
import 'package:rensi_iptv/utils/navigate_by_content_type.dart';
import 'package:rensi_iptv/widgets/groups/group_catalog.dart';
import 'package:rensi_iptv/widgets/groups/group_parts.dart';
import 'package:rensi_iptv/widgets/groups/group_pin_watch.dart';
import 'package:rensi_iptv/widgets/groups/group_scope.dart';
import 'package:rensi_iptv/widgets/groups/group_status.dart';
import 'package:rensi_iptv/widgets/parental_pin_dialog.dart';

/// «Lista del grupo» a pantalla completa. El servicio llega por parámetro.
class GroupListScreen extends StatelessWidget {
  const GroupListScreen({
    super.key,
    required this.service,
    this.catalog,
    this.onOpen,
    this.onInvite,
    this.askPin = showParentalPinDialog,
  });

  final GroupService service;
  final GroupCatalog? catalog;

  /// Como la actividad: lo que recomiendan los demás no se enseña sin el PIN
  /// parental, se abra desde donde se abra (Inicio, una ficha, «Mi grupo»).
  final Future<bool> Function(BuildContext) askPin;

  /// Abre un título de mi catálogo. Por defecto, su ficha.
  final FutureOr<void> Function(ContentItem)? onOpen;

  /// «Invitar» del estado «solo estás tú». Sin él, el botón es «Volver».
  final VoidCallback? onInvite;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: service,
        builder: (context, _) => GroupPage(
          title: context.loc.grp_lista_title,
          subtitle: groupSafe(service.membership?.name ?? '', 40),
          child: GroupPinGate(
            askPin: askPin,
            title: context.loc.grp_lista_title,
            message: context.loc.grupos_list_pin_body,
            child: GroupListView(
              service: service,
              catalog: catalog,
              onOpen: onOpen,
              onInvite: onInvite,
            ),
          ),
        ),
      );
}

enum _Pick { open, search, remove }

/// El cuerpo de «Lista del grupo», para incrustarlo en «Mi grupo» o usarlo en
/// [GroupListScreen]. Arriba lo que se puede abrir en MI proveedor; el resto,
/// plegado en «No está en tu proveedor (n)». OK sobre un título abre sus
/// acciones: «Abrir», «La vi», «Me apunto», «Quitar de la lista».
class GroupListView extends StatefulWidget {
  const GroupListView({
    super.key,
    required this.service,
    this.catalog,
    this.onOpen,
    this.onInvite,
    this.onLeave,
    this.syncOnOpen = true,
  });

  final GroupService service;
  final GroupCatalog? catalog;
  final FutureOr<void> Function(ContentItem)? onOpen;
  final VoidCallback? onInvite;

  /// «Volver» de los estados sin nada que hacer. Por defecto cierra la ruta.
  final VoidCallback? onLeave;

  /// Pide UNA sincronización al abrir (nunca con la cuota agotada).
  final bool syncOnOpen;

  @override
  State<GroupListView> createState() => _GroupListViewState();
}

class _GroupListViewState extends State<GroupListView> {
  late GroupCatalog _catalog;
  GroupCross? _cross;
  String _crossedFor = '\u0000';
  int _crossing = 0;
  bool _expanded = false;
  final _nodes = <String, FocusNode>{};
  StreamSubscription<dynamic>? _catalogueSub;

  GroupService get _service => widget.service;

  @override
  void initState() {
    super.initState();
    _catalog = widget.catalog ?? GroupCatalog(_service);
    _service.addListener(_onService);
    GroupScope.enter();
    // Al llegar catálogo nuevo, lo que «no estaba» puede estar.
    _catalogueSub = EventBus()
        .on<dynamic>('catalogue_changed')
        .listen((_) => _crossNow(force: true));
    // Si el PIN parental se cierra con la lista abierta, lo que no tengo deja
    // de nombrarse y lo bloqueado deja de asomar.
    _pin = GroupPinWatch(() => unawaited(_crossNow(force: true)));
    unawaited(_start());
  }

  GroupPinWatch? _pin;

  @override
  void didUpdateWidget(GroupListView old) {
    super.didUpdateWidget(old);
    if (old.service != _service) {
      old.service.removeListener(_onService);
      _service.addListener(_onService);
    }
    if (old.service != _service || old.catalog != widget.catalog) {
      _catalog = widget.catalog ?? GroupCatalog(_service);
      unawaited(_crossNow(force: true));
    }
  }

  @override
  void dispose() {
    GroupScope.leave();
    _pin?.dispose();
    _service.removeListener(_onService);
    _catalogueSub?.cancel();
    for (final n in _nodes.values) {
      n.dispose();
    }
    super.dispose();
  }

  Future<void> _start() async {
    try {
      await _service.load();
    } catch (_) {
      // Sin poder leer lo guardado se enseña «sin grupo».
    }
    await _crossNow(force: true);
    _known ??= {for (final i in _service.list) i.key};
    if (!mounted || !widget.syncOnOpen) return;
    // Como mucho una al abrir, espaciada y dentro del presupuesto del día.
    // Aquí no hay «Reintentar».
    GroupStatus.syncOnOpen(_service);
  }

  void _onService() {
    if (!mounted) return;
    _announceNew();
    setState(() {});
    unawaited(_crossNow());
  }

  /// Claves que ya estaban: lo que llegue después se anuncia en voz.
  Set<String>? _known;

  /// Con lector de pantalla, una recomendación que llega con la lista abierta
  /// se dice sola: no hay otro aviso (ni sonido, ni color).
  void _announceNew() {
    final items = _service.list;
    final before = _known;
    _known = {for (final i in items) i.key};
    if (before == null || !_service.hasGroup) return;
    final me = _service.membership?.nick;
    final fresh = [
      for (final i in items)
        if (!before.contains(i.key) &&
            i.by != me &&
            i.by.isNotEmpty &&
            (_cross?.shows(i.key) ?? true) &&
            !isAdultTitle(i.title))
          i,
    ];
    if (fresh.isEmpty) return;
    final i = fresh.first;
    SemanticsService.announce(
      context.loc.grp_lista_new(groupNick(i.by), _titleOf(i, 60)),
      Directionality.of(context),
    );
  }

  static String _signature(List<GroupListItem> items) =>
      [for (final i in items) i.key].join(',');

  Future<void> _crossNow({bool force = false}) async {
    final items = _service.list;
    final signature = _signature(items);
    if (!force && signature == _crossedFor) return;
    _crossedFor = signature;
    final turn = ++_crossing;
    GroupCross cross;
    try {
      cross = await _catalog.crossList(items);
    } catch (e) {
      debugPrint('Grupo: cruce con el catálogo (${scrubCredentials(e)})');
      // Sin saber qué se puede enseñar, nada del catálogo ni de la lista.
      cross = GroupCross(hidden: {for (final i in items) i.key});
    }
    if (!mounted || turn != _crossing) return;
    setState(() => _cross = cross);
  }

  void _leave() {
    final leave = widget.onLeave;
    if (leave != null) return leave();
    Navigator.of(context).maybePop();
  }

  FocusNode _node(String key) =>
      _nodes[key] ??= FocusNode(debugLabel: 'grupo:lista:$key');

  void _toast(String message, {bool error = false}) {
    if (!mounted) return;
    RensiToast.show(context, message,
        isError: error, icon: error ? null : RensiIcons.check);
  }

  // ── Acciones de un título ────────────────────────────────────────────────

  Future<void> _mark(GroupListItem item, GroupMark mark) async {
    try {
      // Pulsar la que ya está puesta la quita.
      await _service.setMark(item.key, item.mine == mark ? null : mark);
    } catch (e) {
      debugPrint('Grupo: marca (${scrubCredentials(e)})');
      if (!mounted) return;
      _toast(context.loc.grp_lista_mark_failed, error: true);
    }
  }

  /// Con el PIN parental cerrado, lo que no está en mi catálogo no se nombra.
  bool _named(GroupListItem i) => _cross?.namesOf(i.key) ?? false;

  String _titleOf(GroupListItem i, [int max = 120]) => _named(i)
      ? groupSafe(i.title, max)
      : context.loc.grupos_title_unlisted;

  Future<void> _openItem(GroupListItem item, GroupTarget? target) async {
    final loc = context.loc;
    final title = _titleOf(item);
    final named = _named(item);
    final pick = await showRensiPanel<_Pick>(
      context,
      title: title,
      builder: (context) => ListenableBuilder(
        listenable: _service,
        builder: (context, _) {
          // La fila viva: las marcas cambian con el panel abierto.
          final now = _service.list
                  .where((i) => i.key == item.key)
                  .firstOrNull ??
              item;
          final c = RensiColors.of(context);
          final t = RensiType.of(context);
          return ListView(
            shrinkWrap: true,
            padding: EdgeInsets.zero,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
                child: Text(
                  [
                    if (target == null)
                      (_cross?.known ?? true)
                          ? loc.grp_lista_not_here_body
                          : loc.grp_lista_checking,
                    ..._who(loc, now),
                  ].join('\n'),
                  style: t.label.copyWith(color: c.text2),
                ),
              ),
              if (target != null)
                RensiListRow(
                  key: const ValueKey('f:grp:titulo:abrir'),
                  title: loc.grp_lista_open,
                  icon: RensiIcons.play,
                  autofocus: true,
                  onPressed: () => Navigator.of(context).pop(_Pick.open),
                ),
              RensiListRow.toggle(
                key: const ValueKey('f:grp:titulo:vista'),
                title: loc.grp_lista_seen,
                icon: RensiIcons.watched,
                autofocus: target == null,
                on: now.mine == GroupMark.seen,
                onChanged: (_) => _mark(now, GroupMark.seen),
              ),
              RensiListRow.toggle(
                key: const ValueKey('f:grp:titulo:apunto'),
                title: loc.grp_lista_joining,
                icon: RensiIcons.add,
                on: now.mine == GroupMark.joining,
                onChanged: (_) => _mark(now, GroupMark.joining),
              ),
              // Buscarlo sería escribir su nombre.
              if (target == null && named)
                RensiListRow(
                  key: const ValueKey('f:grp:titulo:buscar'),
                  title: loc.grp_lista_search,
                  icon: RensiIcons.search,
                  chevron: true,
                  onPressed: () => Navigator.of(context).pop(_Pick.search),
                ),
              RensiListRow(
                key: const ValueKey('f:grp:titulo:quitar'),
                title: loc.grp_lista_remove,
                icon: RensiIcons.delete,
                destructive: true,
                onPressed: () => Navigator.of(context).pop(_Pick.remove),
              ),
            ],
          );
        },
      ),
    );
    if (!mounted || pick == null) return;
    switch (pick) {
      case _Pick.open:
        await _open(target!);
      case _Pick.search:
        await Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) => SearchRedesign(
            onOpen: (it) => navigateByContentType(context, it),
            initialQuery: title,
          ),
        ));
        if (mounted) unawaited(_crossNow(force: true));
      case _Pick.remove:
        await _remove(item);
    }
  }

  Future<void> _open(GroupTarget target) async {
    final open = widget.onOpen ??
        (ContentItem it) => navigateByContentType(context, it);
    final ok = await GroupCatalog.open(target, open);
    if (!mounted) return;
    if (!ok) _toast(context.loc.grp_lista_gone_playlist, error: true);
    // Al volver pudo cambiar el PIN o lo oculto.
    unawaited(_crossNow(force: true));
  }

  Future<void> _remove(GroupListItem item) async {
    final loc = context.loc;
    final ok = await showRensiDialog<bool>(
      context,
      title: loc.grp_lista_remove_q(_titleOf(item, 60)),
      message: loc.grp_lista_remove_body,
      actions: [
        RensiDialogAction(label: loc.cancel, value: false, autofocus: true),
        RensiDialogAction(
            label: loc.grp_lista_remove,
            value: true,
            style: RensiButtonStyle.destructive),
      ],
    );
    if (ok != true || !mounted) return;
    // El foco pasa al vecino: la fila enfocada va a desaparecer.
    final keys = _visibleKeys();
    final at = keys.indexOf(item.key);
    final next = at < 0 || keys.length < 2
        ? null
        : keys[at + 1 < keys.length ? at + 1 : at - 1];
    try {
      await _service.removeFromList(item.key);
    } catch (e) {
      debugPrint('Grupo: quitar de la lista (${scrubCredentials(e)})');
      _toast(loc.grp_rec_failed, error: true);
      return;
    }
    if (!mounted) return;
    if (next != null) _node(next).requestFocus();
    _toast(loc.grp_rec_removed);
  }

  // ── Qué se pinta ─────────────────────────────────────────────────────────

  List<String> _who(AppLocalizations loc, GroupListItem i) {
    final seen = [for (final n in i.seenBy) groupNick(n)];
    final joining = [for (final n in i.joining) groupNick(n)];
    return [
      if (i.mine == GroupMark.seen) loc.grp_lista_mine_seen,
      if (i.mine == GroupMark.joining) loc.grp_lista_mine_joining,
      if (seen.isNotEmpty) loc.grp_lista_seen_by(seen.length, seen.join(', ')),
      if (joining.isNotEmpty)
        loc.grp_lista_joining_by(joining.length, joining.join(', ')),
    ];
  }

  ({List<GroupListItem> open, List<GroupListItem> missing}) _split() {
    final cross = _cross ?? const GroupCross();
    final open = <GroupListItem>[], missing = <GroupListItem>[];
    for (final i in _service.list) {
      if (!cross.shows(i.key)) continue;
      // Con el catálogo aún sin cargar no se sabe qué falta: nada se pliega
      // bajo «No está en tu proveedor».
      (!cross.known || cross.open.containsKey(i.key) ? open : missing).add(i);
    }
    return (open: open, missing: missing);
  }

  List<String> _visibleKeys() {
    final s = _split();
    return [
      for (final i in s.open) i.key,
      if (_expanded)
        for (final i in s.missing) i.key,
    ];
  }

  Widget _row(GroupListItem i, GroupTarget? target, {bool autofocus = false}) {
    final loc = context.loc;
    final by = groupNick(i.by);
    final who = _who(loc, i);
    final named = _named(i);
    return RensiListRow(
      key: ValueKey('f:grp:lista:${i.key}'),
      focusNode: _node(i.key),
      autofocus: autofocus,
      leading: GroupThumb(
          title: named ? groupSafe(i.title) : '',
          tmdbPoster: named ? i.poster : '',
          fallback: target?.image),
      title: _titleOf(i),
      subtitle: [
        [
          if (by.isNotEmpty) loc.grp_fila_by(by),
          if (i.year != null && named) '${i.year}',
          i.isShow ? loc.grp_lista_series : loc.grp_lista_movie,
          if (target == null && (_cross?.known ?? true)) loc.grp_lista_not_here,
        ].join(' · '),
        if (who.isNotEmpty) who.join(' · '),
      ].join('\n'),
      subtitleLines: 2,
      largeSubtitle: true,
      chevron: true,
      onPressed: () => _openItem(i, target),
    );
  }

  Widget _state({
    required String title,
    required String message,
    String? action,
    VoidCallback? onAction,
    IconData icon = RensiIcons.empty,
  }) =>
      Column(
        children: [
          GroupStatusBanner(service: _service),
          Expanded(
            child: RensiStateView.empty(
              icon: icon,
              title: title,
              message: message,
              actionLabel: action ?? context.loc.grp_back,
              onAction: onAction ?? _leave,
            ),
          ),
        ],
      );

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    if (!_service.hasGroup) {
      final ended = _service.ended;
      if (ended != null) {
        return _state(
          icon: RensiIcons.info,
          title: ended == GroupError.gone
              ? loc.grp_fin_gone
              : loc.grp_fin_expelled,
          message: loc.grp_sin_grupo_body,
        );
      }
      return _state(
          title: loc.grp_sin_grupo_title, message: loc.grp_sin_grupo_body);
    }
    if (_cross == null) return GroupLoading(label: loc.grp_estado_updating);
    final s = _split();
    if (s.open.isEmpty && s.missing.isEmpty) {
      // Solo yo: la lista vacía se explica de otra manera.
      if (_service.members.length <= 1) {
        return _state(
          icon: RensiIcons.person,
          title: loc.grp_lista_solo_title,
          message: loc.grp_lista_solo_body,
          action: widget.onInvite == null ? null : loc.grp_lista_solo_action,
          onAction: widget.onInvite,
        );
      }
      return _state(
          title: loc.grp_lista_empty_title, message: loc.grp_lista_empty_body);
    }
    if (s.open.isEmpty && !_expanded) {
      return _state(
        title: loc.grp_lista_none_title,
        message: loc.grp_lista_none_body(s.missing.length),
        action: loc.grp_lista_none_action,
        onAction: () => setState(() => _expanded = true),
      );
    }
    final m = RensiMetrics.of(context);
    final cross = _cross!;
    // Perezosa: la lista admite 500 títulos, cada uno con su carátula.
    final fold = s.missing.isNotEmpty;
    final gap = fold && s.open.isNotEmpty;
    final head = cross.known ? 1 : 2;
    final foldAt = head + s.open.length + (gap ? 1 : 0);
    final count = !fold
        ? head + s.open.length
        : foldAt + 1 + (_expanded ? s.missing.length : 0);
    Widget inset(Widget child) => Padding(
        padding: EdgeInsets.symmetric(horizontal: m.marginH), child: child);
    return ListView.builder(
      padding: EdgeInsets.only(bottom: m.marginV + 6),
      itemCount: count,
      itemBuilder: (context, n) {
        if (n == 0) return GroupStatusBanner(service: _service);
        if (n == 1 && !cross.known) {
          return Padding(
            padding:
                EdgeInsets.fromLTRB(m.marginH, 0, m.marginH, RensiSpace.s3),
            child: Semantics(
              liveRegion: true,
              container: true,
              child: Text(
                loc.grp_lista_checking,
                key: const ValueKey('grp:lista:comprobando'),
                style: RensiType.of(context)
                    .body
                    .copyWith(color: RensiColors.of(context).text2),
              ),
            ),
          );
        }
        final at = n - head;
        if (at < s.open.length) {
          final i = s.open[at];
          return inset(_row(i, cross.open[i.key], autofocus: at == 0));
        }
        if (gap && n == foldAt - 1) {
          return const SizedBox(height: RensiSpace.s4);
        }
        if (n == foldAt) {
          return inset(Semantics(
            expanded: _expanded,
            child: RensiListRow(
              key: const ValueKey('f:grp:lista:faltan'),
              title: loc.grp_fila_missing(s.missing.length),
              icon: _expanded ? RensiIcons.chevronUp : RensiIcons.chevronDown,
              autofocus: s.open.isEmpty,
              onPressed: () => setState(() => _expanded = !_expanded),
            ),
          ));
        }
        return inset(_row(s.missing[n - foldAt - 1], null));
      },
    );
  }
}
