import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:rensi_iptv/repositories/prefs/ajustes_prefs.dart';
import 'package:rensi_iptv/repositories/prefs/seguridad_prefs.dart';
import 'package:rensi_iptv/security/pin_hash.dart';

// Top-level, for [compute]: even at a cost fitted to the device, deriving is
// too long for the UI isolate.
String _hashPin(String pin) => PinHash.of(pin).encode();

({bool ok, String? better}) _checkPin((String, String) args) =>
    PinHash.tryParse(args.$1)?.check(args.$2) ?? (ok: false, better: null);

/// What, besides locked categories, can be put behind the PIN.
///
/// Locked categories, the parental settings themselves, clearing the history
/// and revoking a TV's permission always ask for it.
enum ParentalScope { app, settings, sources }

/// A backup was about to be restored without the current PIN.
class ParentalPinRequired implements Exception {
  const ParentalPinRequired();
}

/// A stay in the parental settings. Its switches ask for the PIN even within
/// the grace period; once given (or just created) it is good for the rest of
/// the stay, so that setting several up does not take it every time.
///
/// Changing or removing the PIN never uses this. It ends on leaving, on
/// [ParentalService.relock] and after [idle] without touching anything, and it
/// does not exist when the parent chose to be asked every time.
class ParentalVisit {
  static const Duration idle = Duration(minutes: 2);

  final _service = ParentalService.instance;
  DateTime? _until;
  int _locks = 0;
  int _ends = 0;

  /// Take it before asking for the PIN or saving it, and hand it to [open].
  (int, int) get stamp => (_ends, _service.locks);

  /// Whether the PIN given still counts; asking extends it.
  bool use() {
    final until = _until;
    if (until == null ||
        _locks != _service.locks ||
        !_service.clock().isBefore(until)) {
      _until = null;
      return false;
    }
    _until = _service.clock().add(idle);
    return true;
  }

  /// The PIN has just been given or created. Does nothing if the stay ended, or
  /// everything was locked, after [since]: whoever comes back may be another.
  Future<void> open((int, int) since) async {
    if (await parentalGraceMinutes.read() == 0 || since != stamp) return;
    _locks = since.$2;
    _until = _service.clock().add(idle);
  }

  void end() {
    _ends++;
    _until = null;
  }
}

/// Parental control: a PIN (hashed, never stored in clear) that gates locked
/// categories. The PIN is derived with PBKDF2-HMAC-SHA256 over a random salt;
/// only a [PinHash] is kept in the OS secure storage. A successful [verifyPin]
/// unlocks everything for the grace period the parent chose
/// (`parental_grace_min`); after [maxAttempts]
/// wrong ones the PIN is not even checked for a while ([blockTimes]), app
/// restarts included.
class ParentalService {
  ParentalService._();
  static final ParentalService instance = ParentalService._();

  static const _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
    iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock),
  );
  static const _key = 'parental.pin';

  static const int maxAttempts = 5;
  static const Duration blockTime = Duration(seconds: 30);

  /// Waits for each block in a row without a right PIN in between; the last one
  /// repeats. With a fixed 30 s, all four-digit PINs could be tried in 17 h.
  static const List<Duration> blockTimes = [
    blockTime,
    Duration(minutes: 1),
    Duration(minutes: 5),
    Duration(minutes: 15),
  ];

  @visibleForTesting
  DateTime Function() clock = DateTime.now;

  // Not persisted: a fresh launch re-locks.
  bool _unlocked = false;

  /// End of the grace period; null while unlocked = until the app closes.
  DateTime? _until;

  /// Times it has been locked: a check started before the last one is void.
  int get locks => _locks;
  int _locks = 0;

  bool get isUnlocked {
    if (!_unlocked) return false;
    final until = _until;
    return until == null || clock().isBefore(until);
  }

  Future<bool> _unlock({bool Function()? unless}) async {
    final minutes = await parentalGraceMinutes.read();
    if (unless?.call() ?? false) return false;
    _until = minutes < 0 ? null : clock().add(Duration(minutes: minutes));
    _unlocked = true;
    return true;
  }

  /// How long until another PIN can be tried; zero if it can be tried now.
  Future<Duration> blockedFor() async {
    final until = await parentalBlockedUntil.read();
    final left = until - clock().millisecondsSinceEpoch;
    if (left <= 0) return Duration.zero;
    // Never longer than this block, whatever happened to the device clock.
    final longest = _blockTime(await parentalBlocks.read() - 1);
    return left > longest.inMilliseconds
        ? longest
        : Duration(milliseconds: left);
  }

  static Duration _blockTime(int block) =>
      blockTimes[block.clamp(0, blockTimes.length - 1)];

  /// Whether opening [scope] must ask for the PIN right now.
  Future<bool> asksFor(ParentalScope scope) async =>
      !isUnlocked &&
      (await parentalScopePref.read()).contains(scope.name) &&
      await hasPin();

  Future<bool> hasPin() async => (await _storage.read(key: _key)) != null;

  Future<void> setPin(String pin) async {
    await _storage.write(key: _key, value: await compute(_hashPin, pin));
    await _resetAttempts();
    await _unlock(); // setting a PIN implies you're the parent, unlocked now
  }

  Future<void> _resetAttempts() async {
    await parentalFailures.remove();
    await parentalBlockedUntil.remove();
    await parentalBlocks.remove();
  }

  Future<void>? _verifying;

  /// One at a time: checked in parallel, several guesses would count as one.
  ///
  /// A right PIN that arrives once [cancelled] unlocks nothing; a wrong one
  /// still counts, or leaving in time would give endless attempts.
  Future<bool> verifyPin(String pin, {bool Function()? cancelled}) async {
    final previous = _verifying;
    final done = Completer<void>();
    final mine = _verifying = done.future;
    try {
      if (previous != null) await previous;
      return await _verifyPin(pin, cancelled ?? () => false);
    } finally {
      if (identical(_verifying, mine)) _verifying = null;
      done.complete();
    }
  }

  Future<bool> _verifyPin(String pin, bool Function() cancelled) async {
    if (await blockedFor() > Duration.zero) return false;
    final stored = await _storage.read(key: _key);
    if (stored == null) return false;
    final (:ok, :better) = await compute(_checkPin, (stored, pin));
    if (!ok) {
      final failures = await parentalFailures.read() + 1;
      if (failures >= maxAttempts) {
        final blocks = await parentalBlocks.read();
        await parentalBlocks.write(blocks + 1);
        await parentalBlockedUntil
            .write(clock().add(_blockTime(blocks)).millisecondsSinceEpoch);
        await parentalFailures.remove();
      } else {
        await parentalFailures.write(failures);
      }
      return false;
    }
    if (cancelled()) return false;
    if (better != null) await _replace(stored, better);
    await _resetAttempts();
    return _unlock(unless: cancelled);
  }

  /// How long a PIN given for a restore is good for: enough to be told there is
  /// no room for the undo snapshot and to go ahead anyway.
  static const Duration restoreWindow = Duration(minutes: 2);
  DateTime? _restoreUntil;

  /// The current PIN has just been checked in order to restore a backup, which
  /// may bring another one (or none), other scopes and other locks.
  void allowRestore() => _restoreUntil = clock().add(restoreWindow);

  /// Restoring replaces the PIN and what it protects: with one set, it takes
  /// having given it for this very purpose ([allowRestore]). Being within the
  /// grace period is not enough.
  Future<void> checkRestoreAllowed() async {
    final until = _restoreUntil;
    if (until != null && clock().isBefore(until)) return;
    if (await hasPin()) throw const ParentalPinRequired();
  }

  /// Remove the PIN entirely (requires the caller to have verified first).
  Future<void> clearPin() async {
    await _storage.delete(key: _key);
    await _resetAttempts();
    relock();
  }

  /// Re-lock for this session (e.g. from a "lock now" action).
  void relock() {
    _locks++;
    _unlocked = false;
    _until = null;
    _restoreUntil = null;
  }

  /// Same PIN, cost fitted to this device. The old one is as good if it cannot
  /// be written; and a PIN changed or removed meanwhile stays that way.
  Future<void> _replace(String stored, String better) async {
    try {
      if (await _storage.read(key: _key) == stored) {
        await _storage.write(key: _key, value: better);
      }
    } on Exception catch (e) {
      debugPrint('parental: PIN not stored again: ${e.runtimeType}');
    }
  }
}
