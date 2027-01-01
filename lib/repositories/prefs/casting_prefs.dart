import 'pref_key.dart';

/// Claves, secretos y tablas del flujo «casting». La identidad, el certificado
/// y los emparejamientos (`cast.` en el almacén seguro) están en `core_prefs`.
/// Cómo se añade uno: lib/repositories/prefs/README.md
const castingPrefs = PrefsFragment(
  'casting',
  keys: [
    PrefKey<bool>('cast_volume_keys', defaultValue: true),
    PrefKey<bool>('cast_auto_next', defaultValue: true),
    // Esta TV recibe lo que envían los teléfonos.
    PrefKey<bool>(
      'cast_receive',
      defaultValue: true,
      scope: PrefScope.backupPerModel,
    ),
    // «Enviar y traer entre aparatos»: abrir aquí lo que envía otro aparato
    // emparejado y contarle lo que se ve. La fila está en sharing_section.dart.
    // Nace apagado: nada nuevo escucha órdenes hasta que el usuario lo enciende.
    PrefKey<bool>('cast_handoff', defaultValue: false),
    // «Conectar el móvil»: la app del teléfono maneja esta TV. Nace apagado.
    // La fila es de la cara app (lib/screens/companion/).
    PrefKey<bool>('companion_control', defaultValue: false),
    // La página del navegador (QR) puede manejar esta TV. Nace apagado. La
    // fila es de la cara web.
    PrefKey<bool>('companion_web', defaultValue: false),
    // Lo elige el usuario, así que viaja; pero solo vuelve al mismo modelo:
    // dos aparatos con el mismo nombre no se distinguirían en la red.
    PrefKey<String>(
      'cast_tv_name',
      defaultValue: '',
      scope: PrefScope.backupPerModel,
      isAccount: true, // «TV de Ana»: dice de quién es
    ),
    PrefKey<String>(
      'cast_last_tv',
      defaultValue: '',
      scope: PrefScope.device,
      reason: 'última TV a la que envió este teléfono',
    ),
    PrefKey<String>(
      'companion_last_tv',
      defaultValue: '',
      scope: PrefScope.device,
      reason: 'dónde estaba en la wifi de este móvil la última TV manejada: '
          'en otro aparato no vale',
    ),
    PrefKey<int>(
      'cast_active_session',
      defaultValue: 0,
      scope: PrefScope.device,
      reason: 'envío en curso desde este teléfono',
    ),
  ],
);
