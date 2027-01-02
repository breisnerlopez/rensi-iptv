// Lo que el receptor de casting dibuja en la TV: el código de emparejamiento,
// los avisos de lo que ordena el teléfono y la pregunta para recibir la
// configuración. Todo cuelga del navegador raíz (ver CastReceiverRuntime).
import '../../services/commands/tv_only_prompts.dart';
import 'package:rensi_iptv/design/design.dart';
import 'dart:async';

import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../l10n/localization_extension.dart';
import '../../redesign/rensi_widgets.dart';
import '../../services/cast/cast_receiver_session.dart';
import '../../utils/app_themes.dart';
import '../../utils/responsive_helper.dart';

/// Muestra el código como diálogo (retiene el foco; ATRÁS u OK lo cierran) o,
/// con vídeo en marcha, como tarjeta que no estorba.
class CastPinPresenter {
  Route<void>? _route;
  OverlayEntry? _card;
  Object? _prompt;

  final _code = ValueNotifier('');

  bool get visible => _route != null || _card != null;

  /// El código cambia tras cada emparejamiento, quizá con otro teléfono esperando.
  void update(String pin) => _code.value = pin;

  void show(NavigatorState nav, String pin,
      {required bool compact,
      required VoidCallback onClosed,
      VoidCallback? onManage}) {
    if (visible) return;
    _code.value = pin;
    if (compact) {
      final overlay = nav.overlay;
      if (overlay == null) return;
      final card = _card = OverlayEntry(
          builder: (_) => ValueListenableBuilder<String>(
              valueListenable: _code,
              builder: (_, code, __) => _PinCard(pin: code)));
      overlay.insert(card);
      // No es un diálogo, pero es una pregunta de esta pantalla: mientras el
      // código está a la vista, nadie de fuera pulsa teclas ni escribe.
      _prompt = TvOnlyPrompts.enter('codigo');
      return;
    }
    final route = _route = RawDialogRoute<void>(
      barrierDismissible: false,
      barrierColor: null,
      transitionDuration: const Duration(milliseconds: 120),
      pageBuilder: (_, __, ___) => ValueListenableBuilder<String>(
          valueListenable: _code,
          builder: (_, code, __) => _PinScreen(pin: code, onManage: onManage)),
    );
    unawaited(nav.push(route).whenComplete(() {
      if (!identical(_route, route)) return;
      _route = null;
      onClosed();
    }));
  }

  void hide() {
    _card?.remove();
    _card = null;
    final prompt = _prompt;
    _prompt = null;
    if (prompt != null) TvOnlyPrompts.leave(prompt);
    final route = _route;
    _route = null;
    if (route != null && route.isActive) route.navigator?.removeRoute(route);
  }
}

class _PinScreen extends StatelessWidget {
  const _PinScreen({required this.pin, this.onManage});
  final String pin;

  /// Abre los teléfonos emparejados. null = no hay ninguno.
  final VoidCallback? onManage;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final r = rensi(context);
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: Theme.of(context).scaffoldBackgroundColor,
      child: Center(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(RensiIcons.castOn, color: r.accent, size: 48),
              const SizedBox(height: 16),
              Text(loc.cst_pair_title,
                  style: TextStyle(
                      color: scheme.onSurface,
                      fontSize: AppThemes.tenFoot(context, AppThemes.h2Size),
                      fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              Text(loc.cst_pair_body,
                  style: TextStyle(
                      color: r.text2,
                      fontSize: AppThemes.tenFoot(context, AppThemes.bodySize))),
              const SizedBox(height: 24),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 40, vertical: 20),
                decoration: BoxDecoration(
                  color: scheme.surface,
                  borderRadius: RensiRadius.containerAll,
                  border: Border.all(color: r.accent, width: 2),
                ),
                child: Text(
                  pin,
                  // Los dígitos se leen de izquierda a derecha en todo idioma.
                  textDirection: TextDirection.ltr,
                  style: TextStyle(
                      color: r.accent,
                      fontSize: AppThemes.tenFoot(context, 60),
                      letterSpacing: 14,
                      fontWeight: FontWeight.bold),
                ),
              ),
              const SizedBox(height: 24),
              FilledButton(
                autofocus: true,
                onPressed: () => Navigator.of(context).pop(),
                child: Text(loc.cst_pair_close),
              ),
              if (onManage != null) ...[
                const SizedBox(height: 12),
                TextButton(
                    onPressed: onManage, child: Text(loc.cst_trusted_phones)),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _PinCard extends StatelessWidget {
  const _PinCard({required this.pin});
  final String pin;

  @override
  Widget build(BuildContext context) {
    final inset = ResponsiveHelper.safeInset(context);
    final r = rensi(context);
    return PositionedDirectional(
      top: inset / 2,
      end: inset,
      child: IgnorePointer(
        child: _Panel(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(context.loc.cst_pair_body,
                  style: TextStyle(
                      color: r.text2,
                      fontSize: AppThemes.tenFoot(context, AppThemes.labelSize))),
              const SizedBox(height: 4),
              Text(pin,
                  textDirection: TextDirection.ltr,
                  style: TextStyle(
                      color: r.accent,
                      fontSize: AppThemes.tenFoot(context, 32),
                      letterSpacing: 6,
                      fontWeight: FontWeight.bold)),
            ],
          ),
        ),
      ),
    );
  }
}

class _Panel extends StatelessWidget {
  const _Panel({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Material(
        color: rensi(context).surface2,
        borderRadius: RensiRadius.containerAll,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          child: child,
        ),
      );
}

/// Texto del aviso de una orden del teléfono.
String castNoticeText(AppLocalizations loc, CastNotice n) {
  final who = n.peerName.isEmpty ? loc.cst_unknown_phone : n.peerName;
  final track = n.detail.isEmpty ? loc.cast_subtitles_off : n.detail;
  return switch (n.kind) {
    CastNoticeKind.sentFrom => loc.cst_sent_from(who),
    CastNoticeKind.next ||
    CastNoticeKind.previous ||
    CastNoticeKind.jumped =>
      loc.cst_notice_item(n.detail),
    CastNoticeKind.audio => loc.cst_notice_audio(n.detail),
    CastNoticeKind.subtitle => loc.cst_notice_subtitle(track),
    CastNoticeKind.rate => loc.cst_notice_rate(n.detail),
    CastNoticeKind.subtitleDelay => loc.cst_notice_sub_delay(n.detail),
    CastNoticeKind.audioDelay => loc.cst_notice_audio_delay(n.detail),
    CastNoticeKind.stopped => loc.cst_notice_stopped(who),
    CastNoticeKind.pinAsked => n.detail.isEmpty
        ? loc.pta_pin_asked_protected(who)
        : loc.pta_pin_asked(who, n.detail),
  };
}

/// Aviso breve arriba a la derecha. Uno solo: el nuevo sustituye al anterior.
class CastToastPresenter {
  static const _visible = Duration(seconds: 3);

  OverlayEntry? _entry;
  Timer? _timer;

  /// [until]: se queda hasta entonces (o hasta [hide]) en vez de unos segundos.
  void show(OverlayState overlay, CastNotice notice, {DateTime? until}) {
    // En el siguiente fotograma: «enviado desde» llega a la vez que se abre el
    // reproductor, y su ruta taparía un aviso puesto antes.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _remove();
      if (!overlay.mounted) return;
      final entry = _entry = OverlayEntry(builder: (_) => _Toast(notice));
      overlay.insert(entry);
      final left = until?.difference(DateTime.now());
      _timer = Timer(
          left == null || left.isNegative ? _visible : left, _remove);
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  void _remove() {
    _timer?.cancel();
    _entry?.remove();
    _entry = null;
  }

  void hide() => _remove();

  void dispose() => _remove();
}

class _Toast extends StatelessWidget {
  const _Toast(this.notice);
  final CastNotice notice;

  @override
  Widget build(BuildContext context) {
    final inset = ResponsiveHelper.safeInset(context);
    final width = MediaQuery.sizeOf(context).width;
    return PositionedDirectional(
      top: inset / 2,
      end: inset,
      child: IgnorePointer(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: width * 0.5),
          child: _Panel(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(RensiIcons.castOn,
                    color: rensi(context).accent, size: 20),
                const SizedBox(width: 10),
                Flexible(
                  child: Text(
                    castNoticeText(context.loc, notice),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        color: Theme.of(context).colorScheme.onSurface,
                        fontSize:
                            AppThemes.tenFoot(context, AppThemes.labelSize)),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Pregunta en la TV si acepta la configuración de [phone]. ATRÁS = no.
Future<bool> askReceiveConfig(NavigatorState nav, String phone) async {
  final loc = nav.context.loc;
  // Puede llegar con el Inicio delante, que se rehace: con el diálogo de la
  // casa el foco no se le escapa.
  // Solo se contesta delante de la TV, llegue por donde llegue la tecla.
  final prompt = TvOnlyPrompts.enter('¿Recibir la configuración?');
  try {
    final ok = await showRensiDialog<bool>(
      nav.context,
      title: loc.cst_config_title,
      message:
          loc.cst_config_body(phone.isEmpty ? loc.cst_unknown_phone : phone),
      dismissible: false,
      actions: [
        // Sobrescribe la TV entera: aceptar exige moverse hasta el botón.
        RensiDialogAction(
            label: loc.cst_config_reject, value: false, autofocus: true),
        RensiDialogAction(
            label: loc.cst_config_accept,
            value: true,
            style: RensiButtonStyle.primary),
      ],
    );
    return ok ?? false;
  } finally {
    TvOnlyPrompts.leave(prompt);
  }
}

/// «¿Sigues ahí?» en la TV. Se retira sola si contesta el teléfono; ATRÁS = no.
class CastStillThereDialog {
  Route<bool>? _route;

  void show(NavigatorState nav, void Function(bool goOn) onAnswer) {
    if (_route != null) return;
    final route = _route = DialogRoute<bool>(
      context: nav.context,
      barrierDismissible: false,
      builder: (context) {
        final loc = context.loc;
        return RensiModalFocus(
            child: AlertDialog(
          title: Text(loc.cst_still_title),
          content: Text(loc.cst_still_body),
          actions: [
            FilledButton(
              autofocus: true,
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(loc.cst_still_yes),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: Text(loc.cst_stop),
            ),
          ],
        ));
      },
    );
    unawaited(nav.push(route).then((ok) {
      if (!identical(_route, route)) return;
      _route = null;
      onAnswer(ok ?? false);
    }));
  }

  void hide() {
    final route = _route;
    _route = null;
    if (route != null && route.isActive) route.navigator?.removeRoute(route);
  }
}

/// En la TV: cómo acabó «Enviar mi configuración a la TV».
///
/// [videoAdjusted]: el decodificador o la salida de vídeo elegidos en el otro
/// aparato no valen en este y se han dejado en «Automático» (`DeviceFit`).
void showCastTvMessage(
  NavigatorState nav, {
  required bool ok,
  bool videoAdjusted = false,
}) {
  final loc = nav.context.loc;
  ScaffoldMessenger.maybeOf(nav.context)?.showSnackBar(SnackBar(
      // Con el aviso hay más que leer.
      duration: Duration(seconds: ok && videoAdjusted ? 12 : 4),
      content: Text([
        ok ? loc.cst_config_done : loc.cst_config_failed,
        if (ok && videoAdjusted) loc.bak_fit_note,
      ].join('\n'))));
}
