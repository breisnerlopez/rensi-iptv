import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';

/// Página de «Mi grupo» con su cabecera: título, línea de contexto y, al
/// tacto, la flecha de volver. En la TV se vuelve con ATRÁS.
class GroupPage extends StatelessWidget {
  const GroupPage({
    super.key,
    required this.title,
    this.subtitle,
    required this.child,
  });

  final String title;
  final String? subtitle;
  final Widget child;

  @override
  Widget build(BuildContext context) => RensiScreen(
        child: SafeArea(
          bottom: false,
          child: Builder(builder: (context) {
            final t = RensiType.of(context);
            final c = RensiColors.of(context);
            final m = RensiMetrics.of(context);
            return Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 820),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: EdgeInsetsDirectional.fromSTEB(
                          m.marginH, m.isTv ? m.marginV : 4, m.marginH, 12),
                      child: Row(children: [
                        if (!m.isTv) ...[
                          const BackButton(),
                          const SizedBox(width: RensiSpace.s1),
                        ],
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Semantics(
                                header: true,
                                child: Text(title,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: t.title.copyWith(color: c.text)),
                              ),
                              if (subtitle != null && subtitle!.isNotEmpty)
                                Text(subtitle!,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: t.label.copyWith(color: c.text2)),
                            ],
                          ),
                        ),
                      ]),
                    ),
                    Expanded(child: child),
                  ],
                ),
              ),
            );
          }),
        ),
      );
}

/// Espera con rótulo: ninguna pausa sin decir qué pasa. Lleva foco para que
/// el mando no se quede en el aire mientras tanto.
class GroupLoading extends StatelessWidget {
  const GroupLoading({super.key, required this.label});
  final String label;

  @override
  Widget build(BuildContext context) {
    final c = RensiColors.of(context);
    return Focus(
      autofocus: true,
      debugLabel: 'grupo:cargando',
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            RensiLoadingDots(color: c.text2),
            const SizedBox(height: RensiSpace.s4),
            Semantics(
              liveRegion: true,
              child: Text(
                label,
                textAlign: TextAlign.center,
                style: RensiType.of(context).bodyLarge.copyWith(color: c.text2),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Carátula pequeña de una fila. [tmdbPoster] es la ruta en TMDb (lo único
/// que viaja por el grupo); [fallback], la de mi catálogo si la tengo.
class GroupThumb extends StatelessWidget {
  const GroupThumb({
    super.key,
    required this.title,
    this.tmdbPoster = '',
    this.fallback,
  });

  final String title;
  final String tmdbPoster;
  final String? fallback;

  /// Solo una ruta de TMDb bien formada: lo recibido se trata como hostil.
  static final _path = RegExp(r'^/[A-Za-z0-9_\-]+\.(?:jpg|jpeg|png|webp)$');

  static String? urlOf(String tmdbPoster) => _path.hasMatch(tmdbPoster)
      ? 'https://image.tmdb.org/t/p/w342$tmdbPoster'
      : null;

  @override
  Widget build(BuildContext context) {
    final tv = RensiMetrics.of(context).isTv;
    final w = tv ? 44.0 : 48.0;
    final own = (fallback ?? '').trim();
    return ExcludeSemantics(
      child: SizedBox(
        width: w,
        height: w * 1.5,
        child: RensiArtwork(
          url: urlOf(tmdbPoster) ?? (own.isEmpty ? null : own),
          title: title,
          compactFallback: true,
          maxDecodeWidth: 200,
        ),
      ),
    );
  }
}

/// Texto que viene de otro miembro (o que va a salir hacia ellos), listo para
/// pintarse: en una línea, con tope, y sin nada que no se vea pero cambie lo
/// que se ve. Lo recibido se trata como hostil.
///
/// Fuera: caracteres de control; marcas de dirección (U+061C, U+200E/F,
/// U+202A–E, U+2066–9); los de ancho cero (U+200B–D, U+2060, U+FEFF); los
/// «tag» (U+E0000–E007F); y las marcas combinadas apiladas (más de cuatro
/// seguidas no las escribe ningún idioma: es texto para descuadrar filas).
/// El corte es por grafemas: no parte un emoji ni una letra con su acento.
String groupSafe(String raw, [int max = 120]) {
  final clean = raw
      .replaceAll(_unseen, ' ')
      .replaceAll(_zeroWidth, '')
      .replaceAllMapped(_stacked, (m) => m[1]!)
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  final letters = clean.characters;
  if (letters.length <= max) return clean;
  return '${letters.take(max).toString().trim()}…';
}

final _unseen = RegExp(
    '[\u0000-\u001F\u007F-\u009F\u061C\u200E\u200F\u202A-\u202E'
    '\u2066-\u2069\u2028\u2029]');
final _zeroWidth =
    RegExp('[\u200B-\u200D\u2060\uFEFF\u{E0000}-\u{E007F}]', unicode: true);
final _stacked = RegExp(r'(\p{M}{4})\p{M}+', unicode: true);

/// Un apodo ajeno (tope de la app: 20; se aceptan hasta 24).
String groupNick(String raw) => groupSafe(raw, 24);
