// UI del flujo de casting (lado móvil): botón "Enviar a la TV" y el modal que
// guía descubrir → elegir TV → emparejar por PIN → (error/reintentar). Cuando
// el emparejamiento termina, el modal se cierra y el player muestra la pantalla
// de control (casting_screen.dart). Todo reactivo al CastSenderController.
import 'package:rensi_iptv/design/design.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../controllers/cast_sender_controller.dart';
import '../../database/database.dart';
import '../../l10n/app_localizations.dart';
import '../../l10n/localization_extension.dart';
import '../../redesign/rensi_widgets.dart';
import '../../services/download_service.dart';
import '../../services/cast/cast_sender_channel.dart' show CastDevice;
import '../../utils/app_themes.dart';
import 'cast_mini_controller.dart';
import 'cast_remote_screen.dart';

/// Botón de casting para la barra del reproductor. Cambia de icono según si ya
/// se está transmitiendo.
class CastButton extends StatelessWidget {
  const CastButton({
    super.key,
    required this.media,
    this.queue,
    this.index = 0,
    this.color = Colors.white,
  });

  /// Qué contenido castear al pulsar (canal/película/episodio actual).
  final CastMedia media;

  /// Catálogo para el zapping (canales de la categoría, episodios…). Opcional.
  final List<CastMedia>? queue;
  final int index;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final casting = context.select<CastSenderController, bool>((c) => c.isCasting);
    return IconButton(
      tooltip: context.loc.cast_to_tv,
      icon: Icon(casting ? RensiIcons.castOn : RensiIcons.cast, color: color),
      onPressed: () => startCastFlow(context, media, queue: queue, index: index),
    );
  }
}

/// Abre el modal guiado (buscar → elegir → código) sobre lo que haya empezado el
/// controlador. Si se cierra a medias, cancela.
Future<void> _showCastSheet(
    BuildContext context, CastSenderController controller) async {
  await showModalBottomSheet<void>(
    context: context,
    backgroundColor: rensi(context).surface2,
    isScrollControlled: true,
    useSafeArea: true,
    shape: const RoundedRectangleBorder(
      borderRadius: RensiRadius.sheetTopOnly,
    ),
    builder: (_) => ChangeNotifierProvider<CastSenderController>.value(
      value: controller,
      child: const CastDeviceSheet(),
    ),
  );
  if (!controller.isCasting &&
      controller.phase != CastPhase.connected &&
      controller.phase != CastPhase.idle) {
    controller.cancel();
  }
}

/// Envía una serie con su cola. [episodes] en orden de emisión; la TV avanza sola
/// por ella. Si ya se está enviando algo, lo sustituye.
Future<void> startSeriesCastFlow(
        BuildContext context, List<CastMedia> episodes, int index) =>
    startCastFlow(context, episodes[index], queue: episodes, index: index);

/// Un envío cuya TV ya no responde no impide empezar otro.
Future<void> _dropLostSession(CastSenderController c) async {
  if (c.hasSession && c.connectionLost) await c.disconnect();
}

/// «Cambiar de TV»: vuelve al selector con lo que se está enviando.
Future<void> changeCastTv(
    BuildContext context, CastSenderController controller) async {
  controller.chooseAnotherTv();
  await _showCastSheet(context, controller);
}

/// Modo Mando: se conecta a la TV (sin enviarle nada) y abre el mando.
Future<void> startCastRemote(BuildContext context) async {
  final controller = context.read<CastSenderController>();
  final casting = controller.isCasting;
  if (!casting) {
    await _dropLostSession(controller);
    controller.connectOnly();
    if (!context.mounted) return;
    await _showCastSheet(context, controller);
    if (!context.mounted) return;
    if (controller.isCasting) {
      openCastControls(context, controller); // la TV ya reproducía algo nuestro
      return;
    }
    if (controller.phase != CastPhase.connected) return;
  }
  await openCastRemote(context, controller);
  if (!casting && controller.phase == CastPhase.connected) {
    await controller.disconnect();
  }
}

/// Envía [media] a la TV: busca, empareja si hace falta y empieza. Si ya se está
/// transmitiendo, cambia lo que se ve sin volver a emparejar.
Future<void> startCastFlow(BuildContext context, CastMedia media,
    {List<CastMedia>? queue, int index = 0}) async {
  final controller = context.read<CastSenderController>();
  if (controller.isCasting) {
    await controller.castNext(media, queue: queue, index: index);
    return;
  }
  await _dropLostSession(controller);
  if (!context.mounted) return;
  controller.beginCast(media, queue: queue, index: index);
  await _showCastSheet(context, controller);
  // Feature H — consentimiento contextual de persistencia standalone. Solo se
  // pregunta cuando el permiso maestro está activo y es la PRIMERA vez que se
  // castea VOD/serie Xtream a esta (TV, proveedor) sin consentimiento previo
  // (lo decide el controlador). NO bloquea el casting: ya está en curso; el
  // consentimiento solo habilita que la TV guarde las credenciales.
  if (context.mounted && controller.isCasting) {
    await _maybePromptStandaloneConsent(context, controller);
  }
}

/// Muestra, si procede, el diálogo de consentimiento para que la TV guarde las
/// credenciales del proveedor (reproducción standalone). Divulga honestamente el
/// riesgo residual (extracción en una TV con root/comprometida; el emparejamiento
/// por PIN no resiste a un atacante que capture el emparejamiento). Al aceptar,
/// registra el consentimiento (StandaloneConsentStore) vía el controlador, que
/// además reenvía el LOAD para persistir ya en esta sesión.
Future<void> _maybePromptStandaloneConsent(
    BuildContext context, CastSenderController controller) async {
  final prompt = await controller.pendingStandaloneConsent();
  if (prompt == null || !context.mounted) return;
  final loc = context.loc;
  final device =
      prompt.deviceName.isNotEmpty ? prompt.deviceName : loc.cast_to_tv;
  final provider = prompt.providerName.isNotEmpty ? prompt.providerName : '—';
  final accepted = await showDialog<bool>(
    context: context,
    builder: (dialogCtx) => AlertDialog(
      title: Text(loc.tv_standalone_consent_title(device)),
      content: Text(loc.tv_standalone_consent_body(provider)),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogCtx).pop(false),
          child: Text(loc.tv_standalone_consent_decline),
        ),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: rensi(context).accent),
          onPressed: () => Navigator.of(dialogCtx).pop(true),
          child: Text(loc.tv_standalone_consent_accept),
        ),
      ],
    ),
  );
  if (accepted == true) {
    await controller.grantStandaloneConsent(prompt.tvId, prompt.providerId);
  }
}

/// Inicia el envío a la TV de un archivo LOCAL ya descargado (streaming por la
/// LAN, sin gastar Internet). Reusa el mismo modal guiado que [startCastFlow].
Future<void> startLocalFileCastFlow(
  BuildContext context, {
  required String filePath,
  required String contentId,
  required String title,
  String ext = '',
  List<CastMedia>? queue,
  int index = 0,
}) async {
  final controller = context.read<CastSenderController>();
  if (controller.isCasting) return;
  await _dropLostSession(controller);
  if (!context.mounted) return;
  controller.castLocalFile(
    filePath: filePath,
    contentId: contentId,
    title: title,
    ext: ext,
    queue: queue,
    index: index,
  );
  await _showCastSheet(context, controller);
}

/// Arma la cola de casting para una descarga [tapped]: los episodios DESCARGADOS
/// hermanos (misma serie) en orden temporada/episodio, cada uno como `CastMedia`
/// de archivo con su `localFilePath` y `isDownloadedSeries: true`, para que la TV
/// auto-avance al terminar cada uno. Devuelve `(queue, index)` donde `index`
/// apunta al episodio tocado. Para una película, o una serie con un solo
/// episodio descargado, devuelve `(null, 0)` → cast de archivo único que se
/// detiene al final (comportamiento sin cambios). Compartido por la pantalla de
/// descargas y la coexistencia móvil↔TV del reproductor.
Future<(List<CastMedia>?, int)> buildDownloadedSeriesQueue(
  Download tapped,
) async {
  final siblings =
      await DownloadService.instance.siblingDownloadedEpisodes(tapped);
  if (siblings.length < 2) return (null, 0);
  final queue = [
    for (final d in siblings)
      CastMedia(
        channelId: d.contentId,
        contentType: 'file',
        title: d.title,
        ext: d.ext ?? '',
        imagePath: d.imagePath,
        localFilePath: d.filePath,
        isDownloadedSeries: true,
      ),
  ];
  var index = siblings.indexWhere((d) => d.id == tapped.id);
  if (index < 0) index = 0;
  return (queue, index);
}

class CastDeviceSheet extends StatefulWidget {
  const CastDeviceSheet({super.key});
  @override
  State<CastDeviceSheet> createState() => _CastDeviceSheetState();
}

class _CastDeviceSheetState extends State<CastDeviceSheet> {
  final _pinCtrl = TextEditingController();
  final _addressCtrl = TextEditingController();
  bool _helping = false; // «No veo mi TV»
  bool _badAddress = false;
  bool _popScheduled = false; // el auto-cierre se programa UNA sola vez

  @override
  void dispose() {
    _pinCtrl.dispose();
    _addressCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    return Consumer<CastSenderController>(
      builder: (context, c, _) {
        // En cuanto empieza a transmitir, cerrar el modal (el control pasa al
        // player). Una sola vez: el builder del Consumer se re-ejecuta en cada
        // notifyListeners (p. ej. al llegar las pistas) y sin este guard se
        // programaría otro pop dentro de la animación de salida → se cerraría
        // también la pantalla del reproductor (over-pop).
        if ((c.isCasting || c.phase == CastPhase.connected) && !_popScheduled) {
          _popScheduled = true;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && Navigator.canPop(context)) Navigator.pop(context);
          });
        }
        return Padding(
          padding: EdgeInsets.only(
            left: 20,
            right: 20,
            top: 20,
            bottom: 20 + MediaQuery.of(context).viewInsets.bottom,
          ),
          // Con el teclado abierto en un móvil tumbado la hoja no cabe entera.
          child: SingleChildScrollView(
              child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 16),
                  decoration: BoxDecoration(
                    // Tokenized: white24 was invisible on the light-theme sheet
                    // surface (surface2 is a light beige in light mode).
                    color: rensi(context).hairline2,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              ..._bodyFor(context, c, loc),
            ],
          )),
        );
      },
    );
  }

  List<Widget> _bodyFor(BuildContext context, CastSenderController c, AppLocalizations loc) {
    switch (c.phase) {
      case CastPhase.discovering:
        return [_status(loc.cast_searching, spinner: true)];
      case CastPhase.connecting:
        return [_status(loc.cast_connecting, spinner: true)];
      case CastPhase.devicesFound:
        if (_helping) return _helpBody(context, c, loc);
        return [
          _title(loc.cst_send_title),
          const SizedBox(height: 8),
          for (final d in c.devices) _deviceTile(context, c, d, loc),
          _helpLink(loc),
        ];
      case CastPhase.pairing:
        return _pairingBody(context, c, loc);
      case CastPhase.error:
        final msg = switch (c.error) {
          'no_devices' => loc.cast_no_devices,
          // Archivo local sin Wi‑Fi: la TV no puede alcanzar la URL de la LAN.
          'no_wifi' => loc.cast_need_wifi,
          _ => loc.cast_error,
        };
        if (_helping) return _helpBody(context, c, loc);
        return [
          _status(msg, icon: RensiIcons.offline),
          const SizedBox(height: 16),
          _primaryButton(loc.cast_retry, c.retry),
          _helpLink(loc),
        ];
      case CastPhase.idle:
      case CastPhase.connected:
      case CastPhase.casting:
        return [_status(loc.cast_connecting, spinner: true)];
    }
  }

  Widget _deviceTile(BuildContext context, CastSenderController c, CastDevice d,
      AppLocalizations loc) {
    final trusted = c.isTrusted(d);
    return ListTile(
      minTileHeight: 56,
      contentPadding: const EdgeInsets.symmetric(horizontal: 4),
      leading: Icon(RensiIcons.liveOn, color: rensi(context).accent),
      title: Text(d.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: Theme.of(context).colorScheme.onSurface)),
      subtitle: Text(trusted ? loc.cst_tv_trusted : loc.cst_tv_needs_code,
          style: TextStyle(
              color: rensi(context).text2, fontSize: AppThemes.labelSize)),
      trailing: Icon(trusted ? RensiIcons.watched : RensiIcons.lock,
          color: rensi(context).text3),
      onTap: () => c.connectTo(d),
    );
  }

  Widget _helpLink(AppLocalizations loc) => TextButton(
        onPressed: () => setState(() => _helping = true),
        child: Text(loc.cst_not_listed),
      );

  List<Widget> _helpBody(
      BuildContext context, CastSenderController c, AppLocalizations loc) {
    void connect() {
      final ok = c.connectToAddress(_addressCtrl.text);
      setState(() {
        _badAddress = !ok;
        if (ok) _helping = false;
      });
    }

    final steps = [
      loc.cst_help_open,
      loc.cst_help_wifi,
      loc.cst_help_guest,
      loc.cst_help_address,
    ];
    return [
      _title(loc.cst_not_listed),
      const SizedBox(height: 12),
      for (final (i, step) in steps.indexed)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 24,
                child: Text('${i + 1}.',
                    style: TextStyle(color: rensi(context).accent)),
              ),
              Expanded(
                child: Text(step,
                    style: TextStyle(
                        color: rensi(context).text2,
                        fontSize: AppThemes.bodySmallSize)),
              ),
            ],
          ),
        ),
      TextField(
        controller: _addressCtrl,
        keyboardType: TextInputType.url,
        autocorrect: false,
        textDirection: TextDirection.ltr,
        decoration: InputDecoration(
          labelText: loc.cst_enter_address,
          hintText: '192.168.1.50',
          errorText: _badAddress ? loc.cst_address_invalid : null,
          border: const OutlineInputBorder(),
        ),
        onSubmitted: (_) => connect(),
      ),
      const SizedBox(height: 12),
      _primaryButton(loc.cst_connect, connect),
      TextButton(
        onPressed: () {
          setState(() => _helping = false);
          c.retry();
        },
        child: Text(loc.cast_retry),
      ),
    ];
  }

  List<Widget> _pairingBody(BuildContext context, CastSenderController c, AppLocalizations loc) {
    return [
      _title(c.device?.name ?? loc.cast_to_tv),
      const SizedBox(height: 8),
      Text(loc.cast_enter_pin,
          style: TextStyle(color: rensi(context).text2, fontSize: AppThemes.bodySmallSize)),
      const SizedBox(height: 16),
      CastPinField(
        controller: _pinCtrl,
        error: c.wrongPin ? loc.cast_wrong_pin : null,
        onComplete: (pin) => _submitPin(c, pin),
      ),
      const SizedBox(height: 16),
      _primaryButton(loc.cast_pair, () => _submitPin(c, _pinCtrl.text)),
    ];
  }

  Future<void> _submitPin(CastSenderController c, String pin) async {
    await c.submitPin(pin.trim());
    // Rechazado: vaciar las casillas para escribirlo de nuevo sin borrar.
    if (mounted && c.wrongPin) _pinCtrl.clear();
  }

  Widget _title(String t) => Text(t,
      style: TextStyle(
          color: Theme.of(context).colorScheme.onSurface,
          fontSize: AppThemes.h3Size,
          fontWeight: FontWeight.bold));

  Widget _status(String text, {bool spinner = false, IconData? icon}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 20),
        child: Column(
          children: [
            if (spinner)
              CircularProgressIndicator(color: rensi(context).accent)
            else if (icon != null)
              Icon(icon, color: rensi(context).text3, size: 48),
            const SizedBox(height: 16),
            Text(text,
                textAlign: TextAlign.center,
                style: TextStyle(color: rensi(context).text2, fontSize: AppThemes.bodySmallSize)),
          ],
        ),
      );

  Widget _primaryButton(String label, VoidCallback onTap) => SizedBox(
        height: 48,
        child: FilledButton(
          style: FilledButton.styleFrom(backgroundColor: rensi(context).accent),
          onPressed: onTap,
          child: Text(label, style: const TextStyle(fontWeight: FontWeight.bold)),
        ),
      );
}

/// Código de 6 cifras en casillas. Se envía solo al completar la última.
class CastPinField extends StatelessWidget {
  const CastPinField(
      {super.key,
      required this.controller,
      required this.onComplete,
      this.error});

  final TextEditingController controller;
  final ValueChanged<String> onComplete;
  final String? error;

  static const length = 6;

  @override
  Widget build(BuildContext context) {
    final r = rensi(context);
    final scheme = Theme.of(context).colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          height: 56,
          child: Stack(
            children: [
              // Los dígitos van de izquierda a derecha en todos los idiomas.
              Directionality(
                textDirection: TextDirection.ltr,
                child: ExcludeSemantics(
                  child: ValueListenableBuilder<TextEditingValue>(
                    valueListenable: controller,
                    builder: (_, value, __) => Row(
                      children: [
                        for (var i = 0; i < length; i++)
                          Expanded(
                            child: Container(
                              margin: const EdgeInsets.symmetric(horizontal: 4),
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: r.surface3,
                                borderRadius: RensiRadius.controlAll,
                                border: Border.all(
                                  color: error != null
                                      ? scheme.error
                                      : i == value.text.length
                                          ? r.accent
                                          : r.hairline2,
                                  width: i == value.text.length ? 2 : 1,
                                ),
                              ),
                              child: Text(
                                i < value.text.length ? value.text[i] : '',
                                style: TextStyle(
                                    color: scheme.onSurface,
                                    fontSize: AppThemes.h2Size,
                                    fontWeight: FontWeight.bold),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              // El campo real, invisible, recibe el toque y el teclado.
              Positioned.fill(
                child: TextField(
                  controller: controller,
                  autofocus: true,
                  showCursor: false,
                  enableInteractiveSelection: false,
                  keyboardType: TextInputType.number,
                  inputFormatters: [
                    FilteringTextInputFormatter.digitsOnly,
                    LengthLimitingTextInputFormatter(length),
                  ],
                  style: const TextStyle(color: Colors.transparent),
                  decoration: const InputDecoration(
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    filled: false,
                  ),
                  onChanged: (v) {
                    if (v.length == length) onComplete(v);
                  },
                ),
              ),
            ],
          ),
        ),
        if (error != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(error!,
                style: TextStyle(
                    color: scheme.error, fontSize: AppThemes.labelSize)),
          ),
      ],
    );
  }
}
