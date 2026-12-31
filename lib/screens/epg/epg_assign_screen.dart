import 'dart:async';

import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/screens/epg/epg_text_field.dart';
import 'package:rensi_iptv/services/epg/epg_matcher.dart';
import 'package:rensi_iptv/services/epg/epg_models.dart';
import 'package:rensi_iptv/services/epg/epg_repository.dart';
import 'package:rensi_iptv/services/epg_refresh_service.dart';

/// Elige a mano con qué canal de las guías se empareja [channel].
Future<void> openEpgAssign(
        BuildContext context, Playlist playlist, EpgChannelRef channel) =>
    Navigator.of(context).push<void>(MaterialPageRoute(
      builder: (_) => EpgAssignScreen(playlist: playlist, channel: channel),
    ));

class EpgAssignScreen extends StatefulWidget {
  const EpgAssignScreen({
    super.key,
    required this.playlist,
    required this.channel,
    this.repository,
    this.service,
  });
  final Playlist playlist;
  final EpgChannelRef channel;
  final EpgRepository? repository;
  final EpgRefreshService? service;

  @override
  State<EpgAssignScreen> createState() => _EpgAssignScreenState();
}

class _EpgAssignScreenState extends State<EpgAssignScreen> {
  late final EpgRepository _repo = widget.repository ?? EpgRepository.instance;
  late final EpgRefreshService _service =
      widget.service ?? EpgRefreshService.instance;
  final TextEditingController _query = TextEditingController();
  List<EpgGuideChannel>? _found;
  (EpgGuideChannel, EpgMatchKind)? _link;
  Timer? _wait;
  bool _saving = false;
  int _token = 0;

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void dispose() {
    _wait?.cancel();
    _query.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    try {
      _link = await _repo.linkOf(widget.playlist.id, widget.channel.key);
    } catch (_) {}
    // Se propone lo que más se parece; sin nada parecido, la lista entera.
    final words = EpgMatcher.fold(widget.channel.name)
        .split(RegExp(r'[^\p{L}\p{N}]+', unicode: true))
        .where((w) => w.length > 2)
        .toList();
    for (final w in words..sort((a, b) => b.length - a.length)) {
      final found = await _search(w);
      if (!mounted) return;
      if (found.isNotEmpty) {
        _query.text = w;
        setState(() => _found = found);
        return;
      }
    }
    final all = await _search('');
    if (mounted) setState(() => _found = all);
  }

  Future<List<EpgGuideChannel>> _search(String q) async {
    try {
      return await _repo.guideChannels(q);
    } catch (_) {
      return const [];
    }
  }

  void _changed(String q) {
    _wait?.cancel();
    _wait = Timer(const Duration(milliseconds: 250), () async {
      final token = ++_token;
      final found = await _search(q);
      if (mounted && token == _token) setState(() => _found = found);
    });
  }

  Future<void> _choose(EpgGuideChannel? g, {bool none = false}) async {
    if (_saving) return;
    setState(() => _saving = true);
    final loc = context.loc;
    String? error;
    try {
      await _service.assign(widget.playlist, widget.channel, g, none: none);
    } on EpgRefreshException {
      // La asignación queda guardada; la programación llegará con la próxima
      // actualización.
      error = loc.epg_assign_later;
    }
    if (!mounted) return;
    RensiToast.show(context, error ?? loc.epg_assign_done);
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) => RensiScreen(
        child: Builder(builder: (context) {
          final loc = context.loc;
          final m = RensiMetrics.of(context);
          final c = RensiColors.of(context);
          final t = RensiType.of(context);
          final found = _found;
          final link = _link;
          return SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 640),
                child: Padding(
                  padding: m.screenPadding,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(loc.epg_assign,
                          style: t.title.copyWith(color: c.text)),
                      Text(
                        '${widget.channel.name} · '
                        '${link == null ? loc.epg_no_guide : link.$1.name}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: t.label.copyWith(color: c.text2),
                      ),
                      const SizedBox(height: RensiSpace.s3),
                      EpgTextField(
                        controller: _query,
                        label: loc.epg_assign_search,
                        icon: RensiIcons.search,
                        onChanged: _changed,
                      ),
                      const SizedBox(height: RensiSpace.s2),
                      Expanded(
                        child: found == null || _saving
                            ? const Center(child: RensiLoadingDots())
                            : ListView.builder(
                                padding: EdgeInsets.zero,
                                itemCount: found.length + 2,
                                itemBuilder: (context, i) {
                                  if (i == 0) {
                                    return RensiListRow(
                                      key: const ValueKey('f:asignar:auto'),
                                      title: loc.epg_assign_auto,
                                      icon: RensiIcons.refresh,
                                      autofocus: true,
                                      onPressed: () => _choose(null),
                                    );
                                  }
                                  if (i == 1) {
                                    return RensiListRow(
                                      key: const ValueKey('f:asignar:nada'),
                                      title: loc.epg_no_guide,
                                      icon: RensiIcons.hide,
                                      onPressed: () =>
                                          _choose(null, none: true),
                                    );
                                  }
                                  final g = found[i - 2];
                                  return RensiListRow(
                                    key: ValueKey('f:asignar:${i - 2}'),
                                    title: g.name,
                                    subtitle: g.guideId,
                                    selected: link?.$1.rowId == g.rowId,
                                    onPressed: () => _choose(g),
                                  );
                                },
                              ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        }),
      );
}
