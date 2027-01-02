import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/design/diagnostico_sections.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/screens/diagnostics/diagnostics_screen.dart';
import 'package:rensi_iptv/screens/help/remote_buttons.dart';
import 'package:rensi_iptv/services/assistant/assistant_presets.dart';
import 'package:rensi_iptv/screens/help/remote_hints.dart';

enum HelpTopic {
  remote,
  player,
  lists,
  video,
  backup,
  updates,
  assistant,
  privacy,
  more,
}

/// Ajustes → Ayuda. También es la ayuda contextual: cualquier pantalla puede
/// abrirla en su tema con `HelpScreen.route(HelpTopic.video)`.
class HelpScreen extends StatelessWidget {
  const HelpScreen({super.key, this.topic});
  final HelpTopic? topic;

  static const helpUrl =
      'https://github.com/breisnerlopez/rensi-iptv/blob/main/docs/ayuda/README.md';

  static Route<void> route([HelpTopic? topic]) =>
      MaterialPageRoute<void>(builder: (_) => HelpScreen(topic: topic));

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    Widget texts(List<(String?, String)> parts, [Widget? after]) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (heading, text) in parts)
          RensiReadable(text, heading: heading),
        if (after != null) ...[const SizedBox(height: RensiSpace.s3), after],
      ],
    );
    return RensiSectionsScreen(
      title: loc.dia_help_title,
      // El tema del asistente no existe con él apagado: se abre por el primero.
      initial: topic == HelpTopic.assistant &&
              !AssistantSettings.instance.on.value
          ? null
          : topic?.name,
      sections: [
        RensiSection(
          id: HelpTopic.remote.name,
          icon: RensiIcons.viewGrid,
          title: loc.dia_help_remote,
          builder: (_) => const _RemoteHelp(),
        ),
        RensiSection(
          id: HelpTopic.player.name,
          icon: RensiIcons.play,
          title: loc.dia_help_player,
          builder: (context) =>
              _ButtonGroup(loc.dia_help_player, playerButtons(context.loc)),
        ),
        RensiSection(
          id: HelpTopic.lists.name,
          icon: RensiIcons.source,
          title: loc.dia_help_lists,
          builder: (_) => texts([
            (loc.dia_help_lists_q1, loc.dia_help_lists_a1),
            (loc.dia_help_lists_q2, loc.dia_help_lists_a2),
            (loc.dia_help_lists_q3, loc.dia_help_lists_a3),
          ]),
        ),
        RensiSection(
          id: HelpTopic.video.name,
          icon: RensiIcons.quality,
          title: loc.dia_help_video,
          builder: (context) => texts(
            [
              (loc.dia_help_video_q1, loc.dia_help_video_a1),
              (loc.dia_help_video_q2, loc.dia_help_video_a2),
              (loc.dia_help_video_q3, loc.dia_help_video_a3),
            ],
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: RensiButton(
                key: const ValueKey('f:ayuda:diagnostico'),
                label: loc.dia_help_open_diag,
                icon: RensiIcons.speed,
                onPressed: () => Navigator.of(
                  context,
                ).push(DiagnosticsScreen.route(initial: 'network')),
              ),
            ),
          ),
        ),
        RensiSection(
          id: HelpTopic.backup.name,
          icon: RensiIcons.backup,
          title: loc.dia_help_backup,
          builder: (_) => texts([
            (null, loc.dia_help_backup_a1),
            (null, loc.dia_help_backup_a2),
          ]),
        ),
        RensiSection(
          id: HelpTopic.updates.name,
          icon: RensiIcons.refresh,
          title: loc.dia_update_title,
          builder: (_) => texts([
            (null, loc.dia_help_updates_a1),
            (null, loc.dia_help_updates_a2),
          ]),
        ),
        // Con el asistente apagado en Ajustes, su ayuda tampoco se ofrece.
        if (AssistantSettings.instance.on.value)
          RensiSection(
            id: HelpTopic.assistant.name,
            icon: RensiIcons.assistant,
            title: loc.asi_title,
            builder: (_) => texts([
              (loc.asi_help_q1, loc.asi_help_a1),
              (loc.asi_help_q2, loc.asi_help_a2),
              (loc.asi_help_q3, loc.asi_help_a3),
            ]),
          ),
        RensiSection(
          id: HelpTopic.privacy.name,
          icon: RensiIcons.lock,
          title: loc.dia_help_privacy,
          builder: (_) => texts([
            (null, loc.dia_no_content),
            (null, loc.dia_help_privacy_a1),
          ]),
        ),
        RensiSection(
          id: HelpTopic.more.name,
          icon: RensiIcons.info,
          title: loc.dia_help_more,
          builder: (_) => texts([
            (null, loc.dia_help_more_a1),
          ], const Center(child: RensiQr(helpUrl, size: 220))),
        ),
      ],
    );
  }
}

class _RemoteHelp extends StatefulWidget {
  const _RemoteHelp();

  @override
  State<_RemoteHelp> createState() => _RemoteHelpState();
}

class _RemoteHelpState extends State<_RemoteHelp> {
  bool _hints = true;

  @override
  void initState() {
    super.initState();
    UserPreferences.getShowRemoteHints().then((v) {
      if (mounted) setState(() => _hints = v);
    });
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _ButtonGroup(loc.dia_help_essential, essentialButtons(loc)),
        const SizedBox(height: RensiSpace.s4),
        _ButtonGroup(loc.dia_help_shortcuts, shortcutButtons(loc)),
        const SizedBox(height: RensiSpace.s4),
        RensiListRow.toggle(
          key: const ValueKey('f:ayuda:pistas'),
          title: loc.dia_hints_setting,
          subtitle: loc.dia_hints_setting_help,
          on: _hints,
          onChanged: (v) {
            setState(() => _hints = v);
            RemoteHints.instance.setEnabled(v);
          },
        ),
      ],
    );
  }
}

/// Botones con su explicación. Un solo alto para el mando por grupo.
class _ButtonGroup extends StatelessWidget {
  const _ButtonGroup(this.title, this.buttons);
  final String title;
  final List<RemoteButtonHelp> buttons;

  @override
  Widget build(BuildContext context) {
    final c = RensiColors.of(context);
    final tv = RensiFormFactor.of(context).isTv;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: RensiSpace.s2),
          child: Text(title, style: RensiType.of(context).heading),
        ),
        for (final b in buttons)
          if (!tv)
            RemoteButtonLine(b)
          else
            Focus(
              onFocusChange: (f) {
                if (f) {
                  final target = FocusManager.instance.primaryFocus?.context;
                  if (target != null) {
                    Scrollable.ensureVisible(target, alignment: 0.5);
                  }
                }
              },
              child: Builder(
                builder: (context) => DecoratedBox(
                  decoration: BoxDecoration(
                    border: BorderDirectional(
                      start: BorderSide(
                        width: 3,
                        color: Focus.of(context).hasPrimaryFocus
                            ? c.focus
                            : Colors.transparent,
                      ),
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsetsDirectional.only(
                      start: RensiSpace.s3,
                    ),
                    child: RemoteButtonLine(b),
                  ),
                ),
              ),
            ),
      ],
    );
  }
}

/// Fila de Ajustes que abre la ayuda.
class HelpSettingsEntry extends StatelessWidget {
  const HelpSettingsEntry({super.key});

  @override
  Widget build(BuildContext context) => RensiListRow(
    key: const ValueKey('f:ajustes:ayuda'),
    title: context.loc.dia_help_title,
    subtitle: context.loc.dia_help_entry_help,
    chevron: true,
    onPressed: () => Navigator.of(context).push(HelpScreen.route()),
  );
}
