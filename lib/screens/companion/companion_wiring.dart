// «Manejar la TV» con las piezas de verdad de la app del móvil: la búsqueda
// por la red, los pases guardados, cómo se presenta este teléfono y la última
// TV usada.
import 'dart:async';
import 'dart:convert';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../controllers/companion_controller.dart';
import '../../repositories/user_preferences.dart';
import '../../services/cast/cast_device_name.dart';
import '../../services/cast/cast_trust_store.dart';
import '../../services/cast/phone_sender_service.dart';
import '../../services/local_hub/hub_client.dart';

/// Los pases de las TV, en el mismo almacén cifrado que «Enviar a la TV»: una
/// TV ya emparejada para enviar no vuelve a pedir código aquí.
class CompanionTrust implements HubTrust {
  const CompanionTrust([this._store = const CastTrustStore()]);
  final CastTrustStore _store;

  @override
  Future<Set<String>> ids() async =>
      {for (final t in await _store.all()) t.tvId};

  @override
  Future<String?> tokenFor(String deviceId) => _store.tokenFor(deviceId);

  @override
  Future<void> save(String deviceId, String token, {String name = ''}) =>
      _store.save(deviceId, token, name: name);
}

/// La última TV, en las preferencias. Es solo dónde estaba: sin su pase (que
/// vive en el almacén cifrado y no viaja en la copia) no abre nada.
class PrefsCompanionMemory implements CompanionMemory {
  const PrefsCompanionMemory();
  static const key = 'companion_last_tv';

  @override
  Future<CastDevice?> last() async {
    final raw = (await SharedPreferences.getInstance()).getString(key);
    if (raw == null) return null;
    try {
      return decode(raw);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> remember(CastDevice device) async =>
      (await SharedPreferences.getInstance()).setString(key, encode(device));

  @override
  Future<void> forget() async =>
      (await SharedPreferences.getInstance()).remove(key);

  static String encode(CastDevice d) => jsonEncode({
        'name': d.name,
        'host': d.host,
        'port': d.port,
        'id': d.tvId,
        'secure': d.secure,
        'others': d.otherHosts,
      });

  static CastDevice? decode(String raw) {
    final j = jsonDecode(raw);
    if (j is! Map) return null;
    final host = j['host'], port = j['port'], id = j['id'];
    if (host is! String || host.isEmpty || port is! int || id is! String) {
      return null;
    }
    return CastDevice(
      name: j['name'] is String ? j['name'] as String : '',
      host: host,
      port: port,
      tvId: id,
      secure: j['secure'] != false,
      otherHosts: [
        if (j['others'] is List)
          for (final h in j['others'] as List)
            if (h is String) h,
      ],
    );
  }
}

Future<List<CastDevice>> _discover() async {
  final finder = PhoneSenderService();
  try {
    return await finder
        .discover(timeout: const Duration(seconds: 3))
        .timeout(const Duration(seconds: 6));
  } finally {
    unawaited(finder.close().catchError((_) {}));
  }
}

Future<bool> _onWifi() async {
  final now = await Connectivity().checkConnectivity();
  return now.contains(ConnectivityResult.wifi) ||
      now.contains(ConnectivityResult.ethernet);
}

/// El controlador de «Manejar la TV» para esta app.
Future<CompanionController> appCompanionController() async {
  var name = '';
  try {
    name = await CastDeviceName.model();
  } catch (_) {/* sin nombre: la TV dirá «otro aparato» */}
  final identity = HubIdentity(
    name: name,
    deviceId: await UserPreferences.getCastDeviceId(),
  );
  return CompanionController(
    discover: _discover,
    newClient: () => HubClient(
      newChannel: PhoneSenderService.new,
      trust: const CompanionTrust(),
      identity: identity,
      attempts: 2,
      connectTimeout: const Duration(milliseconds: 1500),
      retryPause: const Duration(milliseconds: 300),
      replyTimeout: const Duration(seconds: 10),
    ),
    memory: const PrefsCompanionMemory(),
    isOnWifi: _onWifi,
  );
}
