import 'assistant_presets.dart';
import 'assistant_key_relay.dart';
import 'assistant_provider.dart';
import 'openai_compatible_provider.dart';

/// Comprueba [key] contra el servicio [presetId] con una petición mínima y la
/// guarda si sirve. Una clave que el servicio rechaza no se guarda.
Future<KeyCheck> checkAndSaveAssistantKey(
  String presetId,
  String key, {
  AssistantSettings? settings,
  AssistantProvider Function(AssistantConfig config)? providerFor,
}) async {
  final store = settings ?? AssistantSettings.instance;
  final preset = AssistantPreset.byId(presetId);
  final current = await store.configFor(preset);
  final config = AssistantConfig(
    preset: preset,
    baseUrl: current.baseUrl,
    model: current.model,
    apiKey: key.trim(),
  );
  if (!config.isComplete) return KeyCheck.failed;
  final provider =
      (providerFor ?? OpenAiCompatibleProvider.new)(config);
  KeyCheck result;
  try {
    await provider.test();
    result = KeyCheck.saved;
  } on AssistantException catch (e) {
    result = switch (e.kind) {
      AssistantErrorKind.unauthorized ||
      AssistantErrorKind.forbidden =>
        KeyCheck.invalid,
      AssistantErrorKind.quota => KeyCheck.noBalance,
      // Pedir demasiado seguido solo pasa con una clave que el servicio acepta.
      AssistantErrorKind.rateLimit => KeyCheck.saved,
      AssistantErrorKind.network ||
      AssistantErrorKind.timeout ||
      AssistantErrorKind.overloaded ||
      AssistantErrorKind.server =>
        KeyCheck.unreachable,
      _ => KeyCheck.failed,
    };
  } catch (_) {
    result = KeyCheck.failed;
  } finally {
    provider.close();
  }
  if (result == KeyCheck.saved || result == KeyCheck.noBalance) {
    await store.setKey(preset.id, key);
  }
  return result;
}
