import 'package:flutter/widgets.dart';

import '../services/download_service.dart';

/// Se reconstruye con el progreso conjunto de [contentIds] (una temporada).
class DownloadGroupBuilder extends StatefulWidget {
  const DownloadGroupBuilder({
    super.key,
    required this.contentIds,
    required this.builder,
    this.playlistId,
  });

  final List<String> contentIds;
  final String? playlistId;
  final Widget Function(BuildContext context, DownloadGroupProgress progress)
      builder;

  @override
  State<DownloadGroupBuilder> createState() => _DownloadGroupBuilderState();
}

class _DownloadGroupBuilderState extends State<DownloadGroupBuilder> {
  final _service = DownloadService.instance;
  late DownloadGroupProgress _progress =
      DownloadGroupProgress(requested: widget.contentIds.length);

  @override
  void initState() {
    super.initState();
    _service.revision.addListener(_load);
    _load();
  }

  @override
  void didUpdateWidget(DownloadGroupBuilder old) {
    super.didUpdateWidget(old);
    _load();
  }

  @override
  void dispose() {
    _service.revision.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    final ids = widget.contentIds;
    final next =
        await _service.groupProgress(ids, playlistId: widget.playlistId);
    if (mounted && identical(ids, widget.contentIds)) {
      setState(() => _progress = next);
    }
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _progress);
}
