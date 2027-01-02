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

### Fuentes

| Ajuste | Id | TV | Teléfono | Clave | Por defecto |
|---|---|---|---|---|---|
| Listas | `sources_manage` | sí | sí | — | — |
| Actualizar contenido | `sources_refresh` | sí | sí | — | — |
| Categorías | `sources_categories` | sí | sí | — | — |
| Actualizar el catálogo | `sources_refresh_h` | sí | sí | `sources_refresh_h` | `4` |
| User-Agent | `user_agent_by_source` | sí | sí | — | — |
| Mis listas | `sources_summary` | sí | sí | — | — |
| Estado de la cuenta | `source_status` | sí | sí | — | — |
| Datos de acceso | `source_access` | sí | sí | — | — |

### Cuentas

| Ajuste | Id | TV | Teléfono | Clave | Por defecto |
|---|---|---|---|---|---|
| Trakt | `trakt` | sí | sí | — | — |
| Google Drive | `google_drive` | sí | sí | — | — |
| Usar el asistente | `assistant_on` | sí | sí | `assistant_on` | `false` |
| Asistente | `assistant` | sí | sí | — | — |
| Mi grupo | `grupos` | sí | sí | — | — |
| Clave de TMDb | `tmdb_key` | sí | sí | — | — |
| Quitar la clave de TMDb | `tmdb_key_remove` | sí | sí | — | — |
| Subtítulos en línea | `opensubtitles_key` | sí | sí | — | — |

### Reproducción

| Ajuste | Id | TV | Teléfono | Clave | Por defecto |
|---|---|---|---|---|---|
| Decodificación de vídeo | `video_decoder_mode` | sí | sí | `video_decoder_mode` | `auto` |
| Salida de vídeo | `video_surface` | sí | no | `video_surface` | `auto` |
| Igualar la frecuencia de la pantalla | `afr_mode` | sí | sí | `afr_mode` | `off` |
| Igualar la frecuencia en | `afr_scope` | sí | sí | `afr_scope` | `all` |
| Velocidad | `playback_speed` | sí | sí | `playback_speed` | `1.0` |
| Tamaño de la imagen | `video_fit` | sí | sí | `video_fit` | `contain` |
| Seguir en segundo plano | `background_play` | no | sí | `background_play` | `true` |
| Retroceso en directo | `live_shift_level` | sí | sí | `live_shift_level` | `1` |
| Dónde guardar el retroceso | `store_place` | sí | sí | `store_place` | `auto` |
| Imagen dentro de imagen al salir | `auto_pip_on_home` | no | sí | `auto_pip_on_home` | `true` |
| Grabaciones | `recordings` | sí | sí | — | — |
| Carpeta de grabaciones | `rec_location` | sí | sí | `rec_location` | — |
| Duración máxima al grabar | `rec_max_minutes` | sí | sí | `rec_max_minutes` | `180` |
| Guardar lo ya visto para grabarlo | `rec_back_minutes` | sí | sí | `rec_back_minutes` | `0` |
| Controles en pantalla | `player_menu_duration` | sí | sí | `player_menu_duration` | `normal` |
| Reproducir el siguiente episodio | `autoplay_next` | sí | sí | `autoplay_next` | `true` |
| Ofrecer el siguiente | `next_episode_card_s` | sí | sí | `next_episode_card_s` | `30` |
| Preguntar si sigues ahí | `still_there_enabled` | sí | sí | `still_there_enabled` | `true` |
| Búfer de TV en vivo | `live_buffer_seconds` | sí | sí | `live_buffer_seconds` | `60` |
| Gesto de brillo | `brightness_gesture` | no | sí | `brightness_gesture` | `true` |
| Gesto de volumen | `volume_gesture` | no | sí | `volume_gesture` | `true` |
| Gesto de avance y retroceso | `seek_gesture` | no | sí | `seek_gesture` | `true` |
| Acelerar al mantener pulsado | `speed_up_on_long_press` | no | sí | `speed_up_on_long_press` | `true` |
| Doble toque para avanzar | `seek_on_double_tap` | no | sí | `seek_on_double_tap` | `true` |

### Audio y subtítulos

| Ajuste | Id | TV | Teléfono | Clave | Por defecto |
|---|---|---|---|---|---|
| Audio preferido | `audio_track` | sí | sí | `audio_track` | `auto` |
| Sonido envolvente | `audio_passthrough` | sí | sí | `audio_passthrough` | `stereo` |
| Modo noche | `audio_night_mode` | sí | sí | `audio_night_mode` | `false` |
| Realzar diálogos | `audio_dialogue_boost` | sí | sí | `audio_dialogue_boost` | `0` |
| Retraso del sonido | `audio_delay_ms` | sí | sí | — | — |
| Subtítulos preferidos | `subtitle_track` | sí | sí | `subtitle_track` | `auto` |
| Segundo idioma de subtítulos | `subtitle_track_second` | sí | sí | `subtitle_track_second` | `none` |
| Subtítulos forzados | `subtitle_forced` | sí | sí | `subtitle_forced` | `false` |
| Vista previa | `subtitle_preview` | sí | sí | — | — |
| Estilo de los subtítulos | `subtitle_preset` | sí | sí | — | — |
| Tamaño de la letra | `subtitle_font_size` | sí | sí | `subtitle_font_size` | `32.0` |
| Color del texto | `subtitle_text_color` | sí | sí | `subtitle_text_color` | `4294967295` |
| Color de fondo | `subtitle_background_color` | sí | sí | `subtitle_background_color` | `2852126720` |
| Borde de las letras | `subtitle_outline` | sí | sí | `subtitle_outline` | `0` |
| Altura en la pantalla | `subtitle_position` | sí | sí | `subtitle_position` | `0` |
| Grosor de la letra | `subtitle_font_weight` | sí | sí | `subtitle_font_weight` | `3` |
| Alineación del texto | `subtitle_text_align` | sí | sí | `subtitle_text_align` | `2` |
| Margen alrededor del texto | `subtitle_padding` | sí | sí | `subtitle_padding` | `24.0` |
| Altura de línea | `subtitle_height` | sí | sí | `subtitle_height` | `1.4` |
| Espacio entre letras | `subtitle_letter_spacing` | sí | sí | `subtitle_letter_spacing` | `0.0` |
| Espacio entre palabras | `subtitle_word_spacing` | sí | sí | `subtitle_word_spacing` | `0.0` |
| Volver al aspecto original | `subtitle_reset` | sí | sí | — | — |

### TV en vivo y guía

| Ajuste | Id | TV | Teléfono | Clave | Por defecto |
|---|---|---|---|---|---|
| URL de guía XMLTV | `xmltv_url` | sí | sí | `xmltv_url` | — |
| Actualizar la guía ahora | `epg_refresh` | sí | sí | — | — |
| Invertir el cambio de canal | `zap_invert` | sí | no | `zap_invert` | `false` |
| Canales en Recientes | `live_recents_count` | sí | sí | `live_recents_count` | `20` |
| Canales de todas las fuentes | `live_all_sources` | sí | sí | `live_all_sources` | `false` |

### Apariencia

| Ajuste | Id | TV | Teléfono | Clave | Por defecto |
|---|---|---|---|---|---|
| Idioma de la app | `locale` | sí | sí | `locale` | — |
| Tema | `theme_mode` | no | sí | `theme_mode` | `dark` |
| AMOLED (negro puro) | `amoled_enabled` | sí | sí | `amoled_enabled` | `false` |
| Color de acento | `accent_id` | sí | sí | `accent_id` | — |
| Personalizar Inicio | `home_customize` | sí | sí | — | — |
| Tamaño del texto | `tv_text_scale` | sí | no | `tv_text_scale` | `1.0` |
| Reducir animaciones | `tv_reduce_motion` | sí | sí | `tv_reduce_motion` | `false` |
| Márgenes de pantalla | `tv_overscan` | sí | no | `tv_overscan` | `0.0` |
| Al abrir Rensi, ir a | `start_section` | sí | sí | `start_section` | `home` |
| Datos del título enfocado | `home_context_strip` | sí | no | `home_context_strip` | `true` |
| Tu año | `alma_tu_anio` | sí | sí | — | — |
| Detalles sobre lo que ves | `alma_detalles` | sí | sí | `alma_detalles` | `true` |
| Sorpresas escondidas | `alma_huevos` | sí | sí | `alma_huevos` | `true` |
| Juegos de la sala de atrás | `alma_juegos` | sí | sí | `alma_juegos` | `true` |
| Avisos de episodios nuevos | `discovery_notify_episodes` | no | sí | `discovery_notify_episodes` | `false` |

### Inicio de Google TV

| Ajuste | Id | TV | Teléfono | Clave | Por defecto |
|---|---|---|---|---|---|
| Pantalla de inicio de Google TV | `tv_home` | sí | no | — | — |

### Control parental

| Ajuste | Id | TV | Teléfono | Clave | Por defecto |
|---|---|---|---|---|---|
| PIN | `parental_pin` | sí | sí | — | — |
| Quitar PIN | `parental_remove` | sí | sí | — | — |
| Categorías bloqueadas | `parental_categories` | sí | sí | — | — |
| Volver a pedirlo | `parental_grace_min` | sí | sí | `parental_grace_min` | `30` |
| Bloquear ahora | `parental_lock_now` | sí | sí | — | — |
| Abrir Rensi | `parental_scope_app` | sí | sí | — | — |
| Entrar en Ajustes | `parental_scope_settings` | sí | sí | — | — |
| Cambiar listas o copias | `parental_scope_sources` | sí | sí | — | — |

### Mando

| Ajuste | Id | TV | Teléfono | Clave | Por defecto |
|---|---|---|---|---|---|
| Mando | `remote` | sí | no | — | — |

### Enviar a la TV

| Ajuste | Id | TV | Teléfono | Clave | Por defecto |
|---|---|---|---|---|---|
| Enviar a la TV | `casting` | sí | sí | — | — |
| Ver en la TV sin el móvil | `tv_standalone_allowed` | no | sí | `tv_standalone_allowed` | `false` |
| Pausar la TV en llamadas | `pause_cast_on_call` | no | sí | `pause_cast_on_call` | `true` |
| Televisores con tus credenciales | `tv_standalone_grants` | no | sí | — | — |
| Enviar y traer entre aparatos | `cast_handoff` | sí | sí | `cast_handoff` | `false` |

### Descargas

| Ajuste | Id | TV | Teléfono | Clave | Por defecto |
|---|---|---|---|---|---|
| Mis descargas | `downloads_open` | sí | sí | — | — |
| Guardar en | `dl_location` | sí | sí | `dl_location` | `internal` |
| Solo con Wi-Fi | `dl_wifi_only` | no | sí | `dl_wifi_only` | `true` |
| Descargas a la vez | `dl_max_parallel` | sí | sí | `dl_max_parallel` | `2` |
| Espacio para descargas | `dl_quota_gb` | sí | sí | `dl_quota_gb` | `0` |
| Borrar al terminar de ver | `dl_delete_watched` | sí | sí | `dl_delete_watched` | `false` |
| Descargar el siguiente episodio | `dl_smart` | sí | sí | `dl_smart` | `false` |

### Copia de seguridad

| Ajuste | Id | TV | Teléfono | Clave | Por defecto |
|---|---|---|---|---|---|
| Crear una copia | `backup_open` | sí | sí | — | — |
| Restaurar una copia | `backup_restore` | sí | sí | — | — |
| Importar desde una URL | `backup_from_url` | sí | sí | — | — |
| Copia automática semanal | `backup_auto` | sí | sí | `backup_auto` | `true` |

### Ayuda y acerca de

| Ajuste | Id | TV | Teléfono | Clave | Por defecto |
|---|---|---|---|---|---|
| Ayuda | `help` | sí | sí | — | — |
| Preparar la película en la ficha | `index_ahead` | sí | no | `index_ahead` | `false` |
| Evitar parpadeos en canales entrelazados | `interlaced_copy` | sí | no | `interlaced_copy` | `true` |
| Borrar todo el historial | `clear_history` | sí | sí | — | — |
| Desarrollador | `developer` | sí | sí | — | — |
| Guardar el texto de la respuesta del proveedor | `provider_response_text` | sí | sí | `provider_response_text` | `true` |
| Actualizaciones | `updates` | sí | sí | — | — |
| Buscar versiones nuevas | `update_check` | sí | sí | `update_check` | `daily` |
| Recibir versiones de prueba | `update_channel` | sí | sí | `update_channel` | `stable` |
| Diagnóstico | `diagnostics` | sí | sí | — | — |
| Versión de la app | `app_version` | sí | sí | — | — |
| Acerca de Rensi y licencias | `licences` | sí | sí | — | — |
| Colaborar en GitHub | `github` | no | sí | — | — |
| Descargas en la TV | `dl_tv_preview` | sí | no | `dl_tv_preview` | `false` |

### Declarados y ocultos hasta que alguien los lea

| Clave | Sección | Por defecto |
|---|---|---|
| `show_remote_hints` | Apariencia | `true` |
| `external_player_default` | Reproducción | `false` |
| `user_agent_global` | Fuentes | `` |
| `launch_on_boot` | Ayuda y acerca de | `false` |
| `companion_control` | fila de otro flujo | `false` |
| `companion_web` | fila de otro flujo | `false` |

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
| `trakt_*` (con `trakt_send`, «Enviar a Trakt lo que veo») | Cuentas | Trakt |
| `drive_*` | Cuentas | Google Drive |
| `cast_*` | Enviar a la TV | casting |
| `dl_*` | Descargas | descargas |
| `live_recents_count`, `live_sort_*`, `epg_retention_days`, `epg_auto_refresh_h` | TV en vivo y guía | guía |
| `haptics_enabled` | Apariencia | diseño |
| `update_channel`, `update_check` | Avanzado | actualizador |
