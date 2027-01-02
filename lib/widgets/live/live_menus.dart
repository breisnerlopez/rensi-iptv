import 'dart:async';

import 'package:rensi_iptv/screens/companion/companion_marks.dart';
import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/services/live/live_rules.dart';
import 'package:rensi_iptv/services/parental_service.dart';
import 'package:rensi_iptv/services/tv_home_service.dart';
import 'package:rensi_iptv/widgets/live/live_channel_source.dart';
import 'package:rensi_iptv/widgets/parental_pin_dialog.dart';

enum LiveChannelAction {
  watch,
  favorite,
  fromStart,
  rewind,
  schedule,
  orderFavorites,
  removeRecent,
  assignGuide,
  lock,
  hide,
}

/// Menú de un canal: OK mantenido, MENÚ o «Más opciones» en la ficha.
Future<LiveChannelAction?> showLiveChannelMenu(
  BuildContext context, {
  required String name,
  required bool favorite,
  required bool locked,
  required bool canStartOver,
  required bool hasArchive,
  required LiveGroupKind? group,
  bool canOrder = false,
}) {
  final loc = context.loc;
  return showRensiMenu<LiveChannelAction>(
    context,
    title: name,
    items: [
      RensiMenuItem(
          label: loc.nav_live_watch,
          icon: RensiIcons.play,
          value: LiveChannelAction.watch),
      RensiMenuItem(
          label: favorite ? loc.nav_live_fav_remove : loc.nav_live_fav_add,
          icon: favorite ? RensiIcons.favoriteOn : RensiIcons.favorite,
          value: LiveChannelAction.favorite),
      if (canStartOver)
        RensiMenuItem(
            label: loc.epg_from_start,
            icon: RensiIcons.restart,
            value: LiveChannelAction.fromStart),
      if (hasArchive)
        RensiMenuItem(
            label: loc.vivo_rewind,
            icon: RensiIcons.history,
            value: LiveChannelAction.rewind),
      RensiMenuItem(
          label: loc.epg_channel_schedule,
          icon: RensiIcons.guide,
          value: LiveChannelAction.schedule),
      if (group == LiveGroupKind.favorites && canOrder)
        RensiMenuItem(
            label: loc.vivo_order_favorites,
            icon: RensiIcons.sort,
            value: LiveChannelAction.orderFavorites),
      if (group == LiveGroupKind.recents)
        RensiMenuItem(
            label: loc.vivo_remove_recent,
            icon: RensiIcons.close,
            value: LiveChannelAction.removeRecent),
      RensiMenuItem(
          label: loc.epg_assign,
          icon: RensiIcons.edit,
          value: LiveChannelAction.assignGuide),
      RensiMenuItem(
          label: locked ? loc.vivo_unlock_channel : loc.vivo_lock_channel,
          icon: locked ? RensiIcons.unlock : RensiIcons.lock,
          value: LiveChannelAction.lock),
      RensiMenuItem(
          label: loc.vivo_hide_channel,
          icon: RensiIcons.hide,
          value: LiveChannelAction.hide),
    ],
  );
}

enum LiveGroupAction {
  lastChannel,
  pin,
  lock,
  hide,
  sortChannels,
  sortGroups,
  orderFavorites,
  hidden,
  preview,
  allSources,
  recordings,
}

/// Menú de grupos: OK mantenido o MENÚ sobre uno, y el botón «Opciones», que
/// actúa sobre el que está abierto.
Future<LiveGroupAction?> showLiveGroupMenu(
  BuildContext context, {
  required String title,
  required LiveGroup? group,
  required bool locked,
  String? lastChannel,
  required bool canOrderFavorites,

  /// Null = aquí no hay vista previa (teléfono).
  bool? preview,

  /// Null = solo hay una lista.
  bool? allSources,

  /// «Grabaciones»: lo grabado de los canales, a mano desde donde se ven.
  bool recordings = false,
}) {
  final loc = context.loc;
  final category = group?.kind == LiveGroupKind.category;
  return showRensiMenu<LiveGroupAction>(
    context,
    title: title,
    items: [
      if (lastChannel != null)
        RensiMenuItem(
            label: loc.vivo_last_channel(lastChannel),
            icon: RensiIcons.history,
            value: LiveGroupAction.lastChannel),
      if (recordings)
        RensiMenuItem(
            label: loc.ret_recordings,
            icon: RensiIcons.record,
            value: LiveGroupAction.recordings),
      if (category) ...[
        RensiMenuItem(
            label: group!.pinned ? loc.vivo_unpin_group : loc.vivo_pin_group,
            icon: group.pinned ? RensiIcons.chevronDown : RensiIcons.chevronUp,
            value: LiveGroupAction.pin),
        RensiMenuItem(
            label: locked ? loc.vivo_unlock_channel : loc.vivo_lock_channel,
            icon: locked ? RensiIcons.unlock : RensiIcons.lock,
            value: LiveGroupAction.lock),
        RensiMenuItem(
            label: loc.vivo_hide_group,
            icon: RensiIcons.hide,
            value: LiveGroupAction.hide),
      ],
      RensiMenuItem(
          label: loc.vivo_sort_channels,
          icon: RensiIcons.sort,
          value: LiveGroupAction.sortChannels),
      RensiMenuItem(
          label: loc.vivo_sort_groups,
          icon: RensiIcons.letter,
          value: LiveGroupAction.sortGroups),
      if (canOrderFavorites)
        RensiMenuItem(
            label: loc.vivo_order_favorites,
            icon: RensiIcons.favorite,
            value: LiveGroupAction.orderFavorites),
      RensiMenuItem(
          label: loc.vivo_hidden,
          icon: RensiIcons.show,
          value: LiveGroupAction.hidden),
      if (preview != null)
        RensiMenuItem(
            label: preview ? loc.vivo_preview_off : loc.vivo_preview_on,
            icon: RensiIcons.pip,
            value: LiveGroupAction.preview),
      if (allSources != null)
        RensiMenuItem(
            label: allSources ? loc.vivo_this_source : loc.vivo_all_sources,
            icon: RensiIcons.source,
            value: LiveGroupAction.allSources),
    ],
  );
}

Future<LiveChannelOrder?> chooseLiveChannelOrder(
        BuildContext context, LiveChannelOrder current,
        {required bool numbers}) =>
    remoteNavigable(context, () => showRensiChoice(
      context,
      title: context.loc.vivo_sort_channels,
      current: current,
      options: [
        (LiveChannelOrder.provider, context.loc.vivo_order_provider),
        (LiveChannelOrder.name, context.loc.vivo_order_name),
        if (numbers) (LiveChannelOrder.number, context.loc.vivo_order_number),
      ],
    ));

Future<LiveGroupOrder?> chooseLiveGroupOrder(
        BuildContext context, LiveGroupOrder current) =>
    remoteNavigable(context, () => showRensiChoice(
      context,
      title: context.loc.vivo_sort_groups,
      current: current,
      options: [
        (LiveGroupOrder.provider, context.loc.vivo_order_provider),
        (LiveGroupOrder.name, context.loc.vivo_order_name),
      ],
    ));

/// Cuánto retroceder en un canal con archivo de [days] días, en minutos.
Future<int?> chooseLiveRewind(BuildContext context, int days) =>
    remoteNavigable(context, () => showRensiChoice(
      context,
      title: context.loc.vivo_rewind,
      current: 30,
      options: [
        for (final m in const [15, 30]) (m, context.loc.vivo_rewind_min(m)),
        for (final h in const [1, 2, 4, 8, 12, 24])
          if (h <= days * 24) (h * 60, context.loc.vivo_rewind_h(h)),
      ],
    ));

/// Deja listo el PIN para poner un candado: si no hay, lo crea; si lo hay, lo
/// pide. False si se cancela.
Future<bool> preparePinForLock(BuildContext context) async {
  final service = ParentalService.instance;
  if (await service.hasPin()) {
    return context.mounted && await showParentalPinDialog(context);
  }
  if (!context.mounted) return false;
  final pin = await showNewParentalPinDialog(context);
  if (pin == null) return false;
  await service.setPin(pin);
  // Un alcance que trajera una copia empieza a proteger con este PIN.
  unawaited(TvHomeService.instance.privacyChanged());
  return true;
}
