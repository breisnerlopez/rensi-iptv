import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/utils/app_themes.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';
import 'package:rensi_iptv/widgets/tv/tv_page_focus.dart';

// Shared by the two "add playlist" forms (Xtream and M3U).

/// Prepends `http://` to a bare host (`example.com:8080`): nobody should have to
/// type a scheme with a remote.
String withHttpScheme(String raw) {
  final s = raw.trim();
  if (s.isEmpty || s.contains('://')) return s;
  return 'http://$s';
}

/// `<prefix>1`, or the next number no playlist is using. A fixed suggestion made
/// the second playlist fail as a duplicate unless it was renamed by hand.
String suggestPlaylistName(String prefix, Iterable<Playlist> existing) {
  final taken = {for (final p in existing) p.name.toLowerCase()};
  var n = 1;
  while (taken.contains('$prefix$n'.toLowerCase())) {
    n++;
  }
  return '$prefix$n';
}

/// Message for an error key set by `PlaylistController`.
String playlistErrorMessage(AppLocalizations loc, String? key,
        [String? detail]) =>
    switch (key) {
      'playlist_load_failed' when detail != null =>
        loc.playlist_load_failed(detail),
      'playlist_save_failed' when detail != null =>
        loc.playlist_save_failed(detail),
      'playlist_update_failed' when detail != null =>
        loc.playlist_update_failed(detail),
      'playlist_delete_failed' when detail != null =>
        loc.playlist_delete_failed(detail),
      'playlist_name_already_exists' => loc.playlist_name_already_exists,
      'playlist_name_min_2' => loc.playlist_name_min_2,
      'url_format_validate_error' => loc.url_format_validate_error,
      _ => loc.error_occurred,
    };

/// La barra con flecha es del teléfono. En la TV se sale con ATRÁS, y una flecha
/// pegada al borde solo repetía el título que ya lleva [PlaylistFormHeader].
PreferredSizeWidget? playlistFormAppBar(BuildContext context, String title) =>
    ResponsiveHelper.isTenFoot(context)
        ? null
        : AppBar(title: Text(title));

/// Cabecera de los dos formularios de alta: el título (en la TV; en el teléfono
/// ya está en la barra) y qué hacer.
class PlaylistFormHeader extends StatelessWidget {
  const PlaylistFormHeader({
    super.key,
    required this.title,
    required this.description,
  });

  final String title, description;

  @override
  Widget build(BuildContext context) {
    final tv = ResponsiveHelper.isTenFoot(context);
    final t = RensiType.of(context);
    final c = RensiColors.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (tv) ...[
          Semantics(
            header: true,
            child: Text(title, style: t.title.copyWith(color: c.text)),
          ),
          const SizedBox(height: RensiSpace.s1),
        ],
        Text(
          tv ? context.loc.foc_form_remote_hint : description,
          style: t.body.copyWith(color: c.text2),
        ),
      ],
    );
  }
}

/// Rótulo y campo. En la TV van en la misma línea: uno encima del otro, los
/// cuatro campos del alta dejaban el botón de guardar cortado al pie.
class PlaylistFormField extends StatelessWidget {
  const PlaylistFormField(
      {super.key, required this.label, required this.child});

  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final t = RensiType.of(context);
    final c = RensiColors.of(context);
    final tv = ResponsiveHelper.isTenFoot(context);
    final text = Text(label,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: (tv ? t.bodyLarge : t.body).weight(600).copyWith(color: c.text));
    if (!tv) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [text, const SizedBox(height: RensiSpace.s2), child],
      );
    }
    return Row(children: [
      SizedBox(width: 168, child: text),
      const SizedBox(width: RensiSpace.s4),
      Expanded(child: child),
    ]);
  }
}

/// Botón dentro de un campo («pegar», «ver contraseña»). Con el foco lleva la
/// placa clara de siempre: el velo gris de Material no se ve desde el sofá.
class PlaylistFieldButton extends StatelessWidget {
  const PlaylistFieldButton({
    super.key,
    required this.focusNode,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final FocusNode focusNode;
  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final c = RensiColors.of(context);
    final tv = ResponsiveHelper.isTenFoot(context);
    T? whenFocused<T>(Set<WidgetState> states, T? on, T? off) =>
        tv && states.contains(WidgetState.focused) ? on : off;
    return IconButton(
      focusNode: focusNode,
      icon: Icon(icon),
      tooltip: tooltip,
      onPressed: onPressed,
      style: ButtonStyle(
        backgroundColor: WidgetStateProperty.resolveWith(
            (s) => whenFocused(s, c.focus, null)),
        foregroundColor: WidgetStateProperty.resolveWith(
            (s) => whenFocused(s, c.onFocus, c.text2)),
      ),
    );
  }
}

/// Con el mando, al llegar a [submit] sube el formulario lo justo para que se
/// lea lo que hay debajo (la información no recibe el foco: no hace nada).
void revealBelowOnFocus(FocusNode submit) => submit.addListener(() {
      final target = submit.context;
      if (!submit.hasFocus || target == null) return;
      if (!ResponsiveHelper.isTenFoot(target)) return;
      Scrollable.ensureVisible(target,
          alignment: 0.4, duration: const Duration(milliseconds: 200));
    });

/// Validates the form and, with a remote, takes the focus to the first field
/// that is wrong: its message may be scrolled off the top of the panel.
bool validateAndFocusError(BuildContext context, GlobalKey<FormState> formKey) {
  final invalid = formKey.currentState!.validateGranularly();
  if (invalid.isEmpty) return true;
  if (ResponsiveHelper.isTenFoot(context)) {
    void visit(Element element) {
      final widget = element.widget;
      if (widget is EditableText) {
        focusAfresh(widget.focusNode);
      } else {
        element.visitChildren(visit);
      }
    }

    (invalid.first.context as Element).visitChildren(visit);
  }
  return false;
}

/// The failure that belongs to no field. Scrolls itself into view when it
/// appears, and can be focused with a remote.
class PlaylistFormErrorCard extends StatefulWidget {
  const PlaylistFormErrorCard({
    super.key,
    required this.title,
    required this.message,
  });

  final String title;
  final String message;

  @override
  State<PlaylistFormErrorCard> createState() => _PlaylistFormErrorCardState();
}

class _PlaylistFormErrorCardState extends State<PlaylistFormErrorCard> {
  @override
  void initState() {
    super.initState();
    _reveal();
  }

  @override
  void didUpdateWidget(PlaylistFormErrorCard old) {
    super.didUpdateWidget(old);
    if (old.message != widget.message) _reveal();
  }

  void _reveal() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // Low in the viewport: the button that was just pressed stays visible.
      Scrollable.ensureVisible(
        context,
        alignment: 0.9,
        duration: const Duration(milliseconds: 200),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return TvReadable(
      child: Semantics(
        liveRegion: true,
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: scheme.errorContainer,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: scheme.error),
          ),
          child: Row(
            children: [
              Icon(Icons.error_outline, color: scheme.error),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.title,
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        color: scheme.onErrorContainer,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      widget.message,
                      style: TextStyle(
                        color: scheme.onErrorContainer,
                        fontSize: AppThemes.labelSize,
                      ),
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
