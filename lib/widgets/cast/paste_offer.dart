// «¿Pegar lo enviado desde {aparato}?»: un texto escrito en el móvil o en la
// página del navegador solo entra en un campo de la TV si alguien lo acepta
// AQUÍ con el mando. Es la única vía por la que una clave llega desde la
// página web, que va sin cifrar por la wifi: por eso el foco nace en
// «Cancelar» y Atrás es no.
import 'dart:async';

import 'package:flutter/material.dart';

import 'package:rensi_iptv/design/design.dart';
import '../../l10n/localization_extension.dart';
import '../../services/app_navigator.dart';
import 'handoff_notice.dart';
import 'handoff_sheet.dart';

/// Lo que se pregunta. [preview] va vacío si [secret].
class PasteOffer {
  const PasteOffer({
    this.from = '',
    this.label = '',
    this.secret = false,
    this.length = 0,
    this.preview = '',
  });

  /// Nombre del aparato que lo envía, '' si no se sabe.
  final String from;

  /// Rótulo del campo donde caería.
  final String label;
  final bool secret;
  final int length;
  final String preview;
}

abstract final class PasteOffers {
  static bool _asking = false;
  static NavigatorState? _navigator;
  static Route<Object?>? _route;

  /// Hay una pregunta en pantalla (o esperando su turno).
  static bool get asking => _asking;

  /// Pregunta y devuelve true solo con OK sobre «Pegar». Una a la vez: con
  /// otra en curso, la nueva es «no». Si hay otro diálogo delante (el PIN
  /// parental, un panel), espera a que se cierre en vez de ponerse encima; a
  /// los [timeout] deja de esperar o se retira sola.
  static Future<bool> ask(
    PasteOffer offer, {
    Duration timeout = const Duration(seconds: 60),
    NavigatorState? navigator,
  }) async {
    if (_asking) return false;
    final nav = navigator ?? appNavigatorKey.currentState;
    if (nav == null) return false;
    _asking = true;
    final deadline = Timer(timeout, withdraw);
    try {
      while (_popupOnTop(nav)) {
        if (!deadline.isActive || !nav.mounted) return false;
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
      if (!deadline.isActive || !nav.mounted) return false;
      // Un aviso a la vez en pantalla: el que hubiera se quita (su acción
      // sigue en las opciones).
      AppHandoffNotices.instance.dismiss();
      final context = nav.context;
      final loc = context.loc;
      final future = showRensiDialog<bool>(
        nav.overlay?.context ?? context,
        title: offer.from.isEmpty
            ? loc.env_paste_title_unknown
            : loc.env_paste_title(handoffName(offer.from)),
        content: _PasteBody(offer),
        actions: [
          RensiDialogAction(
              label: loc.env_cancel, value: false, autofocus: true),
          RensiDialogAction(label: loc.env_paste_ok, value: true),
        ],
      );
      _navigator = nav;
      _route = _top(nav);
      return await future ?? false;
    } finally {
      deadline.cancel();
      _route = null;
      _navigator = null;
      _asking = false;
    }
  }

  /// Quita la pregunta (venció, o quien la hizo ya no la quiere): es «no».
  static void withdraw() {
    final route = _route, nav = _navigator;
    _route = null;
    if (route != null && nav != null && nav.mounted && route.isActive) {
      nav.removeRoute(route, false);
    }
  }

  static Route<Object?>? _top(NavigatorState nav) {
    Route<Object?>? top;
    nav.popUntil((r) {
      top = r;
      return true;
    });
    return top;
  }

  static bool _popupOnTop(NavigatorState nav) => _top(nav) is PopupRoute;
}

class _PasteBody extends StatelessWidget {
  const _PasteBody(this.offer);
  final PasteOffer offer;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final t = RensiType.of(context);
    final c = RensiColors.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (offer.label.isNotEmpty)
          Text(loc.env_paste_field(handoffName(offer.label)),
              style: t.body.copyWith(color: c.text2)),
        const SizedBox(height: RensiSpace.s2),
        if (offer.secret)
          Text(loc.env_paste_secret(offer.length),
              key: const ValueKey('pegar:clave'), style: t.bodyLarge)
        else
          // Lo enviado tal cual, sin dejar que cambie el sentido del resto.
          Text(handoffName(offer.preview),
              key: const ValueKey('pegar:texto'),
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
              style: t.bodyLarge),
        const SizedBox(height: RensiSpace.s3),
        Text(loc.env_paste_note, style: t.caption.copyWith(color: c.text2)),
      ],
    );
  }
}
