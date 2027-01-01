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

/// Texto que viene de otro miembro, listo para pintarse: sin caracteres de
/// control ni marcas que cambien la dirección del texto, en una línea y con
/// tope. Lo recibido se trata como hostil.
String groupSafe(String raw, [int max = 120]) {
  final clean = raw
      .replaceAll(
          RegExp('[\u0000-\u001F\u007F-\u009F\u200E\u200F\u202A-\u202E'
              '\u2066-\u2069]'),
          ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  if (clean.runes.length <= max) return clean;
  return '${String.fromCharCodes(clean.runes.take(max)).trim()}…';
}

/// Un apodo ajeno (tope de la app: 20; se aceptan hasta 24).
String groupNick(String raw) => groupSafe(raw, 24);
