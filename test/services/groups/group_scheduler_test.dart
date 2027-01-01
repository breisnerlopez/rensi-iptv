import 'package:fake_async/fake_async.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/groups/group_backend.dart';
import 'package:rensi_iptv/services/groups/group_progress.dart';
import 'package:rensi_iptv/services/groups/group_scheduler.dart';
import 'package:rensi_iptv/services/groups/group_service.dart';

import '../../../tool/fake_grupos/memory_group_backend.dart';
import 'group_harness.dart';

class _NoProgress implements GroupProgress {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Un servicio que solo apunta cuándo le piden sincronizar.
class _Service extends GroupService {
  _Service({bool configured = true})
      : super(
          backend: configured ? MemoryGroupBackend(MemoryGroupServer()) : null,
          progress: _NoProgress(),
          deviceName: () async => 'TV',
          store: MemoryGroupStore(),
          secrets: MemoryGroupSecrets(),
        );

  final calls = <({bool auto, Duration at})>[];
  late FakeAsync time;
  bool group = true;
  bool ok = true;
  bool pending = false;
  GroupError? failure;

  @override
  bool get hasGroup => group;
  @override
  bool get hasPending => pending;
  @override
  GroupError? get error => failure;

  @override
  Future<bool> sync(
      {bool full = false, bool auto = false, bool push = false}) async {
    calls.add((auto: auto, at: time.elapsed));
    return ok;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  void run(
    void Function(FakeAsync time, _Service service, GroupScheduler scheduler,
            void Function(bool) playing)
        body, {
    _Service? service,
  }) {
    fakeAsync((time) {
      var busy = false;
      final s = (service ?? _Service())..time = time;
      final scheduler = GroupScheduler(s, isBusy: () => busy)..start();
      body(time, s, scheduler, (on) => busy = on);
      scheduler.stop();
    });
  }

  test('poco después de abrir la app y luego cada cuarto de hora', () {
    run((time, s, scheduler, playing) {
      time.elapse(const Duration(seconds: 7));
      expect(s.calls, isEmpty);
      time.elapse(const Duration(seconds: 2));
      expect(s.calls.single.auto, isTrue);
      time.elapse(const Duration(minutes: 31));
      expect(s.calls, hasLength(3));
      expect(s.calls.every((c) => c.auto), isTrue);
    });
  });

  test('con la pantalla del grupo abierta, cada cinco minutos', () {
    run((time, s, scheduler, playing) {
      time.elapse(const Duration(seconds: 10));
      scheduler.attentive = true;
      time.elapse(const Duration(minutes: 16));
      expect(s.calls, hasLength(4));
      scheduler.attentive = false;
      time.elapse(const Duration(minutes: 16));
      expect(s.calls, hasLength(5));
    });
  });

  test('mientras se reproduce no sale nada, ni consulta ni subida', () {
    run((time, s, scheduler, playing) {
      playing(true);
      time.elapse(const Duration(hours: 2));
      EventBus().emit('history_changed', null);
      time.elapse(const Duration(hours: 1));
      expect(s.calls, isEmpty);
      // Al salir del reproductor, lo pendiente sube en la siguiente espera.
      playing(false);
      time.elapse(const Duration(seconds: 31));
      expect(s.calls.where((c) => !c.auto), hasLength(1));
    });
  });

  test('un cambio mío sube tras cinco segundos de calma, una sola vez', () {
    run((time, s, scheduler, playing) {
      time.elapse(const Duration(seconds: 10));
      s.calls.clear();
      s.onLocalChange!();
      time.elapse(const Duration(seconds: 3));
      s.onLocalChange!();
      time.elapse(const Duration(seconds: 3));
      EventBus().emit('history_changed', null);
      time.elapse(const Duration(seconds: 4));
      expect(s.calls, isEmpty);
      time.elapse(const Duration(seconds: 2));
      expect(s.calls.single.auto, isFalse);
    });
  });

  test('si el servicio aún no admite la subida, se vuelve cuando pueda', () {
    run((time, s, scheduler, playing) {
      time.elapse(const Duration(seconds: 10));
      s.calls.clear();
      s.pending = true;
      s.onLocalChange!();
      time.elapse(const Duration(seconds: 6));
      expect(s.calls, hasLength(1));
      s.pending = false;
      time.elapse(const Duration(seconds: 66));
      expect(s.calls, hasLength(2));
      time.elapse(const Duration(minutes: 5));
      expect(s.calls, hasLength(2));
    });
  });

  test('sin red reintenta cada vez más despacio; con la cuota agotada, no',
      () {
    run((time, s, scheduler, playing) {
      s
        ..ok = false
        ..failure = GroupError.offline;
      time.elapse(const Duration(seconds: 9));
      expect(s.calls, hasLength(1));
      time.elapse(const Duration(seconds: 31));
      expect(s.calls, hasLength(2));
      time.elapse(const Duration(seconds: 61));
      expect(s.calls, hasLength(3));
      time.elapse(const Duration(seconds: 100));
      expect(s.calls, hasLength(3));
      s.failure = GroupError.quota;
      s.calls.clear();
      time.elapse(const Duration(minutes: 14));
      // Solo la consulta periódica, que el servicio corta sin pedir nada.
      expect(s.calls.length, lessThanOrEqualTo(2));
    });
  });

  test('en segundo plano no consulta; al salir sube lo pendiente y al volver '
      'se pone al día', () {
    run((time, s, scheduler, playing) {
      time.elapse(const Duration(seconds: 10));
      s.calls.clear();
      s.onLocalChange!();
      scheduler.didChangeAppLifecycleState(AppLifecycleState.paused);
      time.flushMicrotasks();
      expect(s.calls.single.auto, isFalse);
      s.calls.clear();
      time.elapse(const Duration(hours: 3));
      expect(s.calls, isEmpty);
      scheduler.didChangeAppLifecycleState(AppLifecycleState.resumed);
      time.flushMicrotasks();
      expect(s.calls.single.auto, isTrue);
    });
  });

  test('sin grupo no hace nada', () {
    run((time, s, scheduler, playing) {
      s.group = false;
      s.onLocalChange!();
      EventBus().emit('history_changed', null);
      time.elapse(const Duration(hours: 2));
      expect(s.calls, isEmpty);
    });
  });

  test('sin servicio configurado ni siquiera arranca', () {
    final s = _Service(configured: false);
    run((time, s, scheduler, playing) {
      expect(scheduler.isStarted, isFalse);
      time.elapse(const Duration(hours: 2));
      expect(s.calls, isEmpty);
    }, service: s);
  });

  test('al parar no queda ninguna espera viva', () {
    fakeAsync((time) {
      final s = _Service()..time = time;
      final scheduler = GroupScheduler(s, isBusy: () => false)..start();
      s.onLocalChange!();
      scheduler.stop();
      expect(time.pendingTimers, isEmpty);
      expect(s.onLocalChange, isNull);
      time.elapse(const Duration(hours: 1));
      expect(s.calls, isEmpty);
    });
  });
}
