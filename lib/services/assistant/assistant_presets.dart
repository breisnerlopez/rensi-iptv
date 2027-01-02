import 'package:flutter/foundation.dart';
import 'package:rensi_iptv/repositories/prefs/asistente_prefs.dart';
import 'package:rensi_iptv/services/assistant/assistant_key_relay.dart';
import 'package:rensi_iptv/services/backup/restore_hooks.dart';

/// En qué se diferencian los servicios que hablan «chat completions».
enum AssistantDialect {
  /// DeepSeek: `max_tokens`, razonamiento encendido de fábrica (se apaga: una
  /// orden del mando no lo necesita y tarda el triple), saldo agotado = 402.
  deepseek,

  /// OpenAI: `max_completion_tokens`, saldo agotado = 429 con su tipo, un
  /// último trozo de consumo sin `choices`.
  openai,
}

/// Un servicio de los que se eligen en Ajustes › Asistente.
@immutable
class AssistantPreset {
  const AssistantPreset({
    required this.id,
    required this.name,
    required this.baseUrl,
    required this.defaultModel,
    required this.models,
    required this.dialect,
  });

  /// Lo que se guarda: no se renombra.
  final String id;

  /// Marca: igual en todos los idiomas.
  final String name;
  final String baseUrl;
  final String defaultModel;

  /// Los que se ofrecen en la lista; se puede escribir otro.
  final List<String> models;
  final AssistantDialect dialect;

  static const deepseek = AssistantPreset(
    id: 'deepseek',
    name: 'DeepSeek',
    baseUrl: 'https://api.deepseek.com',
    defaultModel: 'deepseek-flash',
    models: ['deepseek-flash', 'deepseek-v4-pro'],
    dialect: AssistantDialect.deepseek,
  );

  static const openai = AssistantPreset(
    id: 'openai',
    name: 'ChatGPT',
    baseUrl: 'https://api.openai.com/v1',
    defaultModel: 'gpt-6-luna',
    models: ['gpt-6-luna', 'gpt-6.1-terra', 'gpt-6.2-sol'],
    dialect: AssistantDialect.openai,
  );

  static const all = [deepseek, openai];

  static final _notChat = RegExp(
      r'image|realtime|live|transcribe|whisper|audio|tts|embed|moderation|cyber|vision');

  /// De lo que el servicio dice ofrecer hoy ([offered], su `GET /models`), el
  /// modelo que usaría la app: el primero de [models] que siga existiendo y,
  /// si ya no queda ninguno, uno de conversación de la misma casa (los
  /// pequeños primero). Null si no hay ninguno que sirva. Así un nombre que el
  /// servicio retire no obliga a publicar una versión.
  String? pick(Iterable<String> offered) {
    final all = offered.toSet();
    for (final m in models) {
      if (all.contains(m)) return m;
    }
    final family = dialect == AssistantDialect.deepseek ? 'deepseek' : 'gpt-';
    final rest = [
      for (final m in all)
        if (m.startsWith(family) && !_notChat.hasMatch(m)) m,
    ]..sort();
    if (rest.isEmpty) return null;
    final small = RegExp(r'flash|luna|mini|nano|lite');
    return rest.where(small.hasMatch).firstOrNull ?? rest.first;
  }

  static AssistantPreset byId(String id) =>
      all.firstWhere((p) => p.id == id, orElse: () => deepseek);
}

/// Con qué se habla ahora mismo: servicio, dirección, modelo y clave.
@immutable
class AssistantConfig {
  const AssistantConfig({
    required this.preset,
    required this.baseUrl,
    required this.model,
    required this.apiKey,
  });

  final AssistantPreset preset;
  final String baseUrl;
  final String model;
  final String apiKey;

  bool get hasKey => apiKey.isNotEmpty;

  /// Falta algo para poder preguntar.
  bool get isComplete =>
      hasKey && baseUrl.isNotEmpty && model.isNotEmpty;

  Uri endpoint(String path) {
    final base = baseUrl.endsWith('/')
        ? baseUrl.substring(0, baseUrl.length - 1)
        : baseUrl;
    return Uri.parse('$base$path');
  }

  @override
  String toString() =>
      'AssistantConfig(${preset.id}, $model, clave: ${hasKey ? 'sí' : 'no'})';
}

/// Lee y guarda la elección del usuario. Las claves van al almacén seguro del
/// aparato, una por servicio, y no salen de él: ni copia, ni registro, ni
/// diagnóstico.
class AssistantSettings {
  AssistantSettings._();
  static final AssistantSettings instance = AssistantSettings._();

  /// El interruptor de Ajustes ([assistantOn]), apagado de fábrica. Con él
  /// apagado el asistente no existe: ni entrada en el menú, ni botón, ni
  /// tecla del mando, y nadie lee su clave. Lo pone [start] al arrancar.
  final ValueNotifier<bool> on = ValueNotifier(false);

  /// Encendido y con clave para el servicio elegido: se puede pedir ya
  /// (la tecla «Asistente» del buscador).
  final ValueNotifier<bool> enabled = ValueNotifier(false);

  /// Al arrancar la app. Con el interruptor apagado solo lee esa
  /// preferencia: el almacén seguro ni se toca.
  Future<void> start() async {
    if (!_hooked) {
      _hooked = true;
      // Una copia restaurada puede traer el interruptor en otra posición:
      // el menú la sigue al momento, sin reiniciar, como los demás ajustes.
      await RestoreHooks.register('assistant', (_) => _sync());
    }
    await _sync();
  }

  bool _hooked = false;

  /// Vuelve a leer el interruptor guardado y se pone como diga.
  Future<void> _sync() async {
    final before = on.value;
    try {
      on.value = await assistantOn.read();
    } catch (_) {
      on.value = false; // ante la duda, apagado
    }
    if (!on.value) {
      enabled.value = false;
      if (before) {
        revision.value++;
        await AssistantKeyRelay.stopAll();
      }
      return;
    }
    await load();
    if (!before) revision.value++;
  }

  @visibleForTesting
  void debugForgetStart() => _hooked = false;

  /// Enciende o apaga el asistente (la fila de Ajustes).
  Future<void> setOn(bool value) async {
    await assistantOn.write(value);
    on.value = value;
    if (value) {
      await _changed();
    } else {
      enabled.value = false;
      revision.value++;
      // Apagado no queda ningún puerto suyo abierto.
      await AssistantKeyRelay.stopAll();
    }
  }

  /// Se llama justo antes de cada llamada al servicio que no hace la
  /// conversación: probar o comprobar una clave y preguntar qué modelos hay.
  /// Cuentan para el tope del día como las demás. Lo pone la app al arrancar.
  void Function()? onServiceCall;

  /// Sube al cambiar cualquier cosa: quien tenga una conversación abierta
  /// vuelve a leer con qué habla.
  final ValueNotifier<int> revision = ValueNotifier(0);

  Future<String> providerId() => assistantProvider.read();

  Future<String?> keyOf(String id) async {
    try {
      final v = (await assistantApiKey.of(id).read())?.trim();
      return v == null || v.isEmpty ? null : v;
    } catch (_) {
      return null; // almacén ilegible: como si no hubiera
    }
  }

  Future<bool> hasKey(String id) async => await keyOf(id) != null;

  Future<String> modelOf(AssistantPreset preset) async {
    final own = await assistantModel.of(preset.id).read();
    return own.isEmpty ? preset.defaultModel : own;
  }

  static const _qa = bool.fromEnvironment('RENSI_QA');

  /// Los tests no pueden fijar constantes de compilación.
  @visibleForTesting
  static bool? debugQa;

  /// Solo en la app de pruebas: dirección del servicio simulado
  /// (`tool/fake_assistant/serve.dart`). Vacía: el servicio de verdad.
  Future<String> _baseUrl(AssistantPreset preset) async {
    if (debugQa ?? _qa) {
      final base = (await assistantQaBase.read()).trim();
      final uri = Uri.tryParse(base);
      if (uri != null &&
          uri.host.isNotEmpty &&
          (uri.isScheme('http') || uri.isScheme('https'))) {
        return base.replaceAll(RegExp(r'/+$'), '');
      }
    }
    return preset.baseUrl;
  }

  /// Lo guardado para un servicio, sea o no el elegido.
  Future<AssistantConfig> configFor(AssistantPreset preset) async =>
      AssistantConfig(
        preset: preset,
        baseUrl: await _baseUrl(preset),
        model: await modelOf(preset),
        apiKey: await keyOf(preset.id) ?? '',
      );

  Future<AssistantConfig> load() async {
    final config = await configFor(AssistantPreset.byId(await providerId()));
    enabled.value = on.value && config.hasKey;
    return config;
  }

  Future<void> _changed() async {
    await load();
    revision.value++;
  }

  Future<void> setProvider(String id) async {
    await assistantProvider.write(id);
    await _changed();
  }

  /// Vacío: vuelve al de fábrica.
  Future<void> setModel(String id, String model) async {
    final key = assistantModel.of(id);
    model.trim().isEmpty ? await key.remove() : await key.write(model.trim());
    await _changed();
  }

  /// Vacía: la borra.
  Future<void> setKey(String id, String value) async {
    final clean = value.trim();
    if (clean.isEmpty) {
      await assistantApiKey.of(id).delete();
    } else {
      await assistantApiKey.of(id).write(clean);
    }
    await _changed();
  }
}
