import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:rensi_iptv/controllers/catalog_load.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/models/progress_step.dart';

/// Contenido de las pantallas de carga del catálogo: qué paso va, cuánto ha
/// llegado y, en cuanto hay algo que ver, un botón para entrar sin esperar.
class FirstSyncView extends StatelessWidget {
  const FirstSyncView({
    super.key,
    required this.load,
    required this.steps,
    required this.title,
    required this.onRetry,
    required this.onClose,
    this.errorText,
    this.onExplore,
    this.onStored,
  });

  final CatalogLoad load;

  /// Pasos que se enseñan, en orden.
  final List<(ProgressStep, String)> steps;
  final String title;
  final String? errorText;
  final VoidCallback onRetry, onClose;

  /// Null: esta lista no puede seguir en segundo plano.
  final VoidCallback? onExplore;

  /// Vuelve al catálogo que la lista ya tenía. Null si no tenía ninguno.
  final VoidCallback? onStored;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final t = RensiType.of(context);
    final c = RensiColors.of(context);
    final m = RensiMetrics.of(context);
    final explore = load.canExplore ? onExplore : null;
    final error = errorText;
    if (error != null) {
      return RensiScreen(
        child: SafeArea(
          child: RensiStateView.error(
            key: const ValueKey('sync:error'),
            title: loc.dat_download_failed,
            message: onStored == null
                ? error
                : '$error\n${loc.dat_catalogue_kept}',
            onAction: onRetry,
            // Con parte del catálogo guardado se puede entrar igual.
            secondaryLabel: onStored != null
                ? loc.dat_back_to_catalogue
                : explore == null
                    ? loc.close
                    : loc.dia_sync_explore,
            onSecondary: onStored ?? explore ?? onClose,
          ),
        ),
      );
    }
    final at = steps.indexWhere((s) => s.$1 == load.currentStep);
    final number = NumberFormat.decimalPattern(loc.localeName);
    return RensiScreen(
      child: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: m.screenPadding,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: t.title.copyWith(color: c.text),
                  ),
                  const SizedBox(height: RensiSpace.s4),
                  RensiProgressBar(value: (at + 1) / steps.length, height: 4),
                  const SizedBox(height: RensiSpace.s4),
                  for (final (i, (step, label)) in steps.indexed)
                    _StepLine(
                      label: label,
                      count: switch (load.countOf(step)) {
                        null => null,
                        final n => number.format(n),
                      },
                      done: i < at || load.countOf(step) != null,
                      current: i == at,
                    ),
                  const SizedBox(height: RensiSpace.s5),
                  // Guarda su sitio: que aparezca no mueve la lista.
                  Visibility(
                    visible: explore != null,
                    maintainSize: true,
                    maintainAnimation: true,
                    maintainState: true,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (explore != null)
                          RensiButton.primary(
                            key: const ValueKey('f:sync:explorar'),
                            label: loc.dia_sync_explore,
                            autofocus: true,
                            onPressed: explore,
                          )
                        else
                          SizedBox(height: m.isTv ? 40 : 48),
                        const SizedBox(height: RensiSpace.s2),
                        Text(
                          loc.dia_sync_explore_help,
                          style: t.body.copyWith(color: c.text2),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _StepLine extends StatelessWidget {
  const _StepLine({
    required this.label,
    required this.count,
    required this.done,
    required this.current,
  });
  final String label;
  final String? count;
  final bool done, current;

  @override
  Widget build(BuildContext context) {
    final t = RensiType.of(context);
    final c = RensiColors.of(context);
    final color = done || current ? c.text : c.text2;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: RensiSpace.s1),
      child: Row(
        children: [
          SizedBox(
            width: 24,
            child: done
                ? Icon(RensiIcons.check, size: 20, color: c.accentText)
                : null,
          ),
          const SizedBox(width: RensiSpace.s2),
          Expanded(
            child: Text(
              label,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: (current ? t.bodyStrong : t.body).copyWith(color: color),
            ),
          ),
          if (count != null)
            Text(count!, style: t.bodyStrong.copyWith(color: c.text))
          else if (current)
            RensiLoadingDots(color: c.text2),
        ],
      ),
    );
  }
}
