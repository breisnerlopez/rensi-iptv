import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/services/voice_search_service.dart';

/// Dictado para el asistente, con la misma reserva que Buscar: escucha dentro
/// de la app y, sin servicio de voz, sin permiso o si falla, abre el dictado
/// del sistema. Null si se cerró sin texto y ya se dijo por qué.
///
/// La frase llega entera ([VoiceSearchService] quita «busca…» o «pon…» para
/// Buscar; aquí esas palabras son la orden).
Future<String?> dictateToAssistant(
  BuildContext context, {
  VoiceSearchService? service,
}) async {
  final voice = service ?? voiceSearchService;
  final l = context.loc;
  final tag = _speechTag(Localizations.localeOf(context));
  var state = await voice.listenState();
  final system = await voice.isAvailable();
  if (!context.mounted) return null;

  if (state == ListenState.none && !system) {
    RensiToast.show(context, l.asi_no_voice, isError: true);
    return null;
  }
  if (state == ListenState.ask) {
    final go = await showRensiDialog<bool>(
      context,
      title: l.nav_voice_mic_title,
      message: l.nav_voice_mic_body,
      actions: [
        RensiDialogAction(
          label: l.nav_voice_mic_allow,
          value: true,
          autofocus: true,
          style: RensiButtonStyle.primary,
        ),
        RensiDialogAction(
          label: system ? l.nav_voice_use_system : l.nav_voice_mic_later,
          value: false,
        ),
      ],
    );
    if (go == null || !context.mounted) return null;
    if (go) {
      state = await voice.askMicrophone()
          ? ListenState.granted
          : ListenState.denied;
      if (!context.mounted) return null;
    } else if (!system) {
      return null;
    } else {
      state = ListenState.denied;
    }
  }

  VoiceResult? result;
  if (state == ListenState.granted) {
    result = await voice.listen(localeTag: tag, raw: true);
    if (!context.mounted || result.outcome == VoiceOutcome.cancelled) {
      return null;
    }
  }
  if (result == null || result.outcome == VoiceOutcome.failed) {
    if (!system) {
      RensiToast.show(
          context,
          state == ListenState.denied
              ? l.nav_voice_mic_denied
              : l.bus_voice_failed,
          isError: true);
      return null;
    }
    result = await voice.dictate(
        localeTag: tag, prompt: l.asi_empty_title, raw: true);
    if (!context.mounted) return null;
  }
  switch (result.outcome) {
    case VoiceOutcome.recognized:
      return result.text;
    case VoiceOutcome.cancelled:
      return null;
    case VoiceOutcome.nothingHeard:
      RensiToast.show(context, l.bus_voice_nothing);
    case VoiceOutcome.offline:
      RensiToast.show(context, l.bus_voice_offline, isError: true);
    case VoiceOutcome.failed:
      RensiToast.show(context, l.bus_voice_failed, isError: true);
  }
  return null;
}

/// La app sabe el idioma pero no el país; el reconocedor acierta más con el
/// acento del equipo («es-PE» en vez de «es»).
String _speechTag(Locale locale) {
  if (locale.countryCode != null) return locale.toLanguageTag();
  for (final device in WidgetsBinding.instance.platformDispatcher.locales) {
    if (device.languageCode == locale.languageCode &&
        device.countryCode != null) {
      return '${device.languageCode}-${device.countryCode}';
    }
  }
  return locale.languageCode;
}
