import 'dart:convert';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:rensi_iptv/design/design.dart' show RensiToast;
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/services/groups/group_backend.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/groups/group_service.dart';
import 'package:rensi_iptv/services/parental_service.dart';
import 'package:rensi_iptv/services/playlist_service.dart';
import 'package:rensi_iptv/widgets/groups/group_scope.dart';

import '../../../tool/fake_grupos/memory_group_backend.dart';
import '../../services/groups/group_harness.dart';

export '../../../tool/fake_grupos/memory_group_backend.dart';
export '../../services/groups/group_harness.dart';

/// Un grupo de prueba: varias personas, cada una con su aparato, su proveedor
/// y su catálogo, sobre el servicio en memoria. Nada sale a la red.
class GroupWorld {
  GroupWorld() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    server = MemoryGroupServer(clock: () => clock.now);
  }

  final clock = GroupClock();
  late final MemoryGroupServer server;
  final devices = <GroupDevice>[];

  Future<GroupDevice> device(String name) async {
    final d = GroupDevice(name, server, clock);
    devices.add(d);
    await d.setUp();
    return d;
  }

  /// [owner] crea «Casa» y los demás entran con su código.
  Future<void> together(GroupDevice owner, List<GroupDevice> others) async {
    await owner.use();
    await owner.service.create(name: 'Casa', nick: owner.name);
    if (others.isEmpty) return;
    final code = (await owner.service.invite()).code;
    for (final d in others) {
      await d.use();
      await d.service.join(code: code, nick: d.name);
    }
  }

  /// Todos sincronizan hasta que nadie tiene nada nuevo.
  Future<void> settle([List<GroupDevice>? only]) async {
    for (var round = 0; round < 2; round++) {
      for (final d in only ?? devices) {
        if (!d.service.hasGroup) continue;
        // El servicio no admite dos subidas del mismo documento en un minuto.
        clock.advance(const Duration(seconds: 61));
        await d.sync();
      }
    }
  }

  /// Enciende [d]: su base, sus preferencias y su lista como la activa.
  Future<void> use(GroupDevice d) async {
    await d.use();
    // La misma que guarda `GroupDevice.setUp`, sin pasar por el almacén
    // seguro (que en una prueba sin pantalla no existe).
    AppState.currentPlaylist = Playlist(
      id: d.playlist,
      name: 'Proveedor de ${d.name}',
      type: PlaylistType.xtream,
      url: 'http://proveedor-de-${d.name}.example',
      username: 'usuario-${d.name}',
      password: 'clave-${d.name}',
      createdAt: DateTime(2026),
    );
  }

  /// Todo lo que [d] tiene en el servicio, ya descifrado: lo que los demás
  /// miembros pueden leer de esa persona.
  Future<String> plainOf(GroupDevice d) async => jsonEncode([
        for (final part in GroupPart.values) await d.plain(part),
      ]);

  Future<void> close() async {
    GroupScope.detach();
    GroupService.debugInstance = null;
    ParentalService.instance.relock();
    AppState.currentPlaylist = null;
    for (final d in devices) {
      await d.close();
    }
    devices.clear();
    PlaylistService.invalidateCache();
    await GetIt.instance.reset();
  }
}

/// Un `testWidgets` que acaba limpio: retira el aviso que quede en pantalla y
/// deja vencer la limpieza que la caché de imágenes programa a 10 s la
/// primera vez que se usa (las carátulas). Sin esto, la prueba fallaría por
/// un temporizador pendiente que no es de la pantalla.
void groupTest(String description, Future<void> Function(WidgetTester) body) {
  testWidgets(description, (tester) async {
    await body(tester);
    RensiToast.hide();
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 11));
  });
}
