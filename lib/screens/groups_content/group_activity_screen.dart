import 'dart:async';

import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/redesign/search_redesign.dart';
import 'package:rensi_iptv/services/groups/group_backend.dart';
import 'package:rensi_iptv/services/groups/group_service.dart';
import 'package:rensi_iptv/services/groups/group_store.dart';
import 'package:rensi_iptv/services/trakt/trakt_models.dart';
import 'package:rensi_iptv/utils/credential_scrubber.dart';
import 'package:rensi_iptv/utils/navigate_by_content_type.dart';
import 'package:rensi_iptv/widgets/groups/group_catalog.dart';
import 'package:rensi_iptv/widgets/groups/group_parts.dart';
import 'package:rensi_iptv/widgets/groups/group_pin_watch.dart';
import 'package:rensi_iptv/widgets/groups/group_scope.dart';
import 'package:rensi_iptv/widgets/groups/group_status.dart';
import 'package:rensi_iptv/widgets/parental_pin_dialog.dart';

/// «45 % visto», «Ya la terminó» o nada si no se sabe.
String? groupProgressText(AppLocalizations loc, GroupActivity a) {
  if (a.watched) return loc.grp_act_watched;
  final total = a.duration.inMilliseconds;
  if (total <= 0) return null;
  final percent =
      (a.position.inMilliseconds * 100 / total).round().clamp(0, 100);
  return loc.grp_act_percent(percent);
}

/// «T1 E3» de una clave de episodio; null si es una película.
String? groupEpisodeText(AppLocalizations loc, String key) {
  final ref = TraktRef.fromKey(key);
  return ref == null || ref.kind == TraktKind.movie
      ? null
      : loc.nav_season_episode(ref.season, ref.number);
}

/// «Actividad del grupo»: una fila por persona con lo último que ha visto, y
/// OK abre su actividad. Solo cine y series; nunca cuándo se conectó nadie.
/// Si hay PIN parental, se pide al entrar.
class GroupActivityScreen extends StatelessWidget {
  const GroupActivityScreen({
    super.key,
    required this.service,
    this.catalog,
    this.onOpen,
    this.askPin = showParentalPinDialog,
  });

  final GroupService service;
  final GroupCatalog? catalog;
  final FutureOr<void> Function(ContentItem)? onOpen;

  /// Cierto si se puede pasar: no hay PIN, ya se dio, o se acaba de dar.
  final Future<bool> Function(BuildContext) askPin;

  @override
  Widget build(BuildContext context) => GroupPage(
        title: context.loc.grp_act_title,
        subtitle: groupSafe(service.membership?.name ?? '', 40),
        child: GroupPinGate(
          askPin: askPin,
          child: GroupActivityView(
            service: service,
            catalog: catalog,
            onOpen: onOpen,
          ),
        ),
      );
}

/// Pide el PIN parental antes de enseñar [child]. Sin PIN puesto no pregunta.
/// Si se cancela, no se ve nada de nadie: texto y dos salidas.
class GroupPinGate extends StatefulWidget {
  const GroupPinGate({
    super.key,
    required this.child,
    this.askPin = showParentalPinDialog,
    this.title,
    this.message,
  });

  /// Lo que se dice con el PIN sin dar. Por defecto, lo de la actividad.
  final String? title, message;

  final Widget child;
  final Future<bool> Function(BuildContext) askPin;

  @override
  State<GroupPinGate> createState() => _GroupPinGateState();
}

class _GroupPinGateState extends State<GroupPinGate> {
  bool? _allowed;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _ask());
  }

  Future<void> _ask() async {
    if (!mounted) return;
    bool ok;
    try {
      ok = await widget.askPin(context);
    } catch (_) {
      ok = false; // sin poder comprobarlo, cerrado
    }
    if (mounted) setState(() => _allowed = ok);
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    return switch (_allowed) {
      true => widget.child,
      null => GroupLoading(label: loc.grp_estado_updating),
      false => RensiStateView.empty(
          icon: RensiIcons.lock,
          title: widget.title ?? loc.grp_act_title,
          message: widget.message ?? loc.grp_act_pin_body,
          actionLabel: loc.grp_act_pin_action,
          onAction: () {
            setState(() => _allowed = null);
            unawaited(_ask());
          },
          secondaryLabel: loc.grp_back,
          onSecondary: () => Navigator.of(context).maybePop(),
        ),
    };
  }
}

/// El cuerpo de «Actividad del grupo», incrustable en «Mi grupo».
class GroupActivityView extends StatefulWidget {
  const GroupActivityView({
    super.key,
    required this.service,
    this.catalog,
    this.onOpen,
    this.onLeave,
    this.syncOnOpen = true,
  });

  final GroupService service;
  final GroupCatalog? catalog;
  final FutureOr<void> Function(ContentItem)? onOpen;
  final VoidCallback? onLeave;
  final bool syncOnOpen;

  @override
  State<GroupActivityView> createState() => _GroupActivityViewState();
}

class _GroupActivityViewState extends State<GroupActivityView> {
  GroupService get _service => widget.service;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _service.addListener(_onService);
    GroupScope.enter();
    unawaited(_start());
  }

  @override
  void didUpdateWidget(GroupActivityView old) {
    super.didUpdateWidget(old);
    if (old.service != _service) {
      old.service.removeListener(_onService);
      _service.addListener(_onService);
    }
  }

  @override
  void dispose() {
    GroupScope.leave();
    _service.removeListener(_onService);
    super.dispose();
  }

  Future<void> _start() async {
    try {
      await _service.load();
    } catch (_) {
      // Se enseña «sin grupo».
    }
    if (!mounted) return;
    setState(() => _loaded = true);
    unawaited(_count(force: true));
    if (widget.syncOnOpen) GroupStatus.syncOnOpen(_service);
  }

  void _onService() {
    if (!mounted) return;
    setState(() {});
    unawaited(_count());
  }

  void _leave() {
    final leave = widget.onLeave;
    if (leave != null) return leave();
    Navigator.of(context).maybePop();
  }

  Widget _state(String title, String message,
          {IconData icon = RensiIcons.empty}) =>
      Column(children: [
        GroupStatusBanner(service: _service),
        Expanded(
          child: RensiStateView.empty(
            icon: icon,
            title: title,
            message: message,
            actionLabel: context.loc.grp_back,
            onAction: _leave,
          ),
        ),
      ]);

  /// Lo último que se sabe de [m], en una línea.
  String _summary(AppLocalizations loc, GroupMember m) {
    if (m.state == GroupPeerState.newer) {
      return loc.grp_act_newer(groupNick(m.name));
    }
    if (m.state == GroupPeerState.damaged) {
      return loc.grp_act_damaged(groupNick(m.name));
    }
    if (!m.share) {
      return m.isMe
          ? loc.grp_act_paused_me
          : loc.grp_act_paused(groupNick(m.name));
    }
    // Solo lo que se enseña al entrar: lo que el control parental de este
    // aparato esconde no se cuenta.
    final shown = _counts[m.id];
    if (shown == null) return loc.grp_estado_updating;
    if (shown == 0) {
      return m.isMe
          ? loc.grp_act_mine_empty_title
          : loc.grp_act_empty_title(groupNick(m.name));
    }
    return loc.grp_act_count(shown);
  }

  /// Miembro → cuántos títulos suyos se pueden enseñar aquí.
  final _counts = <String, int>{};
  String _countedFor = '\u0000';
  int _counting = 0;

  Future<void> _count({bool force = false}) async {
    final members = _service.hasGroup ? _service.members : const <GroupMember>[];
    final all = {
      for (final m in members)
        if (m.share && m.state == GroupPeerState.ok) m.id: _service.activityOf(m.id),
    };
    final signature = [
      for (final e in all.entries)
        '${e.key}=${[for (final a in e.value) a.key].join(',')}',
    ].join(';');
    if (!force && signature == _countedFor) return;
    _countedFor = signature;
    final turn = ++_counting;
    final catalog = widget.catalog ?? GroupCatalog(_service);
    final next = <String, int>{};
    for (final e in all.entries) {
      try {
        final cross = await catalog.crossActivity(e.value);
        next[e.key] = e.value.where((a) => cross.shows(a.key)).length;
      } catch (err) {
        debugPrint('Grupo: resumen de actividad (${scrubCredentials(err)})');
        next[e.key] = 0; // sin saber qué se puede enseñar, nada
      }
    }
    if (!mounted || turn != _counting) return;
    setState(() {
      _counts
        ..clear()
        ..addAll(next);
    });
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    if (!_loaded) return GroupLoading(label: loc.grp_estado_updating);
    if (!_service.hasGroup) {
      final ended = _service.ended;
      return _state(
        ended == GroupError.gone
            ? loc.grp_fin_gone
            : ended != null
                ? loc.grp_fin_expelled
                : loc.grp_sin_grupo_title,
        loc.grp_sin_grupo_body,
        icon: ended == null ? RensiIcons.empty : RensiIcons.info,
      );
    }
    final members = _service.members;
    final others = [for (final m in members) if (!m.isMe) m];
    if (others.isEmpty) {
      return _state(loc.grp_lista_solo_title, loc.grp_lista_solo_body,
          icon: RensiIcons.person);
    }
    final nobody = others.every((m) =>
        m.state == GroupPeerState.ok &&
        (!m.share || _counts[m.id] == 0));
    final m = RensiMetrics.of(context);
    final c = RensiColors.of(context);
    final t = RensiType.of(context);
    return ListView(
      padding: EdgeInsets.only(bottom: m.marginV + 6),
      children: [
        GroupStatusBanner(service: _service),
        if (nobody)
          Padding(
            padding: EdgeInsets.fromLTRB(
                m.marginH, 0, m.marginH, RensiSpace.s3),
            child: Semantics(
              container: true,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(loc.grp_act_nobody_title,
                      style: t.heading.copyWith(color: c.text)),
                  const SizedBox(height: RensiSpace.s1),
                  Text(loc.grp_act_nobody_body,
                      style: t.body.copyWith(color: c.text2)),
                ],
              ),
            ),
          ),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: m.marginH),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Los demás primero: a eso se viene. Yo al final, para ver qué
              // ven de mí.
              for (final (n, p) in [...others, members.first].indexed)
                RensiListRow(
                  key: ValueKey('f:grp:miembro:${p.id}'),
                  autofocus: n == 0,
                  leading: _Initial(p.isMe ? loc.grp_act_me : p.name),
                  title: p.isMe
                      ? loc.grp_act_me
                      : p.devices.length > 1
                          ? loc.grp_act_devices(
                              p.devices.length, groupNick(p.name))
                          : groupNick(p.name),
                  subtitle: _summary(loc, p),
                  subtitleLines: 2,
                  largeSubtitle: true,
                  chevron: true,
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => GroupMemberActivityScreen(
                        service: _service,
                        memberId: p.id,
                        catalog: widget.catalog,
                        onOpen: widget.onOpen,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// La inicial de un miembro. No hay avatares ni colores por persona: nada
/// depende del color.
class _Initial extends StatelessWidget {
  const _Initial(this.name);
  final String name;

  @override
  Widget build(BuildContext context) {
    final c = RensiColors.of(context);
    final clean = groupNick(name);
    final letter = clean.isEmpty
        ? '?'
        : String.fromCharCodes(clean.runes.take(1)).toUpperCase();
    return ExcludeSemantics(
      child: Container(
        width: 40,
        height: 40,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: c.surface3, shape: BoxShape.circle),
        child: Text(letter,
            style: RensiType.of(context).bodyStrong.copyWith(color: c.text)),
      ),
    );
  }
}

enum _Do { follow, open, undo, search, hide }

/// La actividad de UNA persona, y desde ella «Seguir donde lo dejó {nombre}»,
/// título a título y con deshacer. Nada de otros llega solo a mi «Seguir
/// viendo».
class GroupMemberActivityScreen extends StatefulWidget {
  const GroupMemberActivityScreen({
    super.key,
    required this.service,
    required this.memberId,
    this.catalog,
    this.onOpen,
  });

  final GroupService service;
  final String memberId;
  final GroupCatalog? catalog;
  final FutureOr<void> Function(ContentItem)? onOpen;

  @override
  State<GroupMemberActivityScreen> createState() =>
      _GroupMemberActivityScreenState();
}

class _GroupMemberActivityScreenState
    extends State<GroupMemberActivityScreen> {
  late final GroupCatalog _catalog =
      widget.catalog ?? GroupCatalog(widget.service);
  GroupCross? _cross;
  String _crossedFor = '\u0000';
  int _crossing = 0;

  /// El nombre se recuerda: si la persona sale, aún se puede decir quién era.
  String _name = '';

  GroupService get _service => widget.service;

  GroupMember? get _member =>
      _service.members.where((m) => m.id == widget.memberId).firstOrNull;

  @override
  void initState() {
    super.initState();
    _service.addListener(_onService);
    GroupScope.enter();
    _name = groupNick(_member?.name ?? '');
    _pin = GroupPinWatch(() => unawaited(_crossNow(force: true)));
    unawaited(_crossNow());
  }

  /// Si el PIN parental se cierra con la pantalla abierta, se vuelve a
  /// decidir qué se puede nombrar.
  GroupPinWatch? _pin;

  @override
  void dispose() {
    _pin?.dispose();
    GroupScope.leave();
    _service.removeListener(_onService);
    super.dispose();
  }

  void _onService() {
    if (!mounted) return;
    final name = groupNick(_member?.name ?? '');
    setState(() {
      if (name.isNotEmpty) _name = name;
    });
    unawaited(_crossNow());
  }

  Future<void> _crossNow({bool force = false}) async {
    final items = _service.activityOf(widget.memberId);
    final signature = [for (final a in items) a.key].join(',');
    if (!force && signature == _crossedFor) return;
    _crossedFor = signature;
    final turn = ++_crossing;
    GroupCross cross;
    try {
      cross = await _catalog.crossActivity(items);
    } catch (e) {
      debugPrint('Grupo: cruce de actividad (${scrubCredentials(e)})');
      cross = GroupCross(hidden: {for (final a in items) a.key});
    }
    if (!mounted || turn != _crossing) return;
    setState(() => _cross = cross);
  }

  void _toast(String message, {bool error = false}) {
    if (!mounted) return;
    RensiToast.show(context, message,
        isError: error, icon: error ? null : RensiIcons.check);
  }

  /// Con el PIN parental cerrado, lo que no está en mi catálogo no se nombra.
  bool _named(GroupActivity a) => _cross?.namesOf(a.key) ?? false;

  String _title(AppLocalizations loc, GroupActivity a) => _named(a)
      ? [
          groupSafe(a.title),
          ?groupEpisodeText(loc, a.key),
        ].join(' · ')
      : loc.grupos_title_unlisted;

  Future<void> _undo(String key) async {
    try {
      await _service.undoFollow(key);
    } catch (e) {
      debugPrint('Grupo: deshacer seguir (${scrubCredentials(e)})');
      if (!mounted) return;
      _toast(context.loc.grp_act_follow_failed, error: true);
      return;
    }
    if (mounted) _toast(context.loc.grp_act_follow_undone);
  }

  Future<void> _follow(GroupActivity a, GroupTarget? target) async {
    final loc = context.loc;
    GroupFollow? done;
    try {
      done = await _service.follow(widget.memberId, a.key);
    } catch (e) {
      debugPrint('Grupo: seguir (${scrubCredentials(e)})');
      _toast(loc.grp_act_follow_failed, error: true);
      return;
    }
    if (!mounted) return;
    if (done == null) {
      // Dejó de estar en mi catálogo, o la persona ya no lo comparte.
      _toast(loc.grp_act_not_here_body, error: true);
      unawaited(_crossNow(force: true));
      return;
    }
    final said = loc.grp_act_followed(_title(loc, a), _name);
    if (!RensiMetrics.of(context).isTv) {
      RensiToast.show(context, said,
          icon: RensiIcons.check,
          actionLabel: loc.grp_undo,
          onAction: () => _undo(a.key));
      return;
    }
    final next = await showRensiPanel<_Do>(
      context,
      title: said,
      builder: (context) => ListView(
        shrinkWrap: true,
        padding: EdgeInsets.zero,
        children: [
          RensiListRow(
            key: const ValueKey('f:grp:seguir:listo'),
            title: loc.grp_done,
            icon: RensiIcons.check,
            autofocus: true,
            onPressed: () => Navigator.of(context).pop(),
          ),
          RensiListRow(
            key: const ValueKey('f:grp:seguir:deshacer'),
            title: loc.grp_undo,
            icon: RensiIcons.restart,
            onPressed: () => Navigator.of(context).pop(_Do.undo),
          ),
          if (target != null)
            RensiListRow(
              key: const ValueKey('f:grp:seguir:abrir'),
              title: loc.grp_act_open,
              icon: RensiIcons.play,
              chevron: true,
              onPressed: () => Navigator.of(context).pop(_Do.open),
            ),
        ],
      ),
    );
    if (!mounted) return;
    if (next == _Do.undo) await _undo(a.key);
    if (next == _Do.open && target != null) await _open(target);
  }

  Future<void> _open(GroupTarget target) async {
    final open = widget.onOpen ??
        (ContentItem it) => navigateByContentType(context, it);
    final ok = await GroupCatalog.open(target, open);
    if (!mounted) return;
    if (!ok) _toast(context.loc.grp_lista_gone_playlist, error: true);
    unawaited(_crossNow(force: true));
  }

  Future<void> _actions(GroupActivity a, GroupTarget? target) async {
    final loc = context.loc;
    final mine = _member?.isMe ?? false;
    final followed = _service.followOf(a.key);
    final title = _title(loc, a);
    final named = _named(a);
    final pick = await showRensiPanel<_Do>(
      context,
      title: title,
      builder: (context) {
        final c = RensiColors.of(context);
        final t = RensiType.of(context);
        final notes = [
          ?groupProgressText(loc, a),
          if (target == null) loc.grp_act_not_here_body,
          if (followed != null) loc.grp_act_from(groupNick(followed.from)),
        ];
        return ListView(
          shrinkWrap: true,
          padding: EdgeInsets.zero,
          children: [
            if (notes.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
                child: Text(notes.join('\n'),
                    style: t.label.copyWith(color: c.text2)),
              ),
            if (target != null && !mine)
              RensiListRow(
                key: const ValueKey('f:grp:act:seguir'),
                title: loc.grp_act_follow(_name),
                icon: RensiIcons.play,
                autofocus: true,
                titleLines: 2,
                onPressed: () => Navigator.of(context).pop(_Do.follow),
              ),
            if (target != null)
              RensiListRow(
                key: const ValueKey('f:grp:act:abrir'),
                title: loc.grp_act_open,
                icon: RensiIcons.info,
                autofocus: mine,
                chevron: true,
                onPressed: () => Navigator.of(context).pop(_Do.open),
              ),
            if (followed != null)
              RensiListRow(
                key: const ValueKey('f:grp:act:deshacer'),
                title: loc.grp_act_undo_follow,
                icon: RensiIcons.restart,
                titleLines: 2,
                onPressed: () => Navigator.of(context).pop(_Do.undo),
              ),
            // Solo en mi propia actividad: lo que los demás no han de ver.
            if (mine)
              RensiListRow(
                key: const ValueKey('f:grp:act:ocultar'),
                title: loc.grupos_hide_title,
                subtitle: loc.grupos_hide_on,
                subtitleLines: 2,
                icon: RensiIcons.lock,
                autofocus: target == null,
                onPressed: () => Navigator.of(context).pop(_Do.hide),
              ),
            // Sin poder nombrarlo no se busca: sería escribir su nombre.
            if (target == null && !named)
              RensiListRow(
                key: const ValueKey('f:grp:act:cerrar'),
                title: loc.grupos_close,
                icon: RensiIcons.close,
                autofocus: !mine,
                onPressed: () => Navigator.of(context).pop(),
              ),
            if (target == null && named)
              RensiListRow(
                key: const ValueKey('f:grp:act:buscar'),
                title: loc.grp_lista_search,
                icon: RensiIcons.search,
                autofocus: !mine,
                chevron: true,
                onPressed: () => Navigator.of(context).pop(_Do.search),
              ),
          ],
        );
      },
    );
    if (!mounted || pick == null) return;
    switch (pick) {
      case _Do.follow:
        await _follow(a, target);
      case _Do.open:
        await _open(target!);
      case _Do.undo:
        await _undo(a.key);
      case _Do.hide:
        await _hide(a, title);
      case _Do.search:
        await Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) => SearchRedesign(
            onOpen: (it) => navigateByContentType(context, it),
            initialQuery: groupSafe(a.title),
          ),
        ));
        if (mounted) unawaited(_crossNow(force: true));
    }
  }

  Widget _state(String title, String message,
          {IconData icon = RensiIcons.empty}) =>
      Column(children: [
        GroupStatusBanner(service: _service),
        Expanded(
          child: RensiStateView.empty(
            icon: icon,
            title: title,
            message: message,
            actionLabel: context.loc.grp_back,
            onAction: () => Navigator.of(context).maybePop(),
          ),
        ),
      ]);

  Widget _body(BuildContext context) {
    final loc = context.loc;
    if (!_service.hasGroup) {
      return _state(
          _service.ended == GroupError.gone
              ? loc.grp_fin_gone
              : loc.grp_fin_expelled,
          loc.grp_sin_grupo_body,
          icon: RensiIcons.info);
    }
    final member = _member;
    if (member == null) {
      // Salió o lo quitaron con su actividad abierta.
      return _state(loc.grp_act_left_title, loc.grp_act_left_body,
          icon: RensiIcons.person);
    }
    if (member.state == GroupPeerState.newer) {
      return _state(loc.grp_act_of(_name), loc.grp_act_newer(_name),
          icon: RensiIcons.info);
    }
    if (member.state == GroupPeerState.damaged) {
      return _state(loc.grp_act_of(_name), loc.grp_act_damaged(_name),
          icon: RensiIcons.info);
    }
    if (!member.share) {
      return _state(
          member.isMe ? loc.grp_act_paused_me : loc.grp_act_paused(_name),
          loc.grp_act_paused_body,
          icon: RensiIcons.pause);
    }
    final cross = _cross;
    if (cross == null) return GroupLoading(label: loc.grp_estado_updating);
    final items = [
      for (final a in _service.activityOf(widget.memberId))
        if (cross.shows(a.key)) a,
    ];
    final hidden = member.isMe ? _service.hidden.length : 0;
    if (items.isEmpty && hidden == 0) {
      return _state(
          member.isMe
              ? loc.grp_act_mine_empty_title
              : loc.grp_act_empty_title(_name),
          loc.grp_act_empty_body);
    }
    final m = RensiMetrics.of(context);
    return ListView(
      padding: EdgeInsets.only(bottom: m.marginV + 6),
      children: [
        GroupStatusBanner(service: _service),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: m.marginH),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (n, a) in items.indexed)
                _row(loc, a, cross.open[a.key], autofocus: n == 0),
              if (hidden > 0)
                RensiListRow(
                  key: const ValueKey('f:grp:act:ocultos'),
                  icon: RensiIcons.lock,
                  title: loc.grupos_hidden_count(hidden),
                  subtitle: loc.grupos_hidden_help,
                  subtitleLines: 2,
                  autofocus: items.isEmpty,
                  onPressed: () => unawaited(_restoreHidden()),
                ),
            ],
          ),
        ),
      ],
    );
  }

  /// «No compartir este título»: sale de lo que ven los demás, también lo
  /// ya subido. Con deshacer a mano, porque aquí deja de verse.
  Future<void> _hide(GroupActivity a, String title) async {
    final loc = context.loc;
    await _service.setHidden(a.key, true);
    if (!mounted) return;
    RensiToast.show(
      context,
      loc.grupos_hide_done(title),
      icon: RensiIcons.lock,
      actionLabel: loc.grp_undo,
      onAction: () => unawaited(_service.setHidden(a.key, false)),
    );
  }

  /// Los títulos ocultos no tienen fila propia (ya no están en mi
  /// actividad): se recuperan todos a la vez.
  Future<void> _restoreHidden() async {
    final loc = context.loc;
    final ok = await showRensiDialog<bool>(
      context,
      title: loc.grupos_hidden_restore_title,
      message: loc.grupos_hidden_restore_body,
      actions: [
        RensiDialogAction(
            label: loc.grupos_cancel, value: false, autofocus: true),
        RensiDialogAction(label: loc.grupos_hidden_restore, value: true),
      ],
    );
    if (ok != true || !mounted) return;
    for (final key in _service.hidden.toList()) {
      await _service.setHidden(key, false);
    }
    if (!mounted) return;
    RensiToast.show(context, loc.grupos_hidden_restored,
        icon: RensiIcons.check);
  }

  Widget _row(AppLocalizations loc, GroupActivity a, GroupTarget? target,
      {bool autofocus = false}) {
    final followed = _service.followOf(a.key);
    final detail = [
      ?groupProgressText(loc, a),
      if (a.year != null &&
          _named(a) &&
          groupEpisodeText(loc, a.key) == null)
        '${a.year}',
      if (target == null) loc.grp_lista_not_here,
      if (followed != null) loc.grp_act_from(groupNick(followed.from)),
    ].join(' · ');
    final total = a.duration.inMilliseconds;
    return RensiListRow(
      key: ValueKey('f:grp:act:${a.key}'),
      autofocus: autofocus,
      leading: GroupThumb(
          title: _named(a) ? groupSafe(a.title) : '', fallback: target?.image),
      title: _title(loc, a),
      subtitle: detail.isEmpty ? null : detail,
      subtitleLines: 2,
      largeSubtitle: true,
      trailing: total <= 0 || a.watched
          ? null
          : SizedBox(
              width: 72,
              child: ExcludeSemantics(
                child: RensiProgressBar(
                    value: (a.position.inMilliseconds / total)
                        .clamp(0.0, 1.0)),
              ),
            ),
      chevron: true,
      onPressed: () => _actions(a, target),
    );
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final me = _member?.isMe ?? false;
    return GroupPage(
      title: me
          ? loc.grp_act_me
          : _name.isEmpty
              ? loc.grp_act_title
              : loc.grp_act_of(_name),
      subtitle: groupSafe(_service.membership?.name ?? '', 40),
      child: _body(context),
    );
  }
}
