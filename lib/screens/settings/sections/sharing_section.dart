import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/repositories/prefs/setting_descriptor.dart';
import 'package:rensi_iptv/screens/backup/backup_screen.dart';
import 'package:rensi_iptv/screens/downloads_screen.dart';
import 'package:rensi_iptv/services/call_state_service.dart';
import 'package:rensi_iptv/services/parental_service.dart';
import 'package:rensi_iptv/services/tmdb_credentials_service.dart';
import 'package:rensi_iptv/utils/backup_import_flow.dart';
import 'package:rensi_iptv/widgets/parental_pin_dialog.dart';

import '../registry/settings_category.dart';
import '../registry/settings_entry.dart';
import '../settings_actions.dart';
import '../settings_store.dart';
import '../tv_home_settings_card.dart';

/// Una copia lleva los usuarios y contraseñas de las listas, y restaurarla las
/// sustituye: con las fuentes protegidas, pide el PIN.
SettingAction _guarded(Future<void> Function(BuildContext) open) =>
    (context, store) async {
      if (!await parentalAllows(context, ParentalScope.sources)) return;
      if (context.mounted) await open(context);
    };

final sharingEntries = <SettingsEntry>[
  // ── Cuentas ───────────────────────────────────────────────────────────────
  TextEntry(
    id: 'tmdb_key',
    category: SettingsCategory.accounts,
    order: 90,
    title: (loc) => loc.aju_tmdb_key,
    help: (loc) => loc.aju_tmdb_key_help,
    secret: true,
    value: (_) => '',
    display: (loc, s) => s.hasTmdbKey ? loc.aju_saved : null,
    onChanged: (context, store, v) async {
      if (v.isEmpty) return;
      final message = context.loc.tmdb_credential_saved;
      await TmdbCredentialsService.saveCredential(v);
      store
        ..hasTmdbKey = true
        ..refresh();
      if (context.mounted) RensiToast.show(context, message);
    },
  ),
  ActionEntry(
    id: 'tmdb_key_remove',
    category: SettingsCategory.accounts,
    order: 91,
    title: (loc) => loc.aju_tmdb_key_remove,
    visibleWhen: (s) => s.hasTmdbKey,
    onPressed: (_, store) async {
      await TmdbCredentialsService.deleteCredential();
      store
        ..hasTmdbKey = false
        ..refresh();
    },
  ),

  // ── Inicio de Google TV ───────────────────────────────────────────────────
  CardEntry(
    id: 'tv_home',
    category: SettingsCategory.tvHome,
    title: (loc) => loc.tv_home_section,
    audience: SettingAudience.tvOnly,
    visibleWhen: (s) => s.tvHomeSupported,
    builder: (_, __) => const TvHomeSettingsCard(),
  ),

  // ── Enviar a la TV ────────────────────────────────────────────────────────
  // Permisos que da el teléfono que envía; en la TV no harían nada.
  prefEntry(
    'tv_standalone_allowed',
    SettingDescriptor.toggle(
      section: SettingSection.casting,
      title: (loc) => loc.aju_standalone,
      subtitle: (loc) => loc.tv_standalone_master_subtitle,
      order: 200,
      audience: SettingAudience.touchOnly,
    ),
  ),
  prefEntry(
    'pause_cast_on_call',
    SettingDescriptor.toggle(
      section: SettingSection.casting,
      title: (loc) => loc.aju_pause_call,
      subtitle: (loc) => loc.pause_cast_on_call_subtitle,
      order: 201,
      audience: SettingAudience.touchOnly,
    ),
    // El permiso de llamadas se pide AQUÍ, al encenderlo a propósito, y no
    // en mitad de un envío: enviar a la TV no lo necesita.
    onChanged: (context, store, value) async {
      final message = context.loc.aju_bad_value;
      if (!await store.write('pause_cast_on_call', value)) {
        if (context.mounted) RensiToast.show(context, message, isError: true);
        return;
      }
      if (value == true) await const CallStateService().ensurePermission();
    },
  ),
  prefEntry(
    'cast_handoff',
    SettingDescriptor.toggle(
      section: SettingSection.casting,
      title: (loc) => loc.env_setting,
      subtitle: (loc) => loc.env_setting_help,
      order: 203,
    ),
  ),
  CardEntry(
    id: 'tv_standalone_grants',
    category: SettingsCategory.casting,
    order: 202,
    title: (loc) => loc.aju_trusted_tvs,
    audience: SettingAudience.touchOnly,
    builder: _grants,
  ),

  // ── Descargas ─────────────────────────────────────────────────────────────
  ActionEntry(
    id: 'downloads_open',
    category: SettingsCategory.downloads,
    order: 10,
    title: (loc) => loc.aju_downloads_open,
    help: (loc) => loc.aju_downloads_help,
    opens: true,
    onPressed: (context, _) =>
        pushSettingsPage<void>(context, const DownloadsScreen()),
  ),

  // ── Copia de seguridad ────────────────────────────────────────────────────
  ActionEntry(
    id: 'backup_open',
    category: SettingsCategory.backup,
    order: 10,
    title: (loc) => loc.aju_backup_open,
    help: (loc) => loc.bak_create_subtitle,
    opens: true,
    onPressed: _guarded(openBackupScreen),
  ),
  ActionEntry(
    id: 'backup_restore',
    category: SettingsCategory.backup,
    order: 20,
    title: (loc) => loc.bak_restore,
    help: (loc) => loc.bak_restore_subtitle,
    opens: true,
    onPressed: _guarded(runBackupImportFlow),
  ),
  ActionEntry(
    id: 'backup_from_url',
    category: SettingsCategory.backup,
    order: 21,
    title: (loc) => loc.import_from_url,
    help: (loc) => loc.import_url_subtitle,
    opens: true,
    onPressed: _guarded(runBackupImportFromUrlFlow),
  ),
];

Widget _grants(BuildContext context, SettingsStore store) {
  final loc = context.loc;
  final names = {
    for (final s in store.sources) s.playlist.id: s.playlist.name,
  };
  return RensiRowGroup(
    title: loc.aju_trusted_tvs,
    flat: true,
    children: [
      if (store.grants.isEmpty)
        RensiListRow(title: loc.aju_no_trusted, onPressed: null),
      for (final g in store.grants)
        RensiListRow(
          key: ValueKey('f:ajustes:tv:${g.tvId}:${g.providerId}'),
          title: names[g.providerId] ?? g.providerId,
          subtitle: loc.tv_standalone_revoke_action,
          destructive: true,
          onPressed: () => forgetGrant(context, store, g),
        ),
    ],
  );
}
