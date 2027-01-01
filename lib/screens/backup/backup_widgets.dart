import 'package:rensi_iptv/screens/companion/companion_marks.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:rensi_iptv/design/copia_parts.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/services/backup/backup_local_store.dart';
import 'package:rensi_iptv/services/backup/old_backups.dart';
import 'package:rensi_iptv/widgets/tv/tv_field_traversal.dart';

/// Columna de grupos de las pantallas de copia: centrada, con el margen de
/// seguridad de la TV y el ancho de lectura del móvil. Sin [children], espera.
class BackupPage extends StatelessWidget {
  const BackupPage({super.key, required this.title, this.children});

  final String title;
  final List<Widget>? children;

  // Actúa sin preguntar (botones directos): solo con el mando de la TV.
  @override
  Widget build(BuildContext context) => TvOnlyScreen(
      reason: 'copia', child: Builder(builder: _screen));

  Widget _screen(BuildContext context) {
    final m = RensiMetrics.of(context);
    final children = this.children;
    return RensiScreen(
      appBar: m.isTv ? null : AppBar(title: Text(title)),
      child: children == null
          ? const Center(child: CircularProgressIndicator())
          : SafeArea(
              child: Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  // En la TV, los mismos 80 dp a cada lado que el resto de páginas.
                  constraints: BoxConstraints(
                      maxWidth: m.isTv ? 800 + 2 * m.marginH : 1000),
                  child: ListView(
                    padding: m.screenPadding +
                        EdgeInsets.only(bottom: m.isTv ? RensiSpace.s6 : 0),
                    children: [
                      if (m.isTv)
                        Padding(
                          padding:
                              const EdgeInsets.only(bottom: RensiSpace.s3),
                          child: Semantics(
                            header: true,
                            child: Text(title,
                                style: RensiType.of(context).title),
                          ),
                        ),
                      ...children,
                    ],
                  ),
                ),
              ),
            ),
    );
  }
}

/// Grupo de filas con el aire de estas pantallas.
class BackupGroup extends StatelessWidget {
  const BackupGroup({super.key, this.title, required this.rows});

  final String? title;
  final List<Widget> rows;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: RensiSpace.s4),
        child: RensiRowGroup(title: title, children: rows),
      );
}

/// «N copias antiguas contienen las claves de tus listas», con lo que se puede
/// hacer. Nada se cambia sin pulsar.
class ExposedBackupsNotice extends StatelessWidget {
  const ExposedBackupsNotice({
    super.key,
    required this.exposed,
    required this.title,
    required this.onClean,
    required this.onKeep,
  });

  final ExposedBackups<Object?> exposed;

  /// El recuento de las que llevan claves, de esta app o de otra.
  final String Function(int count) title;
  final VoidCallback onClean, onKeep;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final c = RensiColors.of(context);
    final foreign = exposed.foreign.length;
    final unreadable = exposed.unreadable.length;
    final known = exposed.own.length + foreign;
    final lines = [
      if (known > 0) title(known),
      if (foreign > 0) loc.bak_exposed_foreign(foreign),
      if (unreadable > 0) loc.bak_exposed_unreadable(unreadable),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.only(
              start: RensiSpace.s3, end: RensiSpace.s3, bottom: RensiSpace.s2),
          child: Row(
            children: [
              Icon(RensiIcons.warning,
                  size: RensiMetrics.of(context).iconSize, color: c.accentText),
              const SizedBox(width: RensiSpace.s3),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final line in lines)
                      Text(line,
                          style: RensiType.of(context)
                              .bodyLarge
                              .copyWith(color: c.text)),
                  ],
                ),
              ),
            ],
          ),
        ),
        BackupGroup(rows: [
          if (exposed.own.isNotEmpty)
            BackupRow(
              key: const ValueKey('f:copia:limpiar'),
              icon: RensiIcons.check,
              title: loc.bak_exposed_clean,
              subtitle: loc.bak_exposed_clean_sub,
              onPressed: onClean,
            ),
          BackupRow(
            key: const ValueKey('f:copia:dejar'),
            icon: RensiIcons.close,
            title: loc.bak_exposed_keep,
            subtitle: loc.bak_exposed_keep_sub,
            onPressed: onKeep,
          ),
        ]),
      ],
    );
  }
}

/// Como `RensiListRow`, pero la explicación ocupa las líneas que necesite: aquí
/// dice qué se pierde y qué se conserva, y no puede quedar cortada.
class BackupRow extends StatelessWidget {
  const BackupRow({
    super.key,
    required this.title,
    required this.onPressed,
    this.subtitle,
    this.icon,
    this.chosen,
    this.on,
    this.chevron = false,
    this.autofocus = false,
    this.destructive = false,
  });

  final String title;
  final String? subtitle;
  final IconData? icon;

  /// Opción excluyente: marcada o no.
  final bool? chosen;

  /// Interruptor: encendido o no.
  final bool? on;
  final bool chevron, autofocus, destructive;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final m = RensiMetrics.of(context);
    final t = RensiType.of(context);
    final c = RensiColors.of(context);
    return Semantics(
      inMutuallyExclusiveGroup: chosen != null,
      checked: chosen,
      child: RensiFocusable(
        autofocus: autofocus,
        onPressed: onPressed,
        semanticLabel: [title, subtitle].whereType<String>().join(', '),
        child: ConstrainedBox(
          constraints: BoxConstraints(
              minHeight: subtitle == null ? m.rowHeight : m.rowHeightTall),
          child: Padding(
            padding: EdgeInsets.symmetric(
                horizontal: m.rowPadding, vertical: RensiSpace.s2),
            child: Builder(builder: (context) {
              final tone = RensiTone.of(context);
              final color = destructive
                  ? (tone.onPlate ? c.errorInk : c.errorText)
                  : tone.primary;
              final base = m.isTv ? t.body : t.bodyLarge;
              return Row(
                children: [
                  if (chosen != null || icon != null)
                    Padding(
                      padding:
                          const EdgeInsetsDirectional.only(end: RensiSpace.s3),
                      child: chosen == null
                          ? Icon(icon, size: m.iconSize, color: color)
                          : RensiRadioMark(on: chosen!),
                    ),
                  Expanded(
                    child: ExcludeSemantics(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            style: (tone.onPlate ? base.weight(700) : base)
                                .copyWith(color: color),
                          ),
                          if (subtitle != null)
                            Text(
                              subtitle!,
                              style: (m.isTv ? t.label : t.caption)
                                  .copyWith(color: tone.secondary),
                            ),
                        ],
                      ),
                    ),
                  ),
                  if (on != null)
                    Padding(
                      padding: const EdgeInsetsDirectional.only(
                          start: RensiSpace.s3),
                      child: RensiSwitchMark(on: on!),
                    ),
                  if (chevron)
                    Icon(RensiIcons.chevronEnd,
                        size: m.iconSize, color: tone.secondary),
                ],
              );
            }),
          ),
        ),
      ),
    );
  }
}

String backupPlaceName(AppLocalizations loc, BackupPlace place) =>
    switch (place) {
      BackupPlace.app => loc.bak_place_app,
      BackupPlace.downloads => loc.bak_place_downloads,
      BackupPlace.usb => loc.bak_place_usb,
    };

String backupDate(BuildContext context, DateTime date) =>
    DateFormat.yMMMd(Localizations.localeOf(context).toString())
        .addPattern('HH:mm')
        .format(date.toLocal());

/// «Google sdk_google_atv64_amati» → «Google»: el nombre interno que algunos
/// fabricantes dejan como modelo no le dice nada a nadie.
String backupDeviceName(String model) => model
    .split(' ')
    .where((w) => !w.contains('_'))
    .join(' ')
    .trim();

String backupSize(int bytes) {
  if (bytes < 1000) return '$bytes B';
  if (bytes < 1000 * 1000) return '${(bytes / 1000).round()} kB';
  if (bytes < 1000 * 1000 * 1000) {
    return '${(bytes / (1000 * 1000)).toStringAsFixed(1)} MB';
  }
  return '${(bytes / (1000 * 1000 * 1000)).toStringAsFixed(1)} GB';
}

/// «31 dic 2026 21:14 · Hisense 65A6H · 48 kB»
String describeBackup(BuildContext context, LocalBackup backup) => [
      backupDate(context, backup.date),
      if (backup.header?.deviceModel case final model?
          when backupDeviceName(model).isNotEmpty)
        backupDeviceName(model),
      backupSize(backup.size),
    ].join(' · ');

/// Tapa la pantalla mientras [work] trabaja; ATRÁS no la cierra.
Future<T> withBackupProgress<T>(
  BuildContext context,
  String message,
  Future<T> Function() work,
) async {
  final navigator = Navigator.of(context, rootNavigator: true);
  final route = DialogRoute<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => PopScope(
      canPop: false,
      child: RensiTextScale(
        child: Builder(
          builder: (context) => AlertDialog(
            content: Row(
              children: [
                const SizedBox.square(
                  dimension: 28,
                  child: CircularProgressIndicator(strokeWidth: 3),
                ),
                const SizedBox(width: RensiSpace.s4),
                Flexible(
                  child: Text(message, style: RensiType.of(context).bodyLarge),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
  navigator.push(route);
  try {
    return await work();
  } finally {
    if (route.isActive) navigator.removeRoute(route);
  }
}

Future<bool> confirmBackupAction(
  BuildContext context, {
  required String title,
  required String body,
  required String action,
  bool destructive = false,
}) async =>
    await showRensiDialog<bool>(
      context,
      title: title,
      message: body,
      actions: [
        RensiDialogAction(
          label: context.loc.cancel,
          value: false,
          autofocus: true,
        ),
        RensiDialogAction(
          label: action,
          value: true,
          style: destructive
              ? RensiButtonStyle.destructive
              : RensiButtonStyle.primary,
        ),
      ],
    ) ??
    false;

/// Si lo guardado ahí sigue al desinstalar (`BackupLocation.public`). Android
/// borra las carpetas de la app, también la que tiene en un USB o una tarjeta.
String backupPlaceFate(AppLocalizations loc, {required bool kept}) =>
    kept ? loc.bak_place_kept : loc.bak_place_lost;

/// Elige dónde guardar entre [locations]. Null si se cancela.
Future<BackupLocation?> askBackupLocation(
  BuildContext context,
  List<BackupLocation> locations, {
  BackupPlace? selected,
}) =>
    showRensiPanel<BackupLocation>(
      context,
      title: context.loc.bak_where,
      builder: (context) => ListView(
        shrinkWrap: true,
        children: [
          for (final location in locations)
            BackupRow(
              autofocus: location.place ==
                  (locations.any((l) => l.place == selected)
                      ? selected
                      : locations.first.place),
              icon: switch (location.place) {
                BackupPlace.app => CopiaIcons.folder,
                BackupPlace.downloads => RensiIcons.download,
                BackupPlace.usb => CopiaIcons.usb,
              },
              title: backupPlaceName(context.loc, location.place),
              subtitle: [
                backupPlaceFate(context.loc, kept: location.public),
                if (location.freeBytes case final free?)
                  context.loc.bak_place_free(backupSize(free)),
              ].join(' · '),
              onPressed: () => Navigator.pop(context, location),
            ),
        ],
      ),
    );

/// Pide la contraseña de una copia nueva. Cadena vacía = sin contraseña; null
/// = cancelado. [local]: la copia se queda en este aparato y sin contraseña lo
/// lleva todo sin cifrar; las que salen de él, no llevan claves.
Future<String?> askNewBackupPassword(
  BuildContext context, {
  required bool recommended,
  bool local = false,
}) async {
  final loc = context.loc;
  final protect = await showRensiDialog<bool>(
    context,
    title: loc.bak_protect_title,
    message: local ? loc.bak_protect_body_local : loc.bak_protect_body,
    actions: [
      RensiDialogAction(
        label: loc.bak_protect_no,
        value: false,
        autofocus: !recommended,
      ),
      RensiDialogAction(
        label: loc.bak_protect_yes,
        value: true,
        autofocus: recommended,
      ),
    ],
  );
  if (protect == null) return null;
  if (!protect) return '';
  if (!context.mounted) return null;
  return _askText(context, const _TextDialog.newPassword());
}

Future<String?> _askText(BuildContext context, _TextDialog dialog) =>
    showDialog<String>(
      context: context,
      builder: (_) => RensiTextScale(child: dialog),
    );

/// Contraseña de una copia que ya existe. [error] es lo que falló antes.
Future<String?> askBackupPassword(BuildContext context, {String? error}) =>
    _askText(context, _TextDialog.password(error: error));

Future<String?> askBackupUrl(BuildContext context) =>
    _askText(context, const _TextDialog.url());

enum _TextKind { newPassword, password, url }

class _TextDialog extends StatefulWidget {
  const _TextDialog.newPassword()
      : kind = _TextKind.newPassword,
        error = null;
  const _TextDialog.password({this.error}) : kind = _TextKind.password;
  const _TextDialog.url()
      : kind = _TextKind.url,
        error = null;

  final _TextKind kind;
  final String? error;

  @override
  State<_TextDialog> createState() => _TextDialogState();
}

class _TextDialogState extends State<_TextDialog> {
  final _first = TextEditingController();
  final _second = TextEditingController();
  final _secondNode = FocusNode();
  late String? _error = widget.error;

  bool get _repeat => widget.kind == _TextKind.newPassword;
  bool get _isUrl => widget.kind == _TextKind.url;

  @override
  void dispose() {
    _first.dispose();
    _second.dispose();
    _secondNode.dispose();
    super.dispose();
  }

  void _submit() {
    final value = _isUrl ? _first.text.trim() : _first.text;
    final loc = context.loc;
    final error = value.isEmpty
        ? (_isUrl ? loc.bak_url_label : loc.bak_password_empty)
        : _repeat && value != _second.text
            ? loc.bak_password_mismatch
            : null;
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    Navigator.pop(context, value);
  }

  Widget _field(
    TextEditingController controller, {
    required String label,
    FocusNode? node,
    required bool last,
  }) =>
      // En la TV el teclado se abre con OK, no al llegar al campo, y ATRÁS lo
      // cierra sin perder el diálogo.
      TvFieldTraversal.editOnOk(
        focusNode: node,
        builder: (context, field) => TextField(
          controller: controller,
          focusNode: field.focusNode,
          readOnly: field.readOnly,
          onTap: field.onTap,
          onEditingComplete: field.onEditingComplete,
          autofocus: node == null,
          obscureText: !_isUrl,
          keyboardType: _isUrl ? TextInputType.url : null,
          // La dirección puede llevar credenciales: que el teclado no las
          // aprenda.
          autocorrect: false,
          enableSuggestions: false,
          textInputAction: last ? TextInputAction.done : TextInputAction.next,
          onSubmitted: (_) => last ? _submit() : _secondNode.requestFocus(),
          decoration: InputDecoration(
            labelText: label,
            errorText: node == null ? _error : null,
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    return AlertDialog(
      scrollable: true,
      title: Text(switch (widget.kind) {
        _TextKind.newPassword => loc.bak_protect_yes,
        _TextKind.password => loc.bak_password_needed,
        _TextKind.url => loc.bak_from_url,
      }),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _field(
            _first,
            label: _isUrl ? loc.bak_url_label : loc.bak_password,
            last: !_repeat,
          ),
          if (_repeat) ...[
            const SizedBox(height: RensiSpace.s3),
            _field(
              _second,
              node: _secondNode,
              label: loc.bak_password_repeat,
              last: true,
            ),
          ],
        ],
      ),
      actions: [
        RensiButton(
          label: loc.cancel,
          onPressed: () => Navigator.pop(context),
        ),
        RensiButton.primary(label: loc.bak_continue, onPressed: _submit),
      ],
    );
  }
}
