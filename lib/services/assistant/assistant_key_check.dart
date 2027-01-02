import 'assistant_presets.dart';
import 'assistant_key_relay.dart';
import 'assistant_provider.dart';
import 'openai_compatible_provider.dart';

/// El servicio ya no ofrece el modelo de [config]: le pregunta cuáles tiene
/// hoy ([AssistantModelLister]), se queda con el que elija
/// [AssistantPreset.pick] y lo guarda. Null si el servicio no sabe listar o
/// no ofrece ninguno que sirva. Un fallo de la consulta (clave, red) sale tal
/// cual: no es lo mismo «modelo no disponible» que «clave inválida».
Future<AssistantConfig?> repairAssistantModel(
  AssistantConfig config,
  AssistantProvider provider, {
  AssistantSettings? settings,
}) async {
  if (provider is! AssistantModelLister) return null;
  (settings ?? AssistantSettings.instance).onServiceCall?.call();
  final offered = await (provider as AssistantModelLister).models();
  final model = config.preset.pick(offered);
  if (model == null || model == config.model) return null;
  await (settings ?? AssistantSettings.instance)
      .setModel(config.preset.id, model);
  return AssistantConfig(
    preset: config.preset,
    baseUrl: config.baseUrl,
    model: model,
    apiKey: config.apiKey,
  );
}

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
  final make = providerFor ?? OpenAiCompatibleProvider.new;

  KeyCheck of(AssistantException e) => switch (e.kind) {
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

  KeyCheck result;
  final provider = make(config);
  try {
    store.onServiceCall?.call();
    await provider.test();
    result = KeyCheck.saved;
  } on AssistantException catch (e) {
    result = e.kind == AssistantErrorKind.model
        ? await _withAnotherModel(config, provider, store, make, of)
        : of(e);
  } catch (_) {
    result = KeyCheck.failed;
  } finally {
    provider.close();
  }
  if (result == KeyCheck.saved ||
      result == KeyCheck.noBalance ||
      result == KeyCheck.noModel) {
    await store.setKey(preset.id, key);
  }
  return result;
}

/// El modelo guardado no existe en el servicio. Que el servicio conteste a su
/// listado con esta clave ya dice que la clave vale: se busca otro modelo y se
/// prueba con él.
Future<KeyCheck> _withAnotherModel(
  AssistantConfig config,
  AssistantProvider provider,
  AssistantSettings store,
  AssistantProvider Function(AssistantConfig config) make,
  KeyCheck Function(AssistantException e) of,
) async {
  if (provider is! AssistantModelLister) return KeyCheck.failed;
  final AssistantConfig? fixed;
  try {
    fixed = await repairAssistantModel(config, provider, settings: store);
  } on AssistantException catch (e) {
    return of(e);
  } catch (_) {
    return KeyCheck.failed;
  }
  if (fixed == null) return KeyCheck.noModel;
  final again = make(fixed);
  try {
    store.onServiceCall?.call();
    await again.test();
    return KeyCheck.saved;
  } on AssistantException catch (e) {
    return e.kind == AssistantErrorKind.model ? KeyCheck.noModel : of(e);
  } catch (_) {
    return KeyCheck.failed;
  } finally {
    again.close();
  }
}
