import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/services/groups/group_service.dart';
import 'package:rensi_iptv/utils/credential_scrubber.dart';
import 'package:rensi_iptv/widgets/groups/group_parts.dart';
import 'package:rensi_iptv/widgets/groups/group_status.dart';

/// Lo que la ficha sabe del título que se recomienda. Solo la identidad común:
/// id de TMDb, título limpio, año y la RUTA del póster de TMDb. Nada del
/// proveedor (ni su carátula, ni su id, ni su nombre del título).
@immutable
class GroupPick {
  /// Tope del título que viaja.
  static const maxTitle = 200;

  const GroupPick({
    required this.isShow,
    required this.tmdb,
    required this.title,
    this.year,
    this.poster = '',
  });

  final bool isShow;

  /// Null o 0: aún no se sabe qué título de TMDb es.
  final int? tmdb;
  final String title;
  final int? year;

  /// Ruta en TMDb (`/abc.jpg`); cualquier otra cosa se descarta.
  final String poster;

  bool get known => (tmdb ?? 0) > 0;
  String get key => GroupListItem.keyOf(isShow: isShow, tmdb: tmdb ?? 0);
}

enum _After { done, undo, list }

/// «Recomendar al grupo» desde una ficha: un OK lo añade a la lista común, sin
/// confirmación, y se puede deshacer en el momento.
abstract final class GroupRecommend {
  static bool inList(GroupService service, GroupPick pick) =>
      pick.known && service.list.any((i) => i.key == pick.key);

  /// Rótulo de la entrada de la ficha según esté o no en la lista.
  static String label(BuildContext context, GroupService service,
          GroupPick pick) =>
      inList(service, pick)
          ? context.loc.grp_rec_remove
          : context.loc.grp_rec_action;

  /// Recomienda [pick] o, si ya estaba, lo quita. [onOpenList] abre «Lista del
  /// grupo» (la ficha sabe cómo navegar).
  static Future<void> toggle(
    BuildContext context,
    GroupService service,
    GroupPick pick, {
    Future<bool> Function()? stillAllowed,
    VoidCallback? onOpenList,
  }) async {
    final loc = context.loc;
    if (!service.hasGroup) {
      // Salió o lo quitaron con la ficha abierta.
      _toast(context, loc.grp_fin_expelled, error: true);
      return;
    }
    if (!pick.known) {
      _toast(context, loc.grp_rec_no_id, error: true);
      return;
    }
    if (inList(service, pick)) {
      if (await _remove(context, service, pick) && context.mounted) {
        _toast(context, loc.grp_rec_removed);
      }
      return;
    }
    // La entrada se pintó al abrir la ficha; desde entonces la categoría pudo
    // ocultarse o bloquearse. Se comprueba en el momento de enviar.
    if (stillAllowed != null && !await stillAllowed()) {
      if (context.mounted) _toast(context, loc.grp_rec_blocked, error: true);
      return;
    }
    if (!context.mounted) return;
    if (service.list.length >= GroupService.maxList) {
      _toast(context, loc.grp_rec_full(GroupService.maxList), error: true);
      return;
    }
    try {
      await service.addToList(
        isShow: pick.isShow,
        tmdb: pick.tmdb!,
        // Ni un título de 5.000 caracteres ni nada invisible sale de aquí.
        title: groupSafe(pick.title, GroupPick.maxTitle),
        year: pick.year,
        poster: pick.poster.startsWith('/') ? pick.poster : '',
      );
    } catch (e) {
      debugPrint('Grupo: recomendar (${scrubCredentials(e)})');
      if (context.mounted) _toast(context, loc.grp_rec_failed, error: true);
      return;
    }
    if (!context.mounted) return;
    // Promesa cierta: sin servicio no se dice «recomendada», sino cuándo irá.
    final pending = GroupStatus.cannotSendNow(service);
    final said = pending ? loc.grp_rec_pending : loc.grp_rec_done;
    if (!RensiMetrics.of(context).isTv) {
      RensiToast.show(
        context,
        said,
        icon: pending ? RensiIcons.outbox : RensiIcons.check,
        actionLabel: loc.grp_undo,
        onAction: () async {
          if (await _remove(context, service, pick) && context.mounted) {
            _toast(context, loc.grp_rec_removed);
          }
        },
      );
      return;
    }
    // En la TV un aviso no admite botón: «Deshacer» va en un panel corto, con
    // el foco en «Listo» para que un segundo OK no deshaga nada.
    final group = groupSafe(service.membership?.name ?? '', 30);
    final next = await showRensiPanel<_After>(
      context,
      title: said,
      builder: (context) => ListView(
        shrinkWrap: true,
        padding: EdgeInsets.zero,
        children: [
          if (!pending && group.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
              child: Text(
                loc.grp_rec_panel_sub(group),
                style: RensiType.of(context)
                    .label
                    .copyWith(color: RensiColors.of(context).text2),
              ),
            ),
          RensiListRow(
            key: const ValueKey('f:grp:rec:listo'),
            title: loc.grp_done,
            icon: RensiIcons.check,
            autofocus: true,
            onPressed: () => Navigator.of(context).pop(_After.done),
          ),
          RensiListRow(
            key: const ValueKey('f:grp:rec:deshacer'),
            title: loc.grp_undo,
            icon: RensiIcons.restart,
            onPressed: () => Navigator.of(context).pop(_After.undo),
          ),
          if (onOpenList != null)
            RensiListRow(
              key: const ValueKey('f:grp:rec:lista'),
              title: loc.grp_rec_see_list,
              icon: RensiIcons.myList,
              chevron: true,
              onPressed: () => Navigator.of(context).pop(_After.list),
            ),
        ],
      ),
    );
    if (!context.mounted) return;
    switch (next) {
      case _After.undo:
        if (await _remove(context, service, pick) && context.mounted) {
          _toast(context, loc.grp_rec_removed);
        }
      case _After.list:
        onOpenList?.call();
      case _After.done || null:
        break;
    }
  }

  static Future<bool> _remove(
      BuildContext context, GroupService service, GroupPick pick) async {
    try {
      await service.removeFromList(pick.key);
      return true;
    } catch (e) {
      debugPrint('Grupo: quitar recomendación (${scrubCredentials(e)})');
      if (context.mounted) {
        _toast(context, context.loc.grp_rec_failed, error: true);
      }
      return false;
    }
  }

  static void _toast(BuildContext context, String message,
          {bool error = false}) =>
      RensiToast.show(context, message,
          isError: error, icon: error ? null : RensiIcons.check);
}
