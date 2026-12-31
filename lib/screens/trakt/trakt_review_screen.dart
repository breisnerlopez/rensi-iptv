import 'package:flutter/material.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/redesign/rensi_widgets.dart';
import 'package:rensi_iptv/screens/trakt/trakt_widgets.dart';
import 'package:rensi_iptv/services/trakt/trakt_outbox.dart';
import 'package:rensi_iptv/services/trakt/trakt_service.dart';
import 'package:rensi_iptv/services/trakt/trakt_store.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';

/// Vista previa de la primera subida: nada de lo que había en este aparato
/// llega a Trakt sin que el usuario lo diga, y aquí decide también qué pasa con
/// lo que vea después («Solo recibir» apaga «Enviar a Trakt lo que veo»). Salir con ATRÁS no decide nada y
/// la pregunta queda en Ajustes.
class TraktReviewScreen extends StatefulWidget {
  const TraktReviewScreen({super.key, this.service});

  final TraktService? service;

  @override
  State<TraktReviewScreen> createState() => _TraktReviewScreenState();
}

class _TraktReviewScreenState extends State<TraktReviewScreen> {
  late final TraktService _service = widget.service ?? TraktService.instance;
  late final _plan = _service.plan;
  final Set<String> _skip = {};
  bool _listing = false;

  void _decide({bool send = false, bool receiveOnly = false}) {
    // El envío (una petición por segundo) sigue en segundo plano.
    _service.decideUpload(
        send: send, receiveOnly: receiveOnly, shown: _plan, skip: _skip);
    Navigator.of(context).pop(true);
  }

  void _toggle(String key) =>
      setState(() => _skip.contains(key) ? _skip.remove(key) : _skip.add(key));

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final r = rensi(context);
    final tv = ResponsiveHelper.isDesktopOrTV(context);
    final ops = _plan.ops;
    final counts = [
      if (_plan.watched > 0) loc.trk_review_watched(_plan.watched),
      if (_plan.positions > 0) loc.trk_review_positions(_plan.positions),
      if (_plan.wishes > 0) loc.trk_review_wishes(_plan.wishes),
    ].join(' · ');

    // (clave, texto, qué supone, acción)
    final choices = <(String, String, String, VoidCallback?)>[
      (
        'enviar',
        _skip.isEmpty ? loc.trk_review_all : loc.trk_review_send,
        loc.trk_review_all_sub,
        _skip.length < ops.length ? () => _decide(send: true) : null,
      ),
      ('solo_nuevo', loc.trk_review_new, loc.trk_review_new_sub, _decide),
      (
        'solo_recibir',
        loc.trk_review_receive,
        loc.trk_review_receive_sub,
        () => _decide(receiveOnly: true),
      ),
    ];
    // Con la lista delante, solo botones; en el resumen, cada opción dice lo
    // que supone.
    final actions = [
      for (final (id, label, _, onPressed) in choices)
        TraktButton(
          key: ValueKey('f:trakt:$id'),
          label: label,
          primary: id == 'enviar',
          onPressed: onPressed,
        ),
    ];
    final buttons = Wrap(spacing: 12, runSpacing: 10, children: actions);
    final header = [
      Text(loc.trk_review_title, style: Theme.of(context).textTheme.titleLarge),
      const SizedBox(height: 8),
      Text(counts, style: const TextStyle(fontSize: 17, height: 1.4)),
    ];

    final list = ListView.builder(
      itemCount: ops.length,
      itemBuilder: (context, i) {
        final op = ops[i];
        final on = !_skip.contains(op.target);
        return Semantics(
          checked: on,
          child: TraktRow(
            key: ValueKey('f:trakt:op:${op.target}'),
            autofocus: tv && i == 0,
            leading: Icon(on ? Icons.check_box : Icons.check_box_outline_blank),
            title: op.ref?.label ?? op.title,
            subtitle: switch (op.type) {
              TraktOpType.pause => '${op.progress.round()} %',
              TraktOpType.history => MaterialLocalizations.of(
                context,
              ).formatShortDate(op.at),
              _ => null,
            },
            onTap: () => _toggle(op.target),
          ),
        );
      },
    );

    // ATRÁS desde la lista vuelve al resumen; desde el resumen, sale.
    return PopScope(
      canPop: !_listing,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) setState(() => _listing = false);
      },
      child: Scaffold(
        appBar: tv ? null : AppBar(),
        body: SafeArea(
          child: RensiSafeColumn(
            child: _listing
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ...header,
                      const SizedBox(height: 12),
                      if (!tv) ...[buttons, const SizedBox(height: 12)],
                      Expanded(
                        // En TV los botones van al lado: con DERECHA se llega
                        // desde cualquier fila, sin volver arriba del todo.
                        child: tv
                            ? Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(child: list),
                                  const SizedBox(width: 24),
                                  SizedBox(
                                    width: 210,
                                    child: FocusTraversalGroup(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.stretch,
                                        children: [
                                          for (final a in actions) ...[
                                            a,
                                            const SizedBox(height: 6),
                                          ],
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                              )
                            : list,
                      ),
                    ],
                  )
                : Center(
                    child: SingleChildScrollView(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 600),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            ...header,
                            const SizedBox(height: 16),
                            Text(
                              loc.trk_review_body,
                              style: TextStyle(
                                fontSize: 16,
                                height: 1.4,
                                color: r.text2,
                              ),
                            ),
                            if (ops.length > TraktOutbox.firstDayCap) ...[
                              const SizedBox(height: 8),
                              Text(
                                loc.trk_review_cap(TraktOutbox.firstDayCap),
                                style: TextStyle(
                                  fontSize: 14,
                                  height: 1.4,
                                  color: r.text2,
                                ),
                              ),
                            ],
                            const SizedBox(height: 16),
                            TraktButton(
                              key: const ValueKey('f:trakt:revisar'),
                              label: loc.trk_review_list,
                              autofocus: tv,
                              onPressed: () => setState(() => _listing = true),
                            ),
                            const SizedBox(height: 8),
                            for (final (id, label, sub, onTap) in choices)
                              TraktRow(
                                key: ValueKey('f:trakt:$id'),
                                title: label,
                                subtitle: sub,
                                onTap: onTap,
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}
