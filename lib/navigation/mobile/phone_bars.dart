import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/navigation/app_section.dart';
import 'package:rensi_iptv/navigation/mobile/cast_entry.dart';

/// Barra superior del teléfono, común a todas las secciones: fuente activa a la
/// izquierda; Enviar a la TV, Descargas, Buscar y Ajustes a la derecha.
class PhoneTopBar extends StatelessWidget {
  const PhoneTopBar({
    super.key,
    required this.playlist,
    required this.onSource,
    required this.onDownloads,
    required this.onSearch,
    required this.onSettings,
    this.onAssistant,
  });

  final Playlist playlist;
  final VoidCallback onSource;
  final VoidCallback onDownloads;
  final VoidCallback onSearch;
  final VoidCallback onSettings;

  /// Null con el asistente apagado en Ajustes (así sale de fábrica): el
  /// botón no existe. Encendido está aunque falte la clave: dentro se pone.
  final VoidCallback? onAssistant;

  @override
  Widget build(BuildContext context) => RensiTextScale(
        child: Builder(builder: _bar),
      );

  Widget _bar(BuildContext context) {
    final c = RensiColors.of(context);
    final loc = context.loc;
    Widget action(IconData icon, String label, VoidCallback onTap) => IconButton(
          icon: Icon(icon, size: 24),
          tooltip: label,
          onPressed: onTap,
          color: c.text2,
          constraints: const BoxConstraints.tightFor(width: 48, height: 48),
        );
    return SafeArea(
      bottom: false,
      child: SizedBox(
        height: 56,
        child: Padding(
          padding: const EdgeInsetsDirectional.only(start: 8, end: 4),
          child: Row(
            children: [
              Expanded(
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Tooltip(
                    message: loc.nav_source_change,
                    child: InkWell(
                      onTap: onSource,
                      borderRadius: RensiRadius.controlAll,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 48),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Flexible(
                                child: Text(
                                  playlist.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: RensiType.of(context)
                                      .heading
                                      .copyWith(color: c.text),
                                ),
                              ),
                              Icon(RensiIcons.chevronDown, color: c.text3),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              if (CastEntry.available)
                action(
                    CastEntry.activeIn(context)
                        ? RensiIcons.castOn
                        : RensiIcons.cast,
                    loc.cast_to_tv,
                    () => CastEntry.openRemote?.call(context)),
              action(RensiIcons.download, loc.downloads_title, onDownloads),
              if (onAssistant != null)
                action(RensiIcons.assistant, loc.asi_title, onAssistant!),
              action(RensiIcons.search, loc.search, onSearch),
              action(RensiIcons.settings, loc.nav_settings, onSettings),
            ],
          ),
        ),
      ),
    );
  }
}

/// Barra inferior del teléfono, con la barra de brasa sobre la sección activa.
class PhoneBottomBar extends StatelessWidget {
  const PhoneBottomBar({
    super.key,
    required this.sections,
    required this.current,
    required this.onTap,
  });

  final List<AppSection> sections;

  /// Puede no estar en [sections]: Ajustes, que en el teléfono no tiene pestaña.
  final AppSection current;
  final ValueChanged<AppSection> onTap;

  static const double height = 64;

  @override
  Widget build(BuildContext context) => RensiTextScale(
        child: Builder(builder: _bar),
      );

  Widget _bar(BuildContext context) {
    final c = RensiColors.of(context);
    final label = RensiType.of(context).caption.weight(600);
    final at = sections.indexOf(current);
    Widget icon(IconData data) => Padding(
          padding: const EdgeInsets.only(top: 7, bottom: 5),
          child: Icon(data, size: 24),
        );
    return DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: c.hairline)),
      ),
      child: Stack(
        children: [
          BottomNavigationBar(
            currentIndex: at < 0 ? 0 : at,
            onTap: (i) => onTap(sections[i]),
            type: BottomNavigationBarType.fixed,
            elevation: 0,
            backgroundColor: c.surface,
            selectedItemColor: at < 0 ? c.text3 : c.text,
            unselectedItemColor: c.text3,
            selectedLabelStyle: label,
            unselectedLabelStyle: label,
            selectedFontSize: label.fontSize!,
            unselectedFontSize: label.fontSize!,
            items: [
              for (final s in sections)
                BottomNavigationBarItem(
                  icon: icon(s.iconOutlined),
                  activeIcon: icon(at < 0 ? s.iconOutlined : s.icon),
                  label: s.label(context),
                ),
            ],
          ),
          if (at >= 0)
            PositionedDirectional(
              top: 0,
              start: 0,
              end: 0,
              child: IgnorePointer(
                child: Row(children: [
                  for (final s in sections)
                    Expanded(
                      child: Center(
                        child: s != current
                            ? const SizedBox(height: 3)
                            : Container(
                                key: const ValueKey('bottom_bar_mark'),
                                width: 24,
                                height: 3,
                                decoration: BoxDecoration(
                                  color: c.accent,
                                  borderRadius: RensiRadius.fullAll,
                                ),
                              ),
                      ),
                    ),
                ]),
              ),
            ),
        ],
      ),
    );
  }
}
