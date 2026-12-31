import 'dart:async';

import 'package:flutter/material.dart';
import 'package:rensi_iptv/utils/provider_title.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/models/all_category_sentinel.dart';
import 'package:rensi_iptv/models/category.dart';
import 'package:rensi_iptv/models/category_type.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/parental_service.dart';
import 'package:rensi_iptv/services/service_locator.dart';
import 'package:rensi_iptv/services/tv_home_service.dart';

import 'settings_search.dart' show foldForSearch;

/// Qué pasa con una categoría. Ocultar la quita de la vista; el candado la deja
/// a la vista pero pide el PIN al abrirla.
enum CategoryAccess {
  visible,
  locked,
  hidden,
  hiddenAndLocked;

  factory CategoryAccess.of({required bool hidden, required bool locked}) =>
      hidden
          ? (locked ? hiddenAndLocked : CategoryAccess.hidden)
          : (locked ? CategoryAccess.locked : visible);

  bool get isHidden => this == hidden || this == hiddenAndLocked;
  bool get isLocked => this == locked || this == hiddenAndLocked;

  String label(AppLocalizations loc) => switch (this) {
        visible => loc.aju_access_visible,
        locked => loc.aju_access_locked,
        hidden => loc.aju_access_hidden,
        hiddenAndLocked => loc.aju_access_hidden_locked,
      };
}

final _adultWords = RegExp(
    r'(^|[^a-z0-9])(xxx|adults?|adultos?|adulte?s?|erwachsene|porn[a-z]*|'
    r'hentai|erot(ic|ik|isch)[a-z]*|yetiskin|playboy|brazzers|hustler)'
    r'([^a-z0-9]|$)|(^|[^a-z])\+ ?18(?!\d)|(?<!\d)18 ?\+');

/// Lo que lleva «adult» en el nombre y no lo es.
final _notAdult = RegExp(r'(adult swim|(young|new) adults?)');

/// Si el nombre que da el proveedor delata contenido para adultos.
bool looksAdult(String categoryName) =>
    _adultWords.hasMatch(foldForSearch(categoryName).replaceAll(_notAdult, ' ')) ||
    categoryName.contains('🔞') ||
    RegExp('взросл|成人|للكبار', caseSensitive: false).hasMatch(categoryName);

/// Categorías de [playlist]: cuáles se ven y cuáles piden el PIN. Se cierra
/// devolviendo true si algo cambió.
class CategorySettingsScreen extends StatefulWidget {
  const CategorySettingsScreen({super.key, required this.playlist});

  final Playlist playlist;

  @override
  State<CategorySettingsScreen> createState() => _CategorySettingsScreenState();
}

class _CategorySettingsScreenState extends State<CategorySettingsScreen> {
  Map<CategoryType, List<Category>>? _all;
  CategoryType _type = CategoryType.live;
  Set<String> _hidden = {}, _locked = {};
  bool _changed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final db = getIt<AppDatabase>();
    final hidden = await UserPreferences.getHiddenCategories();
    final locked = await UserPreferences.getLockedCategories();
    final all = <CategoryType, List<Category>>{};
    for (final type in CategoryType.values) {
      final found =
          await db.getCategoriesByTypeAndPlaylist(widget.playlist.id, type);
      final own = [
        for (final c in found)
          if (!isAllCategorySentinel(c.categoryId)) c,
      ];
      if (own.isNotEmpty) all[type] = own;
    }
    if (!mounted) return;
    setState(() {
      _hidden = hidden.toSet();
      _locked = locked.toSet();
      _all = all;
      if (!all.containsKey(_type) && all.isNotEmpty) _type = all.keys.first;
    });
  }

  List<Category> get _shown => _all?[_type] ?? const [];

  CategoryAccess _accessOf(String id) => CategoryAccess.of(
      hidden: _hidden.contains(id), locked: _locked.contains(id));

  Future<void> _set(
    Iterable<String> ids, {
    bool? hidden,
    bool? locked,
  }) async {
    setState(() {
      _changed = true;
      if (hidden != null) {
        hidden ? _hidden.addAll(ids) : _hidden.removeAll(ids);
      }
      if (locked != null) {
        locked ? _locked.addAll(ids) : _locked.removeAll(ids);
      }
    });
    await UserPreferences.setHiddenCategories(_hidden.toList());
    await UserPreferences.setLockedCategories(_locked.toList());
    // Lo oculto o bloqueado tampoco sale en el inicio de Google TV.
    unawaited(TvHomeService.instance.categoriesChanged());
    // Sin PIN, el candado no cierra nada: hay que decirlo.
    if ((locked ?? false) &&
        !await ParentalService.instance.hasPin() &&
        mounted) {
      RensiToast.show(context, context.loc.aju_lock_needs_pin,
          icon: RensiIcons.lock);
    }
  }

  Future<void> _choose(Category category) async {
    final loc = context.loc;
    final id = category.categoryId;
    final chosen = await showRensiChoice<CategoryAccess>(
      context,
      title: cleanGroupName(category.categoryName),
      options: [for (final a in CategoryAccess.values) (a, a.label(loc))],
      current: _accessOf(id),
    );
    if (chosen == null || chosen == _accessOf(id)) return;
    await _set([id], hidden: chosen.isHidden, locked: chosen.isLocked);
  }

  Future<void> _lockAdult() async {
    final loc = context.loc;
    final adult = [
      for (final list in _all!.values)
        for (final c in list)
          if (looksAdult(c.categoryName)) c.categoryId,
    ];
    if (adult.isNotEmpty) await _set(adult, locked: true);
    if (!mounted) return;
    if (adult.isEmpty || await ParentalService.instance.hasPin()) {
      if (!mounted) return;
      RensiToast.show(
          context,
          adult.isEmpty
              ? loc.aju_adult_none
              : loc.aju_adult_locked(adult.length));
    }
  }

  String _typeName(AppLocalizations loc, CategoryType type) => switch (type) {
        CategoryType.live => loc.live,
        CategoryType.vod => loc.movies,
        CategoryType.series => loc.series_plural,
      };

  Future<void> _chooseType() async {
    final loc = context.loc;
    final chosen = await showRensiChoice<CategoryType>(
      context,
      title: loc.aju_content_type,
      options: [for (final t in _all!.keys) (t, _typeName(loc, t))],
      current: _type,
    );
    if (chosen != null && mounted) setState(() => _type = chosen);
  }

  void _leave() => Navigator.of(context).pop(_changed);

  @override
  Widget build(BuildContext context) => PopScope<Object?>(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _leave();
        },
        child: RensiScreen(
          appBar: RensiFormFactor.of(context).isTv
              ? null
              : AppBar(
                  title: Text(context.loc.aju_categories),
                  leading: BackButton(onPressed: _leave),
                ),
          child: Builder(builder: _body),
        ),
      );

  Widget _body(BuildContext context) {
    final loc = context.loc;
    final m = RensiMetrics.of(context);
    final t = RensiType.of(context);
    final all = _all;
    if (all == null) return const Center(child: CircularProgressIndicator());
    if (all.isEmpty) {
      return RensiStateView.empty(
        title: loc.aju_categories_empty,
        message: loc.aju_categories_empty_body,
        actionLabel: loc.aju_back,
        onAction: _leave,
      );
    }
    final categories = _shown;
    final ids = [for (final c in categories) c.categoryId];
    final head = <Widget>[
      RensiListRow(
        key: const ValueKey('f:categorias:tipo'),
        title: loc.aju_content_type,
        value: _typeName(loc, _type),
        autofocus: m.isTv,
        onPressed: _chooseType,
      ),
      RensiListRow(
        key: const ValueKey('f:categorias:adultos'),
        icon: RensiIcons.lock,
        title: loc.aju_lock_adult,
        onPressed: _lockAdult,
      ),
      RensiListRow(
        key: const ValueKey('f:categorias:mostrar'),
        icon: RensiIcons.show,
        title: loc.aju_show_all,
        onPressed: () => _set(ids, hidden: false),
      ),
      RensiListRow(
        key: const ValueKey('f:categorias:ocultar'),
        icon: RensiIcons.hide,
        title: loc.aju_hide_all,
        onPressed: () => _set(ids, hidden: true),
      ),
      const SizedBox(height: RensiSpace.s4),
    ];
    return SafeArea(
      top: false,
      child: Center(
        child: SizedBox(
          width: m.isTv ? RensiPanelWidth.settingsDetail : 720,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (m.isTv)
                Padding(
                  padding: EdgeInsetsDirectional.only(
                      start: m.rowPadding,
                      top: m.marginV,
                      bottom: RensiSpace.s3),
                  child: Text(loc.aju_categories, style: t.title),
                ),
              Expanded(
                child: ListView.builder(
                  // Otro tipo de contenido es otra lista: empieza arriba.
                  key: ValueKey(_type),
                  padding: EdgeInsets.only(
                      left: m.isTv ? 0 : m.marginH,
                      right: m.isTv ? 0 : m.marginH,
                      bottom: m.marginV),
                  itemCount: head.length + categories.length,
                  itemBuilder: (context, i) {
                    if (i < head.length) return head[i];
                    final c = categories[i - head.length];
                    final access = _accessOf(c.categoryId);
                    return RensiListRow(
                      key: ValueKey('f:categorias:${c.categoryId}'),
                      title: cleanGroupName(c.categoryName),
                      value: access.label(loc),
                      onPressed: () => _choose(c),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
