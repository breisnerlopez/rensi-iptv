// «Estás grabando {canal}.» Se pregunta CADA vez que ver otra cosa pediría una
// segunda conexión. El foco empieza en «Parar y cambiar»; ATRÁS es quedarse.
import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/components/overlays.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/services/dvr/recording_switch.dart';

Future<RecordingSwitchChoice> askRecordingSwitch(
  BuildContext context, {
  required String channel,
  required RecordingSwitchPlan plan,
  bool overVideo = false,
}) async {
  final loc = context.loc;
  final max = plan.max;
  final answer = await showRensiDialog<RecordingSwitchChoice>(
    context,
    overVideo: overVideo,
    title: loc.ret_rec_switch_title(channel),
    // Sin dato, o sin sitio: no se ofrece seguir, y se dice por qué.
    message: plan.canKeep
        ? null
        : max == null
            ? loc.ret_rec_switch_unknown
            : loc.ret_rec_switch_full(max),
    actions: [
      RensiDialogAction(
        label: loc.ret_rec_switch_stop,
        value: RecordingSwitchChoice.stop,
        autofocus: true,
      ),
      if (plan.canKeep)
        RensiDialogAction(
          label: loc.ret_rec_switch_keep(plan.needed, max!),
          value: RecordingSwitchChoice.keep,
        ),
      RensiDialogAction(
        label: loc.ret_rec_switch_stay,
        value: RecordingSwitchChoice.stay,
      ),
    ],
  );
  return answer ?? RecordingSwitchChoice.stay;
}
