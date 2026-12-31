import 'package:flutter/material.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/redesign/rensi_widgets.dart';
import 'package:rensi_iptv/screens/trakt/trakt_widgets.dart';
import 'package:rensi_iptv/services/trakt/trakt_models.dart';
import 'package:rensi_iptv/services/trakt/trakt_service.dart';
import 'package:rensi_iptv/services/trakt/trakt_store.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';

String _named(String title, int? year) =>
    year == null ? title : '$title ($year)';

/// Títulos vistos que el proveedor no identifica. Elegir una coincidencia los
/// envía a Trakt en la siguiente sincronización.
class TraktUnmatchedScreen extends StatelessWidget {
  const TraktUnmatchedScreen({super.key, this.service});

  final TraktService? service;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final service = this.service ?? TraktService.instance;
    final tv = ResponsiveHelper.isDesktopOrTV(context);
    return Scaffold(
      appBar: tv ? null : AppBar(),
      body: SafeArea(
        child: RensiSafeColumn(
          child: ListenableBuilder(
            listenable: service,
            builder: (context, _) {
              final items = service.unmatched;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    loc.trk_unmatched_title,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    loc.trk_unmatched_sub,
                    style: TextStyle(color: rensi(context).text2),
                  ),
                  const SizedBox(height: 12),
                  Expanded(
                    child: items.isEmpty
                        ? Center(child: Text(loc.trk_unmatched_empty))
                        : ListView.builder(
                            itemCount: items.length,
                            itemBuilder: (context, i) => TraktRow(
                              key: ValueKey('f:trakt:sin:${items[i].link}'),
                              autofocus: tv && i == 0,
                              leading: Icon(items[i].isShow
                                  ? Icons.video_library_outlined
                                  : Icons.movie_outlined),
                              title: _named(items[i].title, items[i].year),
                              subtitle: loc.trk_find_match,
                              onTap: () => Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) => TraktMatchScreen(
                                    item: items[i],
                                    service: service,
                                  ),
                                ),
                              ),
                            ),
                          ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

/// Candidatos de Trakt para un título.
class TraktMatchScreen extends StatefulWidget {
  const TraktMatchScreen({super.key, required this.item, this.service});

  final TraktUnmatched item;
  final TraktService? service;

  @override
  State<TraktMatchScreen> createState() => _TraktMatchScreenState();
}

class _TraktMatchScreenState extends State<TraktMatchScreen> {
  late final TraktService _service = widget.service ?? TraktService.instance;
  late String _query = widget.item.title;
  List<TraktTitle>? _found;
  TraktErrorKind? _error;
  int _attempt = 0;

  @override
  void initState() {
    super.initState();
    _search();
  }

  Future<void> _search() async {
    final attempt = ++_attempt;
    setState(() {
      _found = null;
      _error = null;
    });
    try {
      final list = await _service.searchMatches(widget.item, query: _query);
      if (mounted && attempt == _attempt) setState(() => _found = list);
    } on TraktException catch (e) {
      if (mounted && attempt == _attempt) setState(() => _error = e.kind);
    }
  }

  Future<void> _changeQuery() async {
    final q = await askTraktText(
      context,
      title: context.loc.trk_change_search,
      initial: _query,
    );
    if (q == null || q.isEmpty || !mounted) return;
    _query = q;
    await _search();
  }

  void _close(Future<void> done) => Navigator.of(context).pop();

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final tv = ResponsiveHelper.isDesktopOrTV(context);
    final found = _found;
    final error = _error;
    return Scaffold(
      appBar: tv ? null : AppBar(),
      body: SafeArea(
        child: RensiSafeColumn(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _named(widget.item.title, widget.item.year),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 12),
              Expanded(
                child: found == null && error == null
                    ? const Center(child: CircularProgressIndicator())
                    : ListView(
                        // Al cambiar la búsqueda, foco en el primer resultado.
                        key: ValueKey(_attempt),
                        children: [
                          if (error != null) ...[
                            Padding(
                              padding: const EdgeInsets.only(bottom: 12),
                              child: Text(traktErrorText(context, error)),
                            ),
                            TraktRow(
                              key: const ValueKey('f:trakt:reintentar'),
                              autofocus: tv,
                              leading: const Icon(Icons.refresh),
                              title: loc.trk_retry,
                              onTap: _search,
                            ),
                          ],
                          if (found != null && found.isEmpty)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 12),
                              child: Text(loc.trk_no_results),
                            ),
                          for (final (i, t) in (found ?? const []).indexed)
                            TraktRow(
                              key: ValueKey('f:trakt:cand:${t.tmdb}'),
                              autofocus: tv && i == 0,
                              title: _named(t.title, t.year),
                              onTap: () =>
                                  _close(_service.link(widget.item, t)),
                            ),
                          TraktRow(
                            key: const ValueKey('f:trakt:buscar'),
                            autofocus: tv && (found?.isEmpty ?? false),
                            leading: const Icon(Icons.search),
                            title: loc.trk_change_search,
                            onTap: _changeQuery,
                          ),
                          TraktRow(
                            key: const ValueKey('f:trakt:ignorar'),
                            leading: const Icon(Icons.block),
                            title: loc.trk_ignore,
                            onTap: () => _close(_service.ignore(widget.item)),
                          ),
                        ],
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
