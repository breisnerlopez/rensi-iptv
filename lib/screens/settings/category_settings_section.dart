import 'dart:async';

import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/parental_service.dart';
import 'package:rensi_iptv/services/tv_home_service.dart';
import 'package:flutter/material.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:provider/provider.dart';
import '../../controllers/xtream_code_home_controller.dart';
import '../../redesign/rensi_widgets.dart';
import '../../widgets/section_title_widget.dart';
import 'package:rensi_iptv/models/all_category_sentinel.dart';
import 'package:rensi_iptv/models/category_view_model.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';
import 'package:rensi_iptv/widgets/tv/tv_page_focus.dart';

class CategorySettingsScreen extends StatefulWidget {
  final XtreamCodeHomeController controller;

  const CategorySettingsScreen({super.key, required this.controller});

  @override
  State<CategorySettingsScreen> createState() => _CategorySettingsScreenState();
}

class _CategorySettingsScreenState extends State<CategorySettingsScreen> {
  Set<String> _hiddenCategories = {};
  Set<String> _lockedCategories = {};
  bool _hasChanges = false;

  @override
  void initState() {
    super.initState();
    _loadHiddenCategories();
  }

  Future<void> _loadHiddenCategories() async {
    final hidden = await UserPreferences.getHiddenCategories();
    final locked = await UserPreferences.getLockedCategories();
    if (!mounted) return;
    setState(() {
      _hiddenCategories = hidden.toSet();
      _lockedCategories = locked.toSet();
    });
  }

  /// Parental lock toggle for a category (asks for the PIN on open — the PIN is
  /// set in Settings; if none is set the lock is a no-op until then).
  Future<void> _toggleLocked(String categoryId) async {
    final adding = !_lockedCategories.contains(categoryId);
    setState(() {
      if (adding) {
        _lockedCategories.add(categoryId);
      } else {
        _lockedCategories.remove(categoryId);
      }
    });
    await UserPreferences.setLockedCategories(_lockedCategories.toList());
    // A locked category must also leave the TV home screen (no-op off TV).
    unawaited(TvHomeService.instance.categoriesChanged());
    // Locking is a no-op without a PIN — nudge the user to set one so the lock
    // actually gates content (fail-open otherwise).
    if (adding && !await ParentalService.instance.hasPin() && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.loc.parental_locked_note)),
      );
    }
  }

  Future<void> _toggleHidden(bool isVisible, String categoryId) async {
    setState(() {
      _hasChanges = true;
      if (isVisible) {
        _hiddenCategories.remove(categoryId);
      } else {
        _hiddenCategories.add(categoryId);
      }
    });
    await UserPreferences.setHiddenCategories(_hiddenCategories.toList());
    unawaited(TvHomeService.instance.categoriesChanged());
    await widget.controller.refreshCategoryVisibility();
  }

  Future<void> _setAllCategoriesVisible(
    Iterable<String> ids,
    bool visible,
  ) async {
    setState(() {
      _hasChanges = true;
      if (visible) {
        _hiddenCategories.removeAll(ids);
      } else {
        _hiddenCategories.addAll(ids);
      }
    });
    await UserPreferences.setHiddenCategories(_hiddenCategories.toList());
    unawaited(TvHomeService.instance.categoriesChanged());
    await widget.controller.refreshCategoryVisibility();
  }

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider.value(
      value: widget.controller,
      child: PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, result) {
          if (didPop) return;
          Navigator.pop(context, _hasChanges);
        },
        child: Scaffold(
          appBar: AppBar(
            title: Text(context.loc.hide_category),
            leading: IconButton(
              icon: const Icon(Icons.arrow_back),
              onPressed: () {
                Navigator.pop(context, _hasChanges);
              },
            ),
          ),
          body: Consumer<XtreamCodeHomeController>(
            builder: (context, controller, _) {
              return TvPageFocus(
                autofocus: true,
                child: RensiSafeColumn(
                  verticalPadding: 8,
                  child: ListView(
                    children: [
                      ..._section(
                          context.loc.live, controller.liveCategories ?? const []),
                      const Divider(),
                      ..._section(context.loc.movies, controller.movieCategories),
                      const Divider(),
                      ..._section(
                          context.loc.series_plural, controller.seriesCategories),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  List<Widget> _section(String title, List<CategoryViewModel> all) {
    // The home screen's synthetic "view all" entry is not the provider's: it
    // was listed here under its internal name.
    final categories = [
      for (final c in all)
        if (!isAllCategorySentinel(c.category.categoryId)) c,
    ];
    final ids = categories.map((c) => c.category.categoryId);
    return [
      SectionTitleWidget(title: title),
      Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          TextButton(
            onPressed: () => _setAllCategoriesVisible(ids, true),
            child: Text(context.loc.select_all),
          ),
          TextButton(
            onPressed: () => _setAllCategoriesVisible(ids, false),
            child: Text(context.loc.deselect_all),
          ),
        ],
      ),
      for (final cat in categories) _categoryRow(cat),
    ];
  }

  Widget _categoryRow(CategoryViewModel cat) {
    final id = cat.category.categoryId;
    final isLocked = _lockedCategories.contains(id);
    final lock = IconButton(
      icon: Icon(isLocked ? Icons.lock : Icons.lock_open_outlined),
      tooltip: context.loc.parental_lock_category,
      onPressed: () => _toggleLocked(id),
    );
    // A button nested in the row cannot be reached sideways with a D-pad (the
    // focus it would travel from contains it), and gets in the way of UP/DOWN.
    // On television it sits beside the row: RIGHT goes to it, LEFT comes back.
    final tv = ResponsiveHelper.isTenFoot(context);
    final tile = SwitchListTile(
      secondary: tv ? null : lock,
      title: Text(cat.category.categoryName),
      value: !_hiddenCategories.contains(id),
      onChanged: (value) => _toggleHidden(value, id),
    );
    if (!tv) return tile;
    return Row(
      key: ValueKey('f:categories:$id'),
      children: [Expanded(child: tile), const SizedBox(width: 8), lock],
    );
  }
}
