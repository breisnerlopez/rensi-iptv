// Las reglas publicadas (`docs/dev/grupos.rules`) contra un Firestore de
// verdad. NO corre en la suite normal: hay que pedirlo.
//
// Emulador oficial, en este equipo y sin cuenta (ver docs/dev/grupos.md):
//   GRUPOS_EMULADOR=1 flutter test test/services/groups/group_real_rules_test.dart
//
// Proyecto real, a mano y de tarde en tarde (gasta unas 400 lecturas y 170
// escrituras de la cuota del día, y borra todo lo que crea):
//   GRUPOS_REAL=1 GRUPOS_PROJECT_ID=… GRUPOS_API_KEY=… flutter test \
//     test/services/groups/group_real_rules_test.dart
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:rensi_iptv/services/groups/firestore_group_backend.dart';
import 'package:rensi_iptv/services/groups/group_endpoints.dart';

import 'group_backend_contract.dart';
import 'group_rules_scenario.dart';

const _emulatorProject = 'demo-rensi-grupos';

GroupConfig? _config() {
  final env = Platform.environment;
  if (env['GRUPOS_EMULADOR'] == '1') {
    final auth = env['GRUPOS_EMULADOR_AUTH'] ?? '127.0.0.1:9099';
    final store = env['GRUPOS_EMULADOR_FIRESTORE'] ?? '127.0.0.1:8080';
    return GroupConfig(
      projectId: _emulatorProject,
      apiKey: 'emulador',
      authBase: 'http://$auth/identitytoolkit.googleapis.com',
      tokenBase: 'http://$auth/securetoken.googleapis.com',
      storeBase: 'http://$store',
    );
  }
  if (env['GRUPOS_REAL'] == '1') {
    final c = GroupConfig(
      projectId: env['GRUPOS_PROJECT_ID'] ?? '',
      apiKey: env['GRUPOS_API_KEY'] ?? '',
    );
    return c.isConfigured ? c : null;
  }
  return null;
}

class _RealLab extends RulesLab {
  _RealLab(this.config, this.client, {required this.isEmulator});
  final GroupConfig config;
  final http.Client client;
  final bool isEmulator;
  final devices = <FirestoreGroupBackend>[];

  @override
  FirestoreGroupBackend device() {
    final d = FirestoreGroupBackend(
      config: config,
      client: client,
      identity: MemoryIdentity(),
    );
    d.onCost = ({int reads = 0, int writes = 0}) {
      _Spent.reads += reads;
      _Spent.writes += writes;
    };
    devices.add(d);
    return d;
  }

  @override
  DateTime get now => DateTime.now();
  @override
  Future<void> wait(Duration time) => Future<void>.delayed(time);
  @override
  bool get canWait =>
      isEmulator || Platform.environment['GRUPOS_ESPERA'] == '1';
  @override
  bool get canTravel => isEmulator;

  /// Solo en el emulador: su acceso de administración (`Bearer owner`) se
  /// salta las reglas, y con él se atrasan las fechas que estas miran.
  @override
  Future<void> age(String groupId, List<String> devices, Duration time) async {
    if (!isEmulator) throw StateError('solo en el emulador');
    const admin = {
      'Authorization': 'Bearer owner',
      'Content-Type': 'application/json',
    };
    Future<void> back(String path, String field) async {
      final uri = config.doc(path);
      final got = await client.get(uri, headers: admin);
      if (got.statusCode != 200) return;
      final value = ((jsonDecode(got.body) as Map)['fields'] as Map?)?[field];
      final raw = value is Map ? value['timestampValue'] : null;
      if (raw is! String) return;
      final to = DateTime.parse(raw).subtract(time).toUtc().toIso8601String();
      final put = await client.patch(
        uri.replace(queryParameters: {'updateMask.fieldPaths': field}),
        headers: admin,
        body: jsonEncode({
          'fields': {
            field: {'timestampValue': to},
          },
        }),
      );
      expect(put.statusCode, 200, reason: put.body);
    }

    await back('groups/$groupId', 'since');
    for (final d in devices) {
      await back('groups/$groupId/members/$d', 'at');
    }
  }
  @override
  bool get canCrowd => isEmulator;
}

void main() {
  final config = _config();
  final client = http.Client();
  final lab = config == null
      ? null
      : _RealLab(config, client,
          isEmulator: Platform.environment['GRUPOS_EMULADOR'] == '1');

  tearDownAll(() async {
    // Las identidades de prueba no se quedan en el servicio.
    var deleted = 0;
    final failures = <Object>[];
    final devices = lab?.devices ?? const <FirestoreGroupBackend>[];
    for (final d in devices) {
      try {
        await d.deleteAccount();
        deleted++;
      } catch (e) {
        failures.add(e);
      }
    }
    client.close();
    if (lab != null) {
      // ignore: avoid_print
      print('Gastado: ${_Spent.reads} lecturas y ${_Spent.writes} escrituras '
          '($deleted de ${devices.length} identidades borradas).');
      expect(failures, isEmpty, reason: 'identidades de prueba sin borrar');
    }
  });

  void scenario(String name, Future<void> Function(RulesLab) run,
      {bool crowd = false, Duration timeout = const Duration(minutes: 4)}) {
    test(name, () async {
      if (lab == null) {
        markTestSkipped('solo a mano: GRUPOS_EMULADOR=1 o GRUPOS_REAL=1');
        return;
      }
      if (crowd && !lab.canCrowd) {
        markTestSkipped('solo con GRUPOS_EMULADOR=1');
        return;
      }
      await run(lab);
    }, timeout: Timeout(timeout));
  }

  scenario('un grupo de principio a fin, con las reglas de verdad',
      wholeGroupScenario);
  scenario('lo que intentaría un cliente modificado, rechazado', hostileScenario);
  scenario(
      'caben ocho personas, y cuatro aparatos por persona (solo en el '
      'emulador: son muchas identidades)',
      crowdScenario,
      crowd: true);
  scenario('una invitación caducada ya no sirve (solo en el emulador)',
      expiredInviteScenario,
      crowd: true);
}

abstract final class _Spent {
  static int reads = 0, writes = 0;
}
