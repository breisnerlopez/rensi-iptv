import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/redesign/rensi_settings.dart';
import 'package:rensi_iptv/services/backup/backup_local_store.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';
import 'package:rensi_iptv/widgets/section_title_widget.dart';
import 'package:rensi_iptv/widgets/tv/focus_highlight.dart';
import 'package:rensi_iptv/widgets/tv/tv_field_traversal.dart';

/// Columna de tarjetas de las pantallas de copia: centrada, con el margen de
/// seguridad de la TV y el ancho de lectura del móvil.
class BackupPage extends StatelessWidget {
  const BackupPage({super.key, required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final tv = ResponsiveHelper.isDesktopOrTV(context);
    final gutter = tv ? ResponsiveHelper.safeInset(context) : 16.0;
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1000),
            child: ListView(
              padding: EdgeInsets.fromLTRB(gutter, 8, gutter, 32),
              children: children,
            ),
          ),
        ),
      ),
    );
  }
}

/// Grupo de filas con título.
class BackupGroup extends StatelessWidget {
  const BackupGroup({super.key, this.title, required this.rows});

  final String? title;
  final List<Widget> rows;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (title != null) SectionTitleWidget(title: title!),
            RensiSettingsCard(
              child: Column(
                children: [
                  for (var i = 0; i < rows.length; i++) ...[
                    if (i > 0) const Divider(height: 1),
                    FocusHighlight(
                      scale: 1,
                      borderRadius: BorderRadius.circular(16),
                      child: ListTileTheme.merge(
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: rows[i],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      );
}

String backupPlaceName(AppLocalizations loc, BackupPlace place) =>
    switch (place) {
      BackupPlace.app => loc.bak_place_app,
      BackupPlace.downloads => loc.bak_place_downloads,
      BackupPlace.usb => loc.bak_place_usb,
    };

String backupDate(BuildContext context, DateTime date) =>
    DateFormat.yMMMd(Localizations.localeOf(context).toString())
        .add_Hm()
        .format(date.toLocal());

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
      if (backup.header?.deviceModel case final model?) model,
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
      child: AlertDialog(
        content: Row(
          children: [
            const SizedBox.square(
              dimension: 28,
              child: CircularProgressIndicator(strokeWidth: 3),
            ),
            const SizedBox(width: 20),
            Flexible(child: Text(message)),
          ],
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
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.pop(context, false),
            child: Text(context.loc.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(action),
          ),
        ],
      ),
    ) ??
    false;

/// Elige dónde guardar entre [locations]. Null si se cancela.
Future<BackupLocation?> askBackupLocation(
  BuildContext context,
  List<BackupLocation> locations, {
  BackupPlace? selected,
}) =>
    showDialog<BackupLocation>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(context.loc.bak_where),
        children: [
          for (final location in locations)
            ListTile(
              autofocus: location.place == (selected ?? locations.first.place),
              leading: Icon(switch (location.place) {
                BackupPlace.app => Icons.folder_special_outlined,
                BackupPlace.downloads => Icons.download_outlined,
                BackupPlace.usb => Icons.usb,
              }),
              title: Text(backupPlaceName(context.loc, location.place)),
              subtitle: location.freeBytes == null
                  ? null
                  : Text(context.loc
                      .bak_place_free(backupSize(location.freeBytes!))),
              onTap: () => Navigator.pop(context, location),
            ),
        ],
      ),
    );

/// Pide la contraseña de una copia nueva. Cadena vacía = sin contraseña; null
/// = cancelado.
Future<String?> askNewBackupPassword(
  BuildContext context, {
  required bool recommended,
}) async {
  final protect = await showDialog<bool>(
    context: context,
    builder: (context) => SimpleDialog(
      title: Text(context.loc.bak_protect_title),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
          child: Text(context.loc.bak_protect_body),
        ),
        ListTile(
          autofocus: !recommended,
          leading: const Icon(Icons.lock_open_outlined),
          title: Text(context.loc.bak_protect_no),
          onTap: () => Navigator.pop(context, false),
        ),
        ListTile(
          autofocus: recommended,
          leading: const Icon(Icons.lock_outline),
          title: Text(context.loc.bak_protect_yes),
          onTap: () => Navigator.pop(context, true),
        ),
      ],
    ),
  );
  if (protect == null) return null;
  if (!protect) return '';
  if (!context.mounted) return null;
  return showDialog<String>(
    context: context,
    builder: (_) => const _TextDialog.newPassword(),
  );
}

/// Contraseña de una copia que ya existe. [error] es lo que falló antes.
Future<String?> askBackupPassword(BuildContext context, {String? error}) =>
    showDialog<String>(
      context: context,
      builder: (_) => _TextDialog.password(error: error),
    );

Future<String?> askBackupUrl(BuildContext context) => showDialog<String>(
      context: context,
      builder: (_) => const _TextDialog.url(),
    );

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
      TvFieldTraversal(
        child: TextField(
          controller: controller,
          focusNode: node,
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
            const SizedBox(height: 12),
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
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(loc.cancel),
        ),
        FilledButton(onPressed: _submit, child: Text(loc.bak_continue)),
      ],
    );
  }
}
