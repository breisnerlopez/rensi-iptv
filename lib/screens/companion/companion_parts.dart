// Piezas comunes de «Manejar la TV»: el estado a pantalla completa (buscando,
// vacío, error), el aviso breve y la fila de un título.
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:rensi_iptv/design/design.dart';

import '../../controllers/companion_models.dart';
import '../../l10n/localization_extension.dart';
import 'companion_texts.dart';

/// Altura mínima de todo lo que se pulsa.
const double kCompanionTap = 56;

/// Dice [text] abajo y al lector de pantalla.
void companionSay(BuildContext context, String text, {bool error = false}) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  final c = RensiColors.of(context);
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      behavior: SnackBarBehavior.floating,
      backgroundColor: c.surface3,
      duration: Duration(seconds: error ? 5 : 3),
      content: Row(
        children: [
          Icon(error ? RensiIcons.warning : RensiIcons.check,
              color: error ? c.errorText : c.ok, size: 20),
          const SizedBox(width: RensiSpace.s3),
          Expanded(child: Text(text, style: TextStyle(color: c.text))),
        ],
      ),
    ));
}

/// Anuncia [text] al lector sin pintarlo (un cambio que ya se ve).
void companionAnnounce(BuildContext context, String text) {
  // ignore: deprecated_member_use
  SemanticsService.announce(text, Directionality.of(context));
}

/// Esperando algo, con su frase.
class CompanionBusy extends StatelessWidget {
  const CompanionBusy(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) {
    final c = RensiColors.of(context);
    final t = RensiType.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(RensiSpace.s5),
        child: Semantics(
          liveRegion: true,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox.square(
                dimension: 32,
                child: CircularProgressIndicator(
                    strokeWidth: 3, color: c.accentText),
              ),
              const SizedBox(height: RensiSpace.s4),
              Text(text,
                  textAlign: TextAlign.center,
                  style: t.body.copyWith(color: c.text2)),
            ],
          ),
        ),
      ),
    );
  }
}

/// Un estado que ocupa la pantalla: qué pasa, por qué y qué se puede hacer.
/// Siempre cabe (se desplaza) y siempre tiene salida.
class CompanionState extends StatelessWidget {
  const CompanionState({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
    this.detail,
    this.action,
    this.onAction,
    this.secondary,
    this.onSecondary,
    this.isError = false,
  });

  final IconData icon;
  final String title;
  final String message;
  final String? detail;
  final String? action;
  final VoidCallback? onAction;
  final String? secondary;
  final VoidCallback? onSecondary;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final c = RensiColors.of(context);
    final t = RensiType.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(RensiSpace.s5),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ExcludeSemantics(
                child: Icon(icon,
                    size: 40, color: isError ? c.errorText : c.text3),
              ),
              const SizedBox(height: RensiSpace.s4),
              Semantics(
                liveRegion: true,
                container: true,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Semantics(
                      header: true,
                      child: Text(title,
                          textAlign: TextAlign.center,
                          style: t.heading.copyWith(color: c.text)),
                    ),
                    const SizedBox(height: RensiSpace.s2),
                    Text(message,
                        textAlign: TextAlign.center,
                        style: t.body.copyWith(color: c.text2)),
                    if (detail != null) ...[
                      const SizedBox(height: RensiSpace.s2),
                      Text(detail!,
                          textAlign: TextAlign.center,
                          style: t.caption.copyWith(color: c.text2)),
                    ],
                  ],
                ),
              ),
              if (action != null) ...[
                const SizedBox(height: RensiSpace.s5),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(kCompanionTap)),
                    onPressed: onAction,
                    child: Text(action!, textAlign: TextAlign.center),
                  ),
                ),
              ],
              if (secondary != null) ...[
                const SizedBox(height: RensiSpace.s2),
                SizedBox(
                  width: double.infinity,
                  child: TextButton(
                    style: TextButton.styleFrom(
                        minimumSize: const Size.fromHeight(kCompanionTap)),
                    onPressed: onSecondary,
                    child: Text(secondary!, textAlign: TextAlign.center),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Carátula pequeña, o un marcador con el tipo si la TV no mandó ninguna.
class CompanionPoster extends StatelessWidget {
  const CompanionPoster(this.entry, {super.key, this.width = 48});
  final TvEntry entry;
  final double width;

  @override
  Widget build(BuildContext context) {
    final c = RensiColors.of(context);
    final live = entry.isLive;
    final height = live ? width : width * 1.5;
    final placeholder = ColoredBox(
      color: c.surface3,
      child: Center(
        child: Icon(
          live
              ? RensiIcons.live
              : entry.isShow || entry.isEpisode
                  ? RensiIcons.series
                  : RensiIcons.movies,
          color: c.text3,
          size: width * 0.5,
        ),
      ),
    );
    return ExcludeSemantics(
      child: ClipRRect(
        borderRadius: BorderRadius.circular(RensiRadius.image),
        child: SizedBox(
          width: width,
          height: height,
          child: entry.image.isEmpty
              ? placeholder
              : Image.network(
                  entry.image,
                  fit: BoxFit.cover,
                  cacheWidth: (width * 3).round(),
                  errorBuilder: (_, __, ___) => placeholder,
                  loadingBuilder: (_, child, progress) =>
                      progress == null ? child : placeholder,
                ),
        ),
      ),
    );
  }
}

/// La fila de un título: toda ella abre sus opciones; el botón del final lo
/// pone en la TV de un toque.
class CompanionEntryRow extends StatelessWidget {
  const CompanionEntryRow({
    super.key,
    required this.entry,
    required this.onOpen,
    this.onWatch,
    this.busy = false,
  });

  final TvEntry entry;
  final VoidCallback onOpen;

  /// null = no se abre de un toque (una serie: se elige episodio).
  final VoidCallback? onWatch;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final c = RensiColors.of(context);
    final t = RensiType.of(context);
    final title = entryTitle(loc, entry);
    final subtitle = entrySubtitle(loc, entry);
    final progress = entry.progress;
    final percent = progress == null ? null : (progress * 100).round();
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 72),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              button: true,
              label: [
                title,
                subtitle,
                if (percent != null) loc.mtv_progress('$percent'),
              ].where((s) => s.isNotEmpty).join(', '),
              excludeSemantics: true,
              child: InkWell(
                onTap: onOpen,
                child: Padding(
                  padding: const EdgeInsetsDirectional.fromSTEB(
                      RensiSpace.s4, RensiSpace.s2, RensiSpace.s2, RensiSpace.s2),
                  child: Row(
                    children: [
                      CompanionPoster(entry),
                      const SizedBox(width: RensiSpace.s3),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: t.bodyStrong.copyWith(color: c.text)),
                            if (subtitle.isNotEmpty)
                              Text(subtitle,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: t.caption.copyWith(color: c.text2)),
                            if (progress != null) ...[
                              const SizedBox(height: RensiSpace.s2),
                              ClipRRect(
                                borderRadius:
                                    BorderRadius.circular(RensiRadius.full),
                                child: LinearProgressIndicator(
                                  value: progress,
                                  minHeight: 3,
                                  color: c.accent,
                                  backgroundColor: c.surface3,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (onWatch != null)
            SizedBox.square(
              dimension: kCompanionTap,
              child: busy
                  ? Center(
                      child: SizedBox.square(
                        dimension: 22,
                        child: CircularProgressIndicator(
                            strokeWidth: 2.5,
                            color: c.accentText,
                            semanticsLabel: loc.mtv_opening),
                      ),
                    )
                  : IconButton(
                      tooltip: loc.mtv_watch_item(title),
                      icon: Icon(RensiIcons.cast, color: c.accentText),
                      onPressed: onWatch,
                    ),
            )
          else
            Padding(
              padding: const EdgeInsetsDirectional.only(end: RensiSpace.s4),
              child: ExcludeSemantics(
                child: Icon(RensiIcons.chevronEnd, color: c.text3),
              ),
            ),
        ],
      ),
    );
  }
}

/// Título de un bloque de la lista.
class CompanionSectionTitle extends StatelessWidget {
  const CompanionSectionTitle(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) {
    final c = RensiColors.of(context);
    final t = RensiType.of(context);
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(
          RensiSpace.s4, RensiSpace.s4, RensiSpace.s4, RensiSpace.s1),
      child: Semantics(
        header: true,
        child: Text(text, style: t.label.copyWith(color: c.text2)),
      ),
    );
  }
}
