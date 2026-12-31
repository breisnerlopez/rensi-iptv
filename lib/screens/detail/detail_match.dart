import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/design/fichas_icons.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/models/tmdb_search_result.dart';
import 'package:rensi_iptv/screens/detail/detail_services.dart';
import 'package:rensi_iptv/screens/detail/detail_widgets.dart';
import 'package:rensi_iptv/widgets/tv/tv_keyboard.dart';

/// Lo elegido al corregir la coincidencia: un id de TMDb, 0 («ninguno es
/// correcto») o null («volver a la automática»).
class MatchChoice {
  const MatchChoice(this.tmdbId);
  final int? tmdbId;
}

/// Panel «Corregir coincidencia». Null si se cierra sin elegir.
Future<MatchChoice?> showFixMatch(
  BuildContext context, {
  required String title,
  required TmdbMediaType type,
  int? current,
  bool manual = false,
}) => showDetailPanel<MatchChoice>(
  context,
  title: context.loc.fic_fix_match,
  subtitle: context.loc.fic_fix_help,
  width: 440,
  builder: (_) =>
      _FixMatch(title: title, type: type, current: current, manual: manual),
);

class _FixMatch extends StatefulWidget {
  const _FixMatch({
    required this.title,
    required this.type,
    required this.current,
    required this.manual,
  });

  final String title;
  final TmdbMediaType type;
  final int? current;
  final bool manual;

  @override
  State<_FixMatch> createState() => _FixMatchState();
}

class _FixMatchState extends State<_FixMatch> {
  late final _text = TextEditingController(text: widget.title);
  final _first = FocusNode(debugLabel: 'primer resultado');
  final _search = FocusNode(debugLabel: 'buscar otro');

  List<TmdbSearchResult>? _results;
  bool _failed = false;
  bool _typing = false;
  bool _started = false;
  int _request = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _run();
  }

  @override
  void dispose() {
    _text.dispose();
    _first.dispose();
    _search.dispose();
    super.dispose();
  }

  Future<void> _run() async {
    final query = _text.text.trim();
    if (query.isEmpty) return;
    final token = ++_request;
    setState(() {
      _typing = false;
      _failed = false;
      _results = null;
    });
    // El teclado acaba de desaparecer con el foco dentro.
    _focusAfterFrame(_search);
    List<TmdbSearchResult>? found;
    try {
      found = await DetailServices.instance.searchMatches(
        query,
        widget.type,
        Localizations.localeOf(context),
      );
    } catch (_) {
      /* se dice en el panel */
    }
    // El foco de arriba se pide tras pintar: antes no se sabe si se movió.
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted || token != _request) return;
    final untouched = _search.hasPrimaryFocus;
    setState(() {
      _results = found ?? const [];
      _failed = found == null;
    });
    if (untouched && _results!.isNotEmpty) _focusAfterFrame(_first);
  }

  void _focusAfterFrame(FocusNode node) {
    if (!RensiFormFactor.of(context).isTv) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && node.context != null) focusExplicitly(node);
    });
  }

  void _choose(int? id) => Navigator.of(context).pop(MatchChoice(id));

  void _closeKeyboard() {
    setState(() => _typing = false);
    _focusAfterFrame(_search);
  }

  /// ATRÁS en el teclado vuelve a los candidatos; en ellos, cierra el panel.
  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_typing,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop && _typing) _closeKeyboard();
    },
    child: _typing ? _keyboard() : _list(),
  );

  Widget _list() {
    final loc = context.loc;
    final t = RensiType.of(context);
    final c = RensiColors.of(context);
    final results = _results;
    Widget note(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
      child: Text(text, style: t.body.copyWith(color: c.text2)),
    );
    return ListView(
      shrinkWrap: true,
      padding: EdgeInsets.zero,
      children: [
        RensiListRow(
          key: const ValueKey('f:coincidencia:buscar'),
          title: loc.fic_fix_search,
          value: _text.text,
          icon: RensiIcons.search,
          focusNode: _search,
          autofocus: true,
          onPressed: () => setState(() => _typing = true),
        ),
        if (results == null)
          for (var i = 0; i < 3; i++)
            const Padding(
              padding: EdgeInsets.fromLTRB(12, 8, 12, 8),
              child: RensiSkeleton(child: RensiSkeletonBox(height: 40)),
            )
        else if (_failed)
          note(loc.fic_fix_error)
        else if (results.isEmpty)
          note(loc.fic_fix_empty(_text.text.trim()))
        else
          for (final (i, r) in results.indexed)
            RensiListRow(
              key: ValueKey('f:coincidencia:${r.id}'),
              title: r.title,
              subtitle: [
                if (r.releaseYear != null) r.releaseYear!,
                if (r.originalTitle != null && r.originalTitle != r.title)
                  r.originalTitle!,
              ].join(' · '),
              selected: r.id == widget.current,
              focusNode: i == 0 ? _first : null,
              onPressed: () => _choose(r.id),
            ),
        RensiListRow(
          key: const ValueKey('f:coincidencia:ninguna'),
          title: loc.fic_fix_none,
          icon: DetailIcons.noMatch,
          onPressed: () => _choose(0),
        ),
        if (widget.manual)
          RensiListRow(
            key: const ValueKey('f:coincidencia:automatica'),
            title: loc.fic_fix_auto,
            icon: RensiIcons.restart,
            onPressed: () => _choose(null),
          ),
      ],
    );
  }

  Widget _keyboard() {
    final t = RensiType.of(context);
    final c = RensiColors.of(context);
    final tv = RensiFormFactor.of(context).isTv;
    void set(String value) => setState(() => _text.text = value);
    final field = tv
        ? Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: c.surfaceLow,
              borderRadius: RensiRadius.controlAll,
              border: Border.all(color: c.hairline2),
            ),
            child: Text(
              _text.text.isEmpty ? '–' : _text.text,
              key: const ValueKey('coincidencia:texto'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: t.bodyStrong.copyWith(color: c.text),
            ),
          )
        : TextField(
            controller: _text,
            autofocus: true,
            style: t.bodyLarge.copyWith(color: c.text),
            textInputAction: TextInputAction.search,
            onSubmitted: (_) => _run(),
          );
    return SingleChildScrollView(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            field,
            const SizedBox(height: 12),
            if (tv) ...[
              TvKeyboard(
                keyExtent: 40,
                columns: 8,
                onKey: (k) => set('${_text.text}${k.toLowerCase()}'),
                onBackspace: () => set(
                  _text.text.characters.isEmpty
                      ? ''
                      : _text.text.characters.skipLast(1).toString(),
                ),
                onClear: () => set(''),
              ),
              const SizedBox(height: 12),
            ],
            RensiButton.primary(
              key: const ValueKey('f:coincidencia:ir'),
              label: context.loc.search,
              icon: RensiIcons.search,
              onPressed: _run,
            ),
            if (!tv) SizedBox(height: MediaQuery.viewInsetsOf(context).bottom),
          ],
        ),
      ),
    );
  }
}
