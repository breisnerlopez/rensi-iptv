import 'dart:async';

import 'package:flutter/material.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/navigation/reorder_list.dart';
import 'package:rensi_iptv/services/live/live_favorites.dart';
import 'package:rensi_iptv/services/service_locator.dart';

/// Ordenar los canales favoritos de una lista con el mando (OK coge y suelta) o
/// arrastrando.
class LiveFavoritesOrderScreen extends StatelessWidget {
  const LiveFavoritesOrderScreen(
      {super.key, required this.playlist, required this.items});

  final Playlist playlist;
  final List<ContentItem> items;

  @override
  Widget build(BuildContext context) => ReorderPage(
        title: context.loc.vivo_order_favorites,
        list: (context, padding) => _List(
            playlist: playlist, items: items, padding: padding),
      );
}

class _List extends StatefulWidget {
  const _List(
      {required this.playlist, required this.items, required this.padding});
  final Playlist playlist;
  final List<ContentItem> items;
  final EdgeInsets padding;

  @override
  State<_List> createState() => _ListState();
}

class _ListState extends State<_List> {
  late List<ContentItem> _items = widget.items;
  Future<void> _saving = Future.value();

  void _save(List<ContentItem> next) {
    setState(() => _items = next);
    _saving = _saving.then((_) => LiveFavorites(
            getIt<AppDatabase>(), widget.playlist)
        .reorder([for (final i in next) LiveFavorites.idOf(i)])
        .catchError((Object _) {
          if (mounted) {
            RensiToast.show(context, context.loc.error_occurred_title,
                isError: true);
          }
        }));
    unawaited(_saving);
  }

  @override
  Widget build(BuildContext context) => ReorderList<ContentItem>(
        items: _items,
        idOf: LiveFavorites.idOf,
        titleOf: (_, item) => item.name,
        padding: widget.padding,
        onChanged: _save,
      );
}
