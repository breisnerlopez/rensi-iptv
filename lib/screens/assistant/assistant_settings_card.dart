import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/screens/assistant/assistant_key_screen.dart';
import 'package:rensi_iptv/screens/assistant/assistant_screen.dart';
import 'package:rensi_iptv/screens/assistant/assistant_texts.dart';
import 'package:rensi_iptv/repositories/prefs/asistente_prefs.dart';
import 'package:rensi_iptv/services/assistant/assistant_key_check.dart';
import 'package:rensi_iptv/services/assistant/assistant_presets.dart';
import 'package:rensi_iptv/services/assistant/assistant_provider.dart';
import 'package:rensi_iptv/services/assistant/assistant_session.dart';
import 'package:rensi_iptv/services/assistant/openai_compatible_provider.dart';

/// Ajustes › Asistente: qué servicio contesta y su clave. La clave guardada
/// nunca se enseña: solo cómo termina.
class AssistantSettingsCard extends StatefulWidget {
  const AssistantSettingsCard(
      {super.key, this.settings, this.providerFor, this.onPower});

  final AssistantSettings? settings;
  final AssistantProvider Function(AssistantConfig config)? providerFor;

  /// El asistente se ha encendido o apagado (al guardar o quitar la clave):
  /// Ajustes repinta el interruptor.
  final VoidCallback? onPower;

  @override
  State<AssistantSettingsCard> createState() => _AssistantSettingsCardState();
}

class _AssistantSettingsCardState extends State<AssistantSettingsCard> {
  late final AssistantSettings _settings =
      widget.settings ?? AssistantSettings.instance;
  AssistantConfig? _config;
  bool _testing = false;
  int _cap = assistantDailyCap.defaultValue;

  @override
  void initState() {
    super.initState();
    _settings.revision.addListener(_load);
    _settings.on.addListener(_power);
    _load();
  }

  @override
  void dispose() {
    _settings.revision.removeListener(_load);
    _settings.on.removeListener(_power);
    super.dispose();
  }

  void _power() => widget.onPower?.call();

  Future<void> _load() async {
    final config = await _settings.load();
    final cap = await assistantDailyCap.read();
    if (mounted) {
      setState(() {
        _config = config;
        _cap = cap;
      });
    }
  }

  Future<void> _chooseService() async {
    final config = _config;
    if (config == null) return;
    final id = await showRensiChoice<String>(
      context,
      title: context.loc.asi_service,
      options: [for (final p in AssistantPreset.all) (p.id, p.name)],
      current: config.preset.id,
    );
    if (id != null && id != config.preset.id) await _settings.setProvider(id);
  }

  Future<void> _chooseModel() async {
    final config = _config;
    if (config == null) return;
    final preset = config.preset;
    final picked = await showRensiChoice<String>(
      context,
      title: context.loc.asi_model,
      options: [
        for (final m in {...preset.models, config.model}) (m, m),
      ],
      current: config.model,
    );
    if (picked == null || picked == config.model) return;
    await _settings.setModel(
        preset.id, picked == preset.defaultModel ? '' : picked);
  }

  Future<void> _chooseCap() async {
    final loc = context.loc;
    final picked = await showRensiChoice<int>(
      context,
      title: loc.asi_cap,
      options: [
        for (final n in assistantDailyCaps) (n, n == 0 ? loc.asi_cap_none : '$n'),
      ],
      current: _cap,
    );
    if (picked == null || picked == _cap) return;
    await assistantDailyCap.write(picked);
    if (mounted) setState(() => _cap = picked);
  }

  Future<void> _setKey() async {
    final preset = _config?.preset;
    if (preset == null) return;
    await Navigator.of(context).push<bool>(MaterialPageRoute(
        builder: (_) => AssistantKeyScreen(preset: preset)));
    await _load();
  }

  Future<void> _removeKey() async {
    final config = _config;
    if (config == null) return;
    final loc = context.loc;
    await _settings.setKey(config.preset.id, '');
    await AssistantKeyPage.closeAll();
    if (mounted) RensiToast.show(context, loc.asi_key_removed);
  }

  Future<void> _test() async {
    final config = _config;
    if (config == null || _testing) return;
    final loc = context.loc;
    setState(() => _testing = true);
    final provider =
        (widget.providerFor ?? OpenAiCompatibleProvider.new)(config);
    String message;
    var failed = false;
    try {
      _settings.onServiceCall?.call(); // probar también es una llamada
      await provider.test();
      message = loc.asi_test_ok(config.preset.name);
    } on AssistantException catch (e) {
      failed = true;
      message = loc.assistantError(e.kind, config.preset.name);
      if (e.kind == AssistantErrorKind.model) {
        // El servicio retiró el modelo: se pasa a uno que ofrezca hoy.
        try {
          final fixed = await repairAssistantModel(config, provider,
              settings: _settings);
          if (fixed != null) {
            failed = false;
            message = loc.asi_test_ok(config.preset.name);
          }
        } catch (_) {
          // Se queda el aviso del modelo.
        }
      }
    } catch (_) {
      // Un fallo que no es del servicio tampoco deja «comprobando» puesto.
      failed = true;
      message = loc.asi_err_check_failed;
    } finally {
      provider.close();
    }
    if (!mounted) return;
    setState(() => _testing = false);
    RensiToast.show(context, message, isError: failed);
  }

  static String _ending(String key) =>
      key.length <= 8 ? '' : key.substring(key.length - 4);

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final config = _config;
    if (config == null) return const SizedBox.shrink();
    final service = config.preset.name;
    return RensiRowGroup(
      flat: true,
      children: [
        RensiListRow(
          key: const ValueKey('f:ajustes:asistente-servicio'),
          title: loc.asi_service,
          subtitle: loc.asi_service_note,
          value: service,
          onPressed: _chooseService,
        ),
        RensiListRow(
          key: const ValueKey('f:ajustes:asistente-clave'),
          title: loc.asi_qr_title(service),
          subtitle: loc.asi_privacy(service),
          // En un teléfono estrecho son hasta seis líneas: no se corta.
          subtitleLines: 6,
          value: config.hasKey
              ? loc.asi_key_ends(_ending(config.apiKey))
              : loc.asi_key_none,
          chevron: true,
          onPressed: _setKey,
        ),
        // Sin clave solo está lo necesario para ponerla: qué servicio y la
        // clave. El modelo, el tope de gasto y lo demás, cuando ya la hay.
        if (config.hasKey) ...[
          RensiListRow(
            key: const ValueKey('f:ajustes:asistente-modelo'),
            title: loc.asi_model,
            subtitle: loc.asi_model_note,
            subtitleLines: 3,
            value: config.model,
            onPressed: _chooseModel,
          ),
          RensiListRow(
            key: const ValueKey('f:ajustes:asistente-tope'),
            title: loc.asi_cap,
            subtitle:
                loc.asi_cap_note(service, AssistantSession.worstCaseCalls),
            subtitleLines: 3,
            value: _cap == 0 ? loc.asi_cap_none : '$_cap',
            onPressed: _chooseCap,
          ),
          RensiListRow(
            key: const ValueKey('f:ajustes:asistente-probar'),
            title: loc.asi_test,
            value: _testing ? loc.asi_key_checking : null,
            onPressed: _test,
          ),
          // Apagado a mano no se ofrece abrirlo: no llevaría a ningún sitio.
          if (_settings.on.value)
            RensiListRow(
              key: const ValueKey('f:ajustes:asistente-abrir'),
              title: loc.asi_open,
              chevron: true,
              onPressed: () => openAssistant(context),
            ),
          RensiListRow(
            key: const ValueKey('f:ajustes:asistente-quitar'),
            title: loc.asi_key_remove,
            destructive: true,
            onPressed: _removeKey,
          ),
        ],
      ],
    );
  }
}
