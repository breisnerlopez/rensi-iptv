import 'pref_key.dart';
import 'setting_descriptor.dart';

/// Canales ocultos a mano: `{lista: [clave de canal]}`. La clave es la misma de
/// la guía (`EpgChannels.keyOf`): estable aunque la lista se vuelva a cargar.
const liveHiddenChannels =
    PrefKey<String>('live_hidden_channels', defaultValue: '{}');

/// Canales que piden el PIN: `{lista: [clave de canal]}`.
const liveLockedChannels =
    PrefKey<String>('live_locked_channels', defaultValue: '{}');

/// Orden de canales y de grupos, y grupos fijados arriba, por lista.
const liveListOrder = PrefKey<String>('live_list_order', defaultValue: '{}');

/// Cuántos canales guarda «Recientes».
final liveRecentsCount = PrefKey<int>(
  'live_recents_count',
  defaultValue: 20,
  normalize: (v) => v.clamp(5, 50),
  setting: SettingDescriptor<int>.choice(
    section: SettingSection.live,
    title: (l) => l.vivo_recents_count,
    options: [
      for (final n in const [10, 20, 40]) SettingOption(n, (_) => '$n'),
    ],
  ),
);

/// En vivo enseña los canales de todas las listas, no solo los de la activa.
final liveAllSources = PrefKey<bool>(
  'live_all_sources',
  defaultValue: false,
  setting: SettingDescriptor<bool>.toggle(
    section: SettingSection.live,
    title: (l) => l.vivo_all_sources,
    subtitle: (l) => l.vivo_all_sources_hint,
  ),
);

/// Últimos canales vistos de verdad, del más reciente al más antiguo:
/// `[[lista, clave de canal]]`. Viaja en la copia.
const liveRecentChannels =
    PrefKey<String>('live_recent_channels', defaultValue: '[]');

/// `[lista, clave]` del último canal visto en ESTE aparato.
const liveLastChannel = PrefKey<String>(
  'live_last_channel',
  defaultValue: '[]',
  scope: PrefScope.device,
  reason: 'último canal: es la posición de este aparato, no una preferencia',
);

/// Claves, secretos y tablas del flujo «vivo».
/// Cómo se añade uno: lib/repositories/prefs/README.md
final vivoPrefs = PrefsFragment(
  'vivo',
  keys: [
    liveHiddenChannels,
    liveLockedChannels,
    liveListOrder,
    liveRecentsCount,
    liveAllSources,
    liveRecentChannels,
    liveLastChannel,
  ],
);
