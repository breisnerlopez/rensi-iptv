import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/legal/rensi_licenses.dart';

/// Textos de licencia de un programa. Con el mando, ARRIBA y ABAJO avanzan
/// casi una pantalla; con el dedo se desplaza como cualquier texto.
class LicenseTextScreen extends StatefulWidget {
  const LicenseTextScreen({super.key, required this.package});

  final LicensedPackage package;

  @override
  State<LicenseTextScreen> createState() => _LicenseTextScreenState();
}

class _LicenseTextScreenState extends State<LicenseTextScreen> {
  final _scroll = ScrollController();

  /// Párrafos de todas las licencias; null separa una de otra. La lista es
  /// perezosa: la GPL entera son cientos de párrafos.
  late final List<LicenseParagraph?> _paragraphs = [
    for (final (i, e) in widget.package.entries.indexed) ...[
      if (i > 0) null,
      ...e.paragraphs,
    ],
  ];

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    final way = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowDown || LogicalKeyboardKey.channelDown => 1,
      LogicalKeyboardKey.arrowUp || LogicalKeyboardKey.channelUp => -1,
      _ => 0,
    };
    if (way == 0) return KeyEventResult.ignored;
    if (event is KeyUpEvent || !_scroll.hasClients) {
      return KeyEventResult.handled;
    }
    final p = _scroll.position;
    // El alto total de una lista perezosa es una estimación: se avanza por
    // pasos y el final lo pone la propia lista.
    _scroll.animateTo(
      (p.pixels + way * p.viewportDimension * 0.8).clamp(
        p.minScrollExtent,
        p.maxScrollExtent,
      ),
      duration: event is KeyRepeatEvent
          ? const Duration(milliseconds: 60)
          : RensiMotion.scroll,
      curve: Curves.easeOutCubic,
    );
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final m = RensiMetrics.of(context);
    return RensiScreen(
      appBar: m.isTv ? null : AppBar(title: Text(widget.package.name)),
      child: Builder(
        builder: (context) {
          final c = RensiColors.of(context);
          final t = RensiType.of(context);
          return Focus(
            autofocus: true,
            onKeyEvent: _onKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (m.isTv)
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      m.marginH,
                      m.marginV,
                      m.marginH,
                      RensiSpace.s3,
                    ),
                    child: Text(
                      widget.package.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t.title.copyWith(color: c.text),
                    ),
                  ),
                Expanded(
                  child: Scrollbar(
                    controller: _scroll,
                    thumbVisibility: m.isTv,
                    child: ListView.builder(
                      controller: _scroll,
                      padding: EdgeInsets.fromLTRB(
                        m.marginH,
                        0,
                        m.marginH,
                        m.marginV + RensiSpace.s4,
                      ),
                      itemCount: _paragraphs.length,
                      itemBuilder: (context, i) {
                        final p = _paragraphs[i];
                        if (p == null) {
                          return Padding(
                            padding: const EdgeInsets.symmetric(
                              vertical: RensiSpace.s4,
                            ),
                            child: ColoredBox(
                              color: c.hairline2,
                              child: const SizedBox(height: 1),
                            ),
                          );
                        }
                        final centered =
                            p.indent == LicenseParagraph.centeredIndent;
                        return Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: Padding(
                            // Los textos legales están en inglés en todos los
                            // idiomas de la app.
                            padding: EdgeInsets.only(
                              bottom: RensiSpace.s3,
                              left: centered ? 0 : p.indent * RensiSpace.s4,
                            ),
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 720),
                              child: SizedBox(
                                width: centered ? double.infinity : null,
                                child: Text(
                                  p.text,
                                  textDirection: TextDirection.ltr,
                                  textAlign: centered
                                      ? TextAlign.center
                                      : TextAlign.left,
                                  style: t.body.copyWith(color: c.text2),
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
