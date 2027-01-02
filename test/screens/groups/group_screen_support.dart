import 'dart:async';
import 'dart:math';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/screens/groups/group_join_page.dart';
import 'package:rensi_iptv/screens/groups/group_join_screen.dart';
import 'package:rensi_iptv/screens/groups/group_links.dart';
import 'package:rensi_iptv/services/backup/device_model.dart';
import 'package:rensi_iptv/services/groups/group_backend.dart';
import 'package:rensi_iptv/services/groups/group_service.dart';

import '../../../tool/fake_grupos/memory_group_backend.dart';
import '../../design/design_harness.dart';
import '../../services/groups/group_crypto_test.dart' show fastCrypto;
import '../../services/groups/group_harness.dart';

export '../../../tool/fake_grupos/memory_group_backend.dart';
export '../../design/design_harness.dart';
export '../../services/groups/group_harness.dart';

const down = LogicalKeyboardKey.arrowDown;
const up = LogicalKeyboardKey.arrowUp;
const left = LogicalKeyboardKey.arrowLeft;
const right = LogicalKeyboardKey.arrowRight;
const ok = LogicalKeyboardKey.select;

/// El servicio de verdad en memoria, al que se le puede ordenar que falle:
/// sin red, límite del día agotado, servicio caído.
class FlakyBackend extends GroupBackend {
  FlakyBackend(this.inner);
  final GroupBackend inner;

  /// Todo falla con esto mientras no sea null.
  GroupError? fail;

  /// Cuántas veces se llamó al servicio, fallara o no.
  int calls = 0;

  T _go<T>(T Function() f) {
    calls++;
    final e = fail;
    if (e != null) throw GroupException(e);
    return f();
  }

  // El gasto lo cuenta el servicio de dentro, que es quien lo conoce.
  @override
  set onCost(GroupCost? value) {
    super.onCost = value;
    inner.onCost = value;
  }

  @override
  Duration get minWriteGap => inner.minWriteGap;
  @override
  Future<String> signIn() async => _go(inner.signIn);
  // Preguntar la hora no gasta cuota: nunca la agota.
  @override
  Future<DateTime> now() async {
    if (fail == GroupError.quota) return inner.now();
    return _go(inner.now);
  }
  @override
  Future<void> createGroup(
          String g, Uint8List meta, Uint8List head, GroupSeat seat) async =>
      _go(() => inner.createGroup(g, meta, head, seat));
  @override
  Future<GroupSeatInfo?> seat(String g, String person) async =>
      _go(() => inner.seat(g, person));
  @override
  Future<void> transfer(String g, String member) async =>
      _go(() => inner.transfer(g, member));
  @override
  Future<void> claim(String g) async => _go(() => inner.claim(g));
  @override
  Future<void> setMeta(String groupId, Uint8List meta) async =>
      _go(() => inner.setMeta(groupId, meta));
  @override
  Future<GroupInfo> group(String g) async => _go(() => inner.group(g));
  @override
  Future<void> putInvite(GroupInvite i) async => _go(() => inner.putInvite(i));
  @override
  Future<void> deleteInvite(String id) async =>
      _go(() => inner.deleteInvite(id));
  @override
  Future<GroupInvite?> findInvite(String id) async =>
      _go(() => inner.findInvite(id));
  @override
  Future<void> join(GroupInvite invite, Uint8List head, GroupSeat seat) async =>
      _go(() => inner.join(invite, head, seat));
  @override
  Future<List<GroupDoc>> read(String g, {int since = 0}) async =>
      _go(() => inner.read(g, since: since));
  @override
  Future<void> put(String g, GroupPart part, Uint8List blob) async =>
      _go(() => inner.put(g, part, blob));
  @override
  Future<void> remove(String g, String member, {bool ban = false}) async =>
      _go(() => inner.remove(g, member, ban: ban));
  @override
  Future<void> deleteGroup(String g) async => _go(() => inner.deleteGroup(g));
}

/// Una persona con su aparato, cuyo servicio pasa por un [FlakyBackend].
class Person {
  Person(this.device) : net = FlakyBackend(device.backend) {
    reopen();
  }

  final GroupDevice device;
  final FlakyBackend net;
  late GroupService service;

  /// Otro servicio sobre los mismos datos: cerrar y abrir la app.
  GroupService reopen() => service = GroupService(
        random: Random(Object.hash(device.name, device.deviceName)),
        backend: net,
        progress: device.service.progress,
        deviceName: () async => device.deviceName,
        crypto: fastCrypto(Object.hash(device.name, device.deviceName)),
        persons: device.persons,
        store: device.store,
        secrets: device.secrets,
        clock: () => device.now,
      );
}

/// El mundo de una prueba: un servicio, un reloj y las personas que hagan
/// falta. La persona «encendida» es la de la pantalla que se prueba.
class GroupWorld {
  GroupWorld() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    server = MemoryGroupServer(clock: () => clock.now);
  }

  final clock = GroupClock();
  late final MemoryGroupServer server;
  final _devices = <GroupDevice>[];

  /// [deviceName]: otro aparato de la misma persona lleva otro nombre.
  Future<Person> person(String name, {String? deviceName}) async {
    final d = GroupDevice(name, server, clock, deviceName: deviceName);
    _devices.add(d);
    await d.setUp();
    return Person(d);
  }

  /// [owner] crea el grupo y los demás entran con su código.
  Future<String> together(Person owner, List<Person> others,
      {String name = 'Casa'}) async {
    await owner.device.use();
    await owner.service.create(name: name, nick: owner.device.name);
    if (others.isEmpty) return '';
    final code = (await owner.service.invite()).code;
    for (final p in others) {
      await p.device.use();
      await p.service.join(code: code, nick: p.device.name);
    }
    await syncAll([owner, ...others]);
    return code;
  }

  /// Todos se ponen al día, dejando pasar lo que el servicio exige entre dos
  /// escrituras del mismo documento.
  Future<void> syncAll(List<Person> people) async {
    for (var round = 0; round < 2; round++) {
      for (final p in people) {
        await p.device.use();
        clock.advance(const Duration(minutes: 2));
        await p.service.sync(full: true);
      }
    }
  }

  Future<void> close() async {
    for (final d in _devices) {
      await d.close();
    }
  }
}

/// Página local de mentira: publica una dirección y deja mandar lo que
/// mandaría el teléfono.
class FakeJoinPage implements GroupJoinPage {
  Future<GroupJoinReply> Function(GroupJoinRequest)? _send;
  GroupJoinPageTexts? texts;
  int published = 0, closed = 0;
  bool available = true;
  DateTime Function() now = DateTime.now;

  @override
  Future<GroupJoinPageSession?> publish({
    required GroupJoinPageTexts texts,
    required Future<GroupJoinReply> Function(GroupJoinRequest request)
        onRequest,
    Duration life = GroupJoinPage.life,
  }) async {
    if (!available) return null;
    published++;
    this.texts = texts;
    _send = onRequest;
    return last = _FakeSession(this, now().add(life));
  }

  /// Lo que hace el teléfono al pulsar «Unirme» en la página.
  /// Como el servicio de control, retira la página tras un `joined` o un
  /// `failed`.
  Future<GroupJoinReply> send(String code,
      {String nick = '', bool? share}) async {
    final reply =
        await _send!(GroupJoinRequest(code: code, nick: nick, share: share));
    if (reply == GroupJoinReply.joined || reply == GroupJoinReply.failed) {
      await last?.close();
    }
    return reply;
  }

  GroupJoinPageSession? last;
}

class _FakeSession implements GroupJoinPageSession {
  _FakeSession(this.page, this.expires);
  final FakeJoinPage page;
  final _closed = Completer<void>();
  @override
  Future<void> get closed => _closed.future;
  @override
  final DateTime expires;
  @override
  Uri get address => Uri.parse('http://192.168.1.20:41300/u/3f9c2a7b1d');
  @override
  Future<void> close() async {
    if (_closed.isCompleted) return;
    page.closed++;
    _closed.complete();
  }
}

/// Lo común a todas las pruebas de pantalla del grupo.
void groupScreenSetUp() {
  setUpAll(loadDesignFonts);
  setUp(() {
    DeviceModel.override = 'Hisense 55';
    GroupJoinScreen.forgetDraft();
    GroupJoinPage.current = null;
    GroupInviteLinks.current = const GroupInviteLinks('');
    GroupService.debugInstance = null;
    // Sin PIN parental puesto, salvo en la prueba que lo ponga.
    FlutterSecureStorage.setMockInitialValues({});
  });
  tearDown(() {
    DeviceModel.override = null;
    RensiToast.hide();
  });
}

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

Future<void> show(WidgetTester tester, Widget screen, Size surface,
    {Locale locale = const Locale('es'), double textScale = 1}) async {
  // Con clave propia: volver a mostrar la misma pantalla es abrirla de nuevo.
  screen = KeyedSubtree(key: UniqueKey(), child: screen);
  await pumpDesign(
    tester,
    textScale == 1
        ? screen
        : Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(textScale)),
              child: screen,
            ),
          ),
    surface: surface,
    raw: true,
    locale: locale,
  );
  await settle(tester);
}

/// Abre la pantalla sobre otra, para las que se cierran solas al terminar.
/// Deja en [result] lo que devolvió.
Future<void> showPushed(WidgetTester tester, Widget screen, Size surface,
    {List<Object?>? result, Locale locale = const Locale('es')}) async {
  await show(
    tester,
    Builder(
      builder: (context) => TextButton(
        onPressed: () async {
          final r = await Navigator.of(context)
              .push<Object?>(MaterialPageRoute(builder: (_) => screen));
          result?.add(r);
        },
        child: const Text('abrir'),
      ),
    ),
    surface,
    locale: locale,
  );
  await tester.tap(find.text('abrir'));
  await settle(tester);
}

Future<void> back(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await settle(tester);
}

/// La clave `f:…` de lo que tiene el foco.
String? focused() {
  String? key;
  FocusManager.instance.primaryFocus?.context?.visitAncestorElements((e) {
    final k = e.widget.key;
    if (k is ValueKey<String> && k.value.startsWith('f:')) {
      key = k.value;
      return false;
    }
    return true;
  });
  final own = FocusManager.instance.primaryFocus?.context?.widget.key;
  return own is ValueKey<String> && own.value.startsWith('f:')
      ? own.value
      : key;
}

Future<void> key(WidgetTester tester, LogicalKeyboardKey k) async {
  await press(tester, k);
  await settle(tester);
}

Future<void> tapKey(WidgetTester tester, String k) async {
  final f = find.byKey(ValueKey(k));
  if (f.evaluate().isEmpty) {
    fail('no está «$k»; en pantalla: ${[
      for (final t in tester.widgetList<Text>(find.byType(Text))) t.data,
    ]}');
  }
  await tester.ensureVisible(f);
  await tester.pump();
  await tester.tap(f);
  await settle(tester);
}

/// Desmonta y deja pasar los avisos: ningún temporizador queda vivo.
Future<void> finish(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 15));
  expect(tester.takeException(), isNull);
}

/// Lleva el foco, con la cruceta, hasta la tecla [char] del teclado del
/// código y la pulsa. Las teclas van en filas de ocho.
Future<void> typeWithRemote(WidgetTester tester, String code) async {
  const alphabet = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';
  for (final char in code.split('')) {
    final now = focused() ?? '';
    final at = now.startsWith('f:grupo-teclado:') && now.length == 17
        ? alphabet.indexOf(now.substring(16))
        : 0;
    final to = alphabet.indexOf(char);
    var row = at ~/ 8, col = at % 8;
    while (row != to ~/ 8) {
      await press(tester, row < to ~/ 8 ? down : up);
      row += row < to ~/ 8 ? 1 : -1;
    }
    while (col != to % 8) {
      await press(tester, col < to % 8 ? right : left);
      col += col < to % 8 ? 1 : -1;
    }
    expect(focused(), 'f:grupo-teclado:$char');
    await press(tester, ok);
  }
  await settle(tester);
}

/// El título de un grupo de filas, que se pinta en mayúsculas.
Finder section(String title) => find.text(title.toUpperCase());

/// En TV un campo no se edita hasta pulsar OK (aquí, tocarlo).
Future<void> typeIn(WidgetTester tester, String fieldKey, String text) async {
  final field = find.byKey(ValueKey(fieldKey));
  await tester.ensureVisible(field);
  await tester.pump();
  await tester.tap(field);
  await tester.pump();
  await tester.pump();
  await tester.enterText(field, text);
  await settle(tester);
}

/// Hay algo enfocado que se puede pulsar: el foco no está muerto.
bool hasLiveFocus() {
  final f = FocusManager.instance.primaryFocus;
  return f != null && f is! FocusScopeNode && f.context != null;
}
