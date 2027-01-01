// «Manejar la TV»: el móvil como teclado, buscador y mando de la TV, por la
// red local y sin reproducir nada aquí. Esta pantalla reparte: conectar
// (companion_connect_views.dart), las tres pestañas y la barra de lo que se ve.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';

import '../../controllers/companion_controller.dart';
import '../../controllers/companion_search_model.dart';
import '../../l10n/localization_extension.dart';
import 'companion_connect_views.dart';
import 'companion_now_bar.dart';
import 'companion_parts.dart';
import 'companion_remote_tab.dart';
import 'companion_search_tab.dart';
import 'companion_texts.dart';
import 'companion_wiring.dart';
import 'companion_write_tab.dart';

/// Abre «Manejar la TV».
Future<void> openCompanion(BuildContext context) =>
    Navigator.of(context, rootNavigator: true).push(MaterialPageRoute<void>(
        settings: const RouteSettings(name: 'companion'),
        builder: (_) => const CompanionScreen()));

enum CompanionTab { write, search, remote }

class CompanionScreen extends StatefulWidget {
  const CompanionScreen({super.key, this.controller});

  /// Para pruebas: uno ya hecho. La pantalla lo destruye al salir, como al
  /// suyo.
  final CompanionController? controller;

  @override
  State<CompanionScreen> createState() => _CompanionScreenState();
}

class _CompanionScreenState extends State<CompanionScreen>
    with WidgetsBindingObserver {
  CompanionController? _c;
  CompanionSearchModel? _search;
  CompanionTab _tab = CompanionTab.search;
  CompanionPhase? _shown;
  bool _tabChosen = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final given = widget.controller;
    if (given != null) {
      _adopt(given, start: false);
    } else {
      unawaited(appCompanionController().then((c) {
        if (!mounted) return c.dispose();
        setState(() => _adopt(c, start: true));
      }));
    }
  }

  void _adopt(CompanionController c, {required bool start}) {
    _c = c;
    _search = CompanionSearchModel(c);
    c.addListener(_onChange);
    if (start) unawaited(c.start());
    _onChange();
  }

  void _onChange() {
    final c = _c;
    if (c == null || !mounted) return;
    final phase = c.phase;
    if (phase != _shown) {
      final before = _shown;
      _shown = phase;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final loc = context.loc;
        final name = c.tvName.isEmpty ? loc.mtv_unknown_tv : c.tvName;
        if (phase == CompanionPhase.ready) {
          companionAnnounce(context, loc.mtv_connected_to(name));
          // Si al volver la conexión había una búsqueda a medias, se repite.
          if (before == CompanionPhase.reconnecting &&
              (_search?.error != null)) {
            unawaited(_search?.again());
          }
        }
        final moved = c.takeMoveResult();
        if (moved != null) {
          companionSay(context, companionMoveResult(loc, moved, name));
        }
      });
      if (phase == CompanionPhase.ready && !_tabChosen) {
        // Abre por donde hace falta: a escribir si la TV espera texto.
        _tabChosen = true;
        _tab = c.text != null ? CompanionTab.write : CompanionTab.search;
      }
      if (phase == CompanionPhase.ready &&
          before != CompanionPhase.reconnecting) {
        unawaited(_search?.loadLibrary());
      }
    }
    setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // En segundo plano no se pregunta nada a la TV; al volver se comprueba
    // que sigue ahí antes de que se pulse nada.
    _c?.setVisible(state == AppLifecycleState.resumed);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    final c = _c;
    c?.removeListener(_onChange);
    _search?.dispose();
    c?.dispose();
    super.dispose();
  }

  void _go(CompanionTab tab) {
    if (_tab == tab) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _tab = tab);
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final c = _c;
    final colors = RensiColors.of(context);
    final connected = c != null &&
        (c.phase == CompanionPhase.ready ||
            c.phase == CompanionPhase.reconnecting);
    return Scaffold(
      backgroundColor: colors.bg,
      appBar: AppBar(
        title: Text(loc.mtv_title),
        actions: [
          if (connected)
            _TvButton(
              name: c.tvName.isEmpty ? loc.mtv_unknown_tv : c.tvName,
              onPressed: c.showTvs,
            ),
        ],
      ),
      body: SafeArea(child: c == null ? CompanionBusy(loc.mtv_searching_tv) : _body(c)),
      bottomNavigationBar: connected
          ? _Tabs(current: _tab, onSelected: _go)
          : null,
    );
  }

  Widget _body(CompanionController c) {
    final loc = context.loc;
    final name = c.tvName.isEmpty ? loc.mtv_unknown_tv : c.tvName;
    switch (c.phase) {
      case CompanionPhase.searching:
        return CompanionBusy(loc.mtv_searching_tv);
      case CompanionPhase.connecting:
        return CompanionBusy(
            c.moving ? loc.mtv_moving(name) : loc.mtv_connecting(name));
      case CompanionPhase.choosing:
        return CompanionTvList(c);
      case CompanionPhase.pin:
        return CompanionPinView(c, key: ValueKey('pin:${c.device?.tvId}'));
      case CompanionPhase.problem:
        return CompanionProblemView(c);
      case CompanionPhase.ready:
      case CompanionPhase.reconnecting:
        return Column(
          children: [
            if (c.phase == CompanionPhase.reconnecting) const _Reconnecting(),
            Expanded(
              child: IndexedStack(
                index: _tab.index,
                children: [
                  CompanionWriteTab(
                    c,
                    active: _tab == CompanionTab.write,
                    onGoSearch: () => _go(CompanionTab.search),
                  ),
                  CompanionSearchTab(c, _search!),
                  CompanionRemoteTab(c),
                ],
              ),
            ),
            CompanionNowBar(c),
          ],
        );
    }
  }
}

class _Reconnecting extends StatelessWidget {
  const _Reconnecting();

  @override
  Widget build(BuildContext context) {
    final c = RensiColors.of(context);
    final t = RensiType.of(context);
    return Semantics(
      liveRegion: true,
      container: true,
      child: Material(
        key: const ValueKey('companion:reconnecting'),
        color: c.surface3,
        child: Padding(
          padding: const EdgeInsets.symmetric(
              horizontal: RensiSpace.s4, vertical: RensiSpace.s2),
          child: Row(
            children: [
              SizedBox.square(
                dimension: 16,
                child: CircularProgressIndicator(
                    strokeWidth: 2, color: c.accentText),
              ),
              const SizedBox(width: RensiSpace.s3),
              Expanded(
                child: Text(context.loc.mtv_reconnecting,
                    style: t.caption.copyWith(color: c.text)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// El nombre de la TV arriba: dice con cuál se habla y sirve para cambiar.
class _TvButton extends StatelessWidget {
  const _TvButton({required this.name, required this.onPressed});
  final String name;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    return Semantics(
      button: true,
      label: loc.mtv_tv_button(name),
      excludeSemantics: true,
      child: ConstrainedBox(
        constraints: BoxConstraints(
            maxWidth: MediaQuery.sizeOf(context).width * 0.45,
            minHeight: 48,
            minWidth: 48),
        child: TextButton.icon(
          key: const ValueKey('companion:tv'),
          onPressed: onPressed,
          icon: const Icon(RensiIcons.cast, size: 20),
          label: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
      ),
    );
  }
}

/// Las tres pestañas, abajo: al alcance del pulgar.
class _Tabs extends StatelessWidget {
  const _Tabs({required this.current, required this.onSelected});
  final CompanionTab current;
  final ValueChanged<CompanionTab> onSelected;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final c = RensiColors.of(context);
    final t = RensiType.of(context);
    final items = [
      (CompanionTab.write, RensiIcons.keyboard, loc.mtv_tab_write),
      (CompanionTab.search, RensiIcons.search, loc.mtv_tab_search),
      (CompanionTab.remote, RensiIcons.dpad, loc.mtv_tab_remote),
    ];
    return Material(
      color: c.surface,
      child: SafeArea(
        top: false,
        child: Row(
          children: [
            for (final (tab, icon, label) in items)
              Expanded(
                child: Semantics(
                  button: true,
                  selected: tab == current,
                  inMutuallyExclusiveGroup: true,
                  label: label,
                  excludeSemantics: true,
                  child: InkWell(
                    key: ValueKey('companion:tab:${tab.name}'),
                    onTap: () => onSelected(tab),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 64),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                            vertical: RensiSpace.s2, horizontal: RensiSpace.s1),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(icon,
                                color:
                                    tab == current ? c.accentText : c.text2),
                            const SizedBox(height: RensiSpace.s1),
                            // El rótulo se encoge antes que cortarse: con la
                            // letra al 200 % siguen cabiendo los tres.
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(label,
                                  maxLines: 1,
                                  style: t.caption.copyWith(
                                      color: tab == current
                                          ? c.accentText
                                          : c.text2,
                                      fontWeight: tab == current
                                          ? FontWeight.w700
                                          : null)),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
