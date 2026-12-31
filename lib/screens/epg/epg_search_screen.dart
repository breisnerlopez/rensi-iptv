import 'dart:async';

import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/design/guia_icons.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/screens/epg/epg_format.dart';
import 'package:rensi_iptv/screens/epg/epg_text_field.dart';
import 'package:rensi_iptv/services/epg/epg_models.dart';

typedef EpgSearch = Future<List<EpgSearchHit>> Function(String query);

/// Busca programas por título en los próximos días. Devuelve el elegido y su
/// canal, o null. [channels]: los que se pueden enseñar (sin ocultos ni
/// bloqueados); lo de los demás no sale.
Future<(EpgChannelRef, EpgProgramme)?> openEpgSearch(
  BuildContext context, {
  required List<EpgChannelRef> channels,
  required EpgSearch search,
  DateTime Function()? clock,
}) =>
    Navigator.of(context).push<(EpgChannelRef, EpgProgramme)>(MaterialPageRoute(
      builder: (_) => EpgSearchScreen(
          channels: channels, search: search, clock: clock),
    ));

class EpgSearchScreen extends StatefulWidget {
  const EpgSearchScreen({
    super.key,
    required this.channels,
    required this.search,
    this.clock,
  });
  final List<EpgChannelRef> channels;
  final EpgSearch search;
  final DateTime Function()? clock;

  @override
  State<EpgSearchScreen> createState() => _EpgSearchScreenState();
}

class _EpgSearchScreenState extends State<EpgSearchScreen> {
  late final Map<String, EpgChannelRef> _byKey = {
    for (final c in widget.channels) c.key: c,
  };
  final TextEditingController _query = TextEditingController();
  List<(EpgChannelRef, EpgProgramme)>? _found;
  Timer? _wait;
  int _token = 0;

  @override
  void dispose() {
    _wait?.cancel();
    _query.dispose();
    super.dispose();
  }

  void _changed(String text) {
    _wait?.cancel();
    final token = ++_token;
    final q = text.trim();
    if (q.runes.length < 2) {
      setState(() => _found = null);
      return;
    }
    _wait = Timer(const Duration(milliseconds: 300), () async {
      List<EpgSearchHit> hits;
      try {
        hits = await widget.search(q);
      } catch (_) {
        hits = const [];
      }
      if (!mounted || token != _token) return;
      setState(() => _found = [
            for (final h in hits)
              if (_byKey[h.channelKey] case final c?) (c, h.programme),
          ].take(100).toList());
    });
  }

  @override
  Widget build(BuildContext context) => RensiScreen(
        child: Builder(builder: (context) {
          final loc = context.loc;
          final m = RensiMetrics.of(context);
          final c = RensiColors.of(context);
          final t = RensiType.of(context);
          final found = _found;
          final now = (widget.clock ?? DateTime.now)();
          return SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 720),
                child: Padding(
                  padding: m.screenPadding,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(loc.epg_search,
                          style: t.title.copyWith(color: c.text)),
                      const SizedBox(height: RensiSpace.s3),
                      EpgTextField(
                        controller: _query,
                        label: loc.epg_search_hint,
                        icon: RensiIcons.search,
                        autofocus: true,
                        onChanged: _changed,
                      ),
                      const SizedBox(height: RensiSpace.s2),
                      Expanded(
                        child: found == null || found.isEmpty
                            ? Center(
                                child: Text(
                                  found == null
                                      ? loc.epg_search_start
                                      : loc.epg_search_none,
                                  textAlign: TextAlign.center,
                                  style:
                                      t.bodyLarge.copyWith(color: c.text2),
                                ),
                              )
                            : ListView.builder(
                                padding: EdgeInsets.zero,
                                itemCount: found.length,
                                itemBuilder: (context, i) =>
                                    _row(context, i, found[i], now),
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

  Widget _row(BuildContext context, int i,
      (EpgChannelRef, EpgProgramme) hit, DateTime now) {
    final (channel, p) = hit;
    final live = p.isLiveAt(epgSeconds(now));
    return RensiListRow(
      key: ValueKey('f:buscar:$i'),
      title: p.title,
      subtitle: '${live ? context.loc.epg_now : epgDay(context, p.startTime, now)}'
          ' ${epgRange(p.start, p.end)} · ${channel.name}',
      icon: live ? RensiIcons.live : GuiaIcons.now,
      onPressed: () => Navigator.of(context).pop(hit),
    );
  }
}
