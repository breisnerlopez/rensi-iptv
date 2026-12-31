// Mini-control global de casting (modelo YouTube/Netflix): una barra persistente
// que se muestra en CUALQUIER pantalla mientras se transmite a la TV, para que el
// usuario siga navegando/buscando contenido. Al tocarla se expande a los controles
// completos (canal ±, audio, subtítulos, detener). Se monta app-wide en el
// `builder` de MaterialApp; se auto-oculta cuando no hay casting.
import 'package:rensi_iptv/design/design.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../controllers/cast_sender_controller.dart';
import '../../l10n/localization_extension.dart';
import '../../redesign/rensi_widgets.dart';
import '../../services/app_navigator.dart';
import '../../utils/app_themes.dart';
import 'cast_format.dart';
import 'casting_screen.dart';

/// True mientras la hoja de controles completos (CastingScreen) está abierta. El
/// mini-control se oculta en ese lapso: está montado como HERMANO del Navigator
/// (en MaterialApp.builder), así que si no se pintaría ENCIMA de esa pantalla y
/// taparía sus botones (es el mismo control, duplicado y superpuesto).
final ValueNotifier<bool> castControlsSheetOpen = ValueNotifier<bool>(false);

class CastMiniController extends StatelessWidget {
  const CastMiniController({super.key});

  @override
  Widget build(BuildContext context) {
    final c = context.watch<CastSenderController>();
    if (!c.hasSession) return const SizedBox.shrink();
    // Mientras la hoja de controles completos está abierta, ocultar el mini para
    // no superponerlo a esa pantalla (que ya trae los mismos controles).
    return ValueListenableBuilder<bool>(
      valueListenable: castControlsSheetOpen,
      builder: (context, sheetOpen, _) =>
          sheetOpen ? const SizedBox.shrink() : _bar(context, c),
    );
  }

  Widget _bar(BuildContext context, CastSenderController c) {
    final loc = context.loc;
    final device = c.device?.name ?? '';
    final title = c.media?.title ?? '';
    final r = rensi(context);
    final scheme = Theme.of(context).colorScheme;

    return Align(
      alignment: Alignment.bottomCenter,
      child: SafeArea(
        top: false,
        child: Padding(
          // Levantar el mini-control POR ENCIMA de la barra de navegación
          // inferior para no tapar los iconos de explorar/inferiores mientras
          // se navega durante el casting.
          padding: const EdgeInsets.fromLTRB(
              8, 0, 8, 8 + kBottomNavigationBarHeight),
          child: Material(
            color: r.surface2,
            elevation: 10,
            borderRadius: RensiRadius.containerAll,
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => _openControls(context, c),
              child: Padding(
                padding: EdgeInsets.zero,
                child: SizedBox(
                  // Crece con el tamaño de letra del sistema.
                  height: MediaQuery.textScalerOf(context)
                      .scale(64)
                      .clamp(64.0, 110.0),
                  child: Column(
                    children: [
                      Expanded(
                          child: Row(
                  children: [
                    const SizedBox(width: 8),
                    CastArtwork(media: c.media, width: 36, height: 48),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            castStatusText(loc, c, device),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: r.text2, fontSize: AppThemes.labelSize),
                          ),
                          if (title.isNotEmpty)
                            Text(
                              castTitleLine(loc, c.media),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  color: scheme.onSurface,
                                  fontSize: AppThemes.bodySmallSize,
                                  fontWeight: FontWeight.w600),
                            ),
                        ],
                      ),
                    ),
                    // No `tooltip:` on these buttons: the mini-controller is
                    // mounted in MaterialApp.builder as a SIBLING of the
                    // Navigator, so it has no Overlay ancestor. A Tooltip asserts
                    // ("No Overlay widget found") at build time; the failing
                    // IconButton is then replaced by the (unbounded) error widget,
                    // which blows the Row out by ~1940px ("RIGHT OVERFLOWED"). A
                    // Semantics label keeps the a11y affordance without an Overlay.
                    Semantics(
                      label: c.connectionLost
                          ? loc.cast_retry
                          : c.isTvPlaying
                              ? loc.pause
                              : loc.play,
                      button: true,
                      child: IconButton(
                        icon: Icon(
                          c.connectionLost
                              ? RensiIcons.refresh
                              : c.isTvPlaying
                                  ? RensiIcons.pause
                                  : RensiIcons.play,
                          color: scheme.onSurface,
                        ),
                        onPressed:
                            c.connectionLost ? c.retryConnection : c.playPause,
                      ),
                    ),
                    if (c.canCastNextEpisode)
                      Semantics(
                        label: loc.cst_next,
                        button: true,
                        child: IconButton(
                          icon: Icon(RensiIcons.next, color: scheme.onSurface),
                          onPressed: c.castNextEpisode,
                        ),
                      ),
                    Semantics(
                      label: c.connectionLost ? loc.cst_disconnect : loc.cst_stop,
                      button: true,
                      child: IconButton(
                        icon: Icon(c.connectionLost ? RensiIcons.close : Icons.stop,
                            color: r.text2),
                        onPressed:
                            c.connectionLost ? c.disconnect : c.stopCasting,
                      ),
                    ),
                  ],
                )),
                      if (!c.isLive)
                        LinearProgressIndicator(
                          value: c.castDurationMs > 0
                              ? (c.castPositionMs / c.castDurationMs)
                                  .clamp(0.0, 1.0)
                              : 0,
                          minHeight: 2,
                          color: r.accent,
                          backgroundColor: r.surface3,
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

  void _openControls(BuildContext context, CastSenderController controller) =>
      openCastControls(context, controller);
}

/// Abre el panel de controles de la TV (destino, play/pausa, volumen, pistas,
/// detener) como hoja modal sobre el navegador raíz. Reutilizado por el
/// mini-control y por el handoff del reproductor: al enviar un título a la TV,
/// tras cerrar el player se muestran estos controles para tenerlos a mano.
void openCastControls(BuildContext context, CastSenderController controller) {
  if (castControlsSheetOpen.value) return;
  // Ocultar el mini mientras la hoja está abierta (se restaura al cerrarse).
  castControlsSheetOpen.value = true;
  final root = appNavigatorKey.currentContext ?? context;
  showModalBottomSheet<void>(
    context: root,
    useRootNavigator: true,
    backgroundColor: Theme.of(root).scaffoldBackgroundColor,
    isScrollControlled: true,
    useSafeArea: true,
    shape: const RoundedRectangleBorder(),
    constraints: const BoxConstraints(maxWidth: double.infinity),
    builder: (_) => ChangeNotifierProvider<CastSenderController>.value(
      value: controller,
      child: const FractionallySizedBox(
          heightFactor: 1, child: CastingScreen(closeWhenDone: true)),
    ),
  ).whenComplete(() => castControlsSheetOpen.value = false);
}
