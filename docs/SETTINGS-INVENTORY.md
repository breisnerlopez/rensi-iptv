# Inventario de Ajustes

Todo lo que se puede cambiar en Rensi, en qué sección está y en qué aparatos se
ve. La tabla se genera del registro (`lib/screens/settings/registry/`); un test
falla si se queda atrás:

```sh
UPDATE_INVENTORY=1 flutter test test/screens/settings/settings_inventory_doc_test.dart
```

## Cómo se añade un ajuste

- **Una preferencia con su fila:** `PrefKey` con `setting:` en
  `lib/repositories/prefs/<flujo>_prefs.dart`. Sale sola en su sección y viaja
  en la copia de seguridad.
- **Una tarjeta propia:** una `CardEntry` en
  `lib/screens/settings/registry/external_entries.dart`.
- **Todavía sin quien la lea:** su nombre en `awaitingConsumer` (mismo archivo).
  Se borra de ahí al conectarla.

## Lo que hay

Una fila puede no verse aunque su aparato diga «sí»: por ejemplo, «Quitar PIN»
solo sale si hay PIN, y los márgenes de pantalla solo con `SettingsAppFrame`
montado.

<!-- tabla generada: inicio -->
<!-- tabla generada: fin -->

## Se cambian fuera de Ajustes

| Clave | Dónde |
|---|---|
| `hidden_categories`, `locked_categories` | Fuentes → Categorías |
| `parental_scope` | filas `parental_scope_*` de Control parental |
| `user_agent_source_<lista>` | Fuentes → User-Agent por lista |
| `tv_home_*` | tarjeta de Inicio de Google TV |
| `dvr_experimental_enabled` | Avanzado → Desarrollador |
| `backup_auto_target` | Copia de seguridad → Crear una copia |
| `volume`, `video_quality` | reproductor |
| `recent.searches`, `tmdb.wishlist` | búsqueda |

## Pendientes, con la sección que les toca

| Clave | Sección | Quién la trae |
|---|---|---|
| `video_surface` | Reproducción | salida de vídeo (entrada ya preparada) |
| `player_menu_duration`, `autoplay_next`, `next_episode_card_s`, `still_there_enabled` | Reproducción | reproductor (entradas preparadas) |
| `zap_invert` | TV en vivo y guía | reproductor (entrada preparada) |
| `seek_step_s`, `seek_step_long_s`, `long_press_ms`, `player_exit_confirm`, `player_clock` | Reproducción | reproductor |
| `skip_intro_enabled`, `skip_intro_s` | Reproducción | reproductor |
| `pref_audio_langs`, `pref_sub_langs` | Audio y subtítulos | reproductor |
| `audio_delay_ms`, `sub_delay_ms`, `volume_gain_db`, `audio_passthrough` | Audio y subtítulos | reproductor |
| `buffer_size`, `afr_mode`, `afr_scope` | Reproducción | reproductor |
| `catalog_*` | en el propio catálogo | catálogo |
| `home_rows` | en el propio Inicio | navegación |
| `remote_bindings_v1` | Mando | remapeo del mando |
| `trakt_*` | Cuentas | Trakt |
| `drive_*` | Cuentas | Google Drive |
| `cast_*` | Enviar a la TV | casting |
| `dl_*` | Descargas | descargas |
| `live_recents_count`, `live_sort_*`, `epg_retention_days`, `epg_auto_refresh_h` | TV en vivo y guía | guía |
| `haptics_enabled` | Apariencia | diseño |
| `update_channel`, `update_check` | Avanzado | actualizador |
