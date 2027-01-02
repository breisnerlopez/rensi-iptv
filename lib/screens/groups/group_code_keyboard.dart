import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/services/groups/group_crypto.dart';

/// Teclado propio para el código de invitación: las 32 teclas de su alfabeto
/// (sin O, I, L ni U) más borrar y vaciar. Se maneja con la cruceta y OK; el
/// del sistema taparía media pantalla y ofrece letras que el código no tiene.
///
/// Siempre de izquierda a derecha, también en árabe: el código se lee así.
class GroupCodeKeyboard extends StatelessWidget {
  const GroupCodeKeyboard({
    super.key,
    required this.onKey,
    required this.onBackspace,
    required this.onClear,
    this.enabled = true,
    this.autofocus = true,
    this.keyExtent = 48,
    this.firstKey,
  });

  final ValueChanged<String> onKey;
  final VoidCallback onBackspace;
  final VoidCallback onClear;

  /// Con el código completo las letras se apagan: solo queda borrar.
  final bool enabled;
  final bool autofocus;
  final double keyExtent;

  /// El nodo de la primera tecla, para devolverle el foco.
  final FocusNode? firstKey;

  static const columns = 8;
  static const _gap = RensiSpace.s1;

  double get width => columns * keyExtent + (columns - 1) * _gap;

  @override
  Widget build(BuildContext context) {
    final l = context.loc;
    final letters = GroupCode.alphabet.split('');
    Widget row(List<Widget> keys) => Padding(
          padding: const EdgeInsets.only(bottom: _gap),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            for (final (i, k) in keys.indexed) ...[
              if (i > 0) const SizedBox(width: _gap),
              k,
            ],
          ]),
        );
    final wide = (width - _gap) / 2;
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var r = 0; r < letters.length ~/ columns; r++)
              row([
                for (var i = r * columns; i < (r + 1) * columns; i++)
                  _Key(
                    key: ValueKey('f:grupo-teclado:${letters[i]}'),
                    width: keyExtent,
                    height: keyExtent,
                    label: letters[i],
                    enabled: enabled,
                    autofocus: autofocus && i == 0,
                    focusNode: i == 0 ? firstKey : null,
                    onTap: () => onKey(letters[i]),
                  ),
              ]),
            row([
              _Key(
                key: const ValueKey('f:grupo-teclado:borrar'),
                width: wide,
                height: keyExtent,
                icon: RensiIcons.backspace,
                label: l.grupos_key_backspace,
                autofocus: autofocus && !enabled,
                onTap: onBackspace,
              ),
              _Key(
                key: const ValueKey('f:grupo-teclado:vaciar'),
                width: wide,
                height: keyExtent,
                icon: RensiIcons.close,
                label: l.grupos_key_clear,
                onTap: onClear,
              ),
            ]),
          ],
      ),
    );
  }
}

class _Key extends StatelessWidget {
  const _Key({
    super.key,
    required this.width,
    required this.height,
    required this.label,
    required this.onTap,
    this.icon,
    this.enabled = true,
    this.autofocus = false,
    this.focusNode,
  });

  final double width, height;
  final String label;
  final IconData? icon;
  final VoidCallback onTap;
  final bool enabled, autofocus;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    final c = RensiColors.of(context);
    return SizedBox(
      width: width,
      height: height,
      child: RensiFocusable(
        autofocus: autofocus,
        focusNode: focusNode,
        enabled: enabled,
        onPressed: onTap,
        semanticLabel: label,
        fill: c.surface2,
        reveal: const RensiReveal.none(),
        child: Center(
          child: Builder(
            builder: (context) => ExcludeSemantics(
              child: icon != null
                  ? Row(mainAxisSize: MainAxisSize.min, children: [
                      Icon(icon, size: 22, color: RensiTone.of(context).primary),
                      const SizedBox(width: RensiSpace.s2),
                      Flexible(
                        child: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: RensiType.of(context).bodyStrong.copyWith(
                              color: RensiTone.of(context).primary),
                        ),
                      ),
                    ])
                  // A tamaño fijo: la tecla no crece con el texto.
                  : MediaQuery.withNoTextScaling(
                      child: Text(
                        label,
                        // La letra de «tecla» del sistema, un paso por encima
                        // para leerla desde el sofá.
                        style: RensiType.of(context)
                            .title
                            .copyWith(
                              color: enabled
                                  ? RensiTone.of(context).primary
                                  : c.textDisabled,
                            )
                            .weight(700),
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}
