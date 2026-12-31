import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:rensi_iptv/repositories/prefs/ajustes_prefs.dart';
import 'package:rensi_iptv/repositories/prefs/seguridad_prefs.dart';

/// Top-level so it can run in a background isolate via [compute]: PBKDF2 is CPU-
/// heavy and must never derive on the UI isolate (a multi-second freeze / ANR on
/// a low-end TV box). No native backend (`cryptography_flutter`) is registered,
/// so this is pure Dart — the isolate keeps it off the main thread.
Future<List<int>> _deriveKeyInIsolate(Map<String, dynamic> args) async {
  final pbkdf2 = Pbkdf2(
    macAlgorithm: Hmac.sha256(),
    iterations: args['iterations'] as int,
    bits: 256,
  );
  final key = await pbkdf2.deriveKey(
    secretKey: SecretKey(utf8.encode(args['pin'] as String)),
    nonce: args['salt'] as List<int>,
  );
  return key.extractBytes();
}

/// What, besides locked categories, can be put behind the PIN.
///
/// Locked categories, the parental settings themselves, clearing the history
/// and revoking a TV's permission always ask for it.
enum ParentalScope { app, settings, sources }

/// A backup was about to be restored without the current PIN.
class ParentalPinRequired implements Exception {
  const ParentalPinRequired();
}

/// Parental control: a PIN (hashed, never stored in clear) that gates locked
/// categories. The PIN is derived with PBKDF2-HMAC-SHA256 (same primitive the
/// encrypted backup uses) over a random salt; only `salt:hash` (base64) is kept
/// in the OS secure storage. A successful [verifyPin] unlocks everything for the
/// grace period the parent chose (`parental_grace_min`); after [maxAttempts]
/// wrong ones the PIN is not even checked for a while ([blockTimes]), app restarts
/// included.
class ParentalService {
  ParentalService._();
  static final ParentalService instance = ParentalService._();

  static const _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
    iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock),
  );
  static const _key = 'parental.pin';
  // For a 4-digit NUMERIC PIN the iteration count is not the security boundary
  // (the 10^4 keyspace is brute-forceable in seconds regardless) — flutter_secure
  // _storage is the real protection. So a moderate count keeps the derive fast
  // even in a background isolate. (600k here caused ~12s derives / test timeout.)
  static const _iterations = 120000;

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

  bool get isUnlocked {
    if (!_unlocked) return false;
    final until = _until;
    return until == null || clock().isBefore(until);
  }

  Future<void> _unlock() async {
    final minutes = await parentalGraceMinutes.read();
    _until = minutes < 0 ? null : clock().add(Duration(minutes: minutes));
    _unlocked = true;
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
    final salt = _randomBytes(16);
    final hash = await _derive(pin, salt);
    await _storage.write(
        key: _key, value: '${base64Encode(salt)}:${base64Encode(hash)}');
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
  Future<bool> verifyPin(String pin) async {
    final previous = _verifying;
    final done = Completer<void>();
    final mine = _verifying = done.future;
    try {
      if (previous != null) await previous;
      return await _verifyPin(pin);
    } finally {
      if (identical(_verifying, mine)) _verifying = null;
      done.complete();
    }
  }

  Future<bool> _verifyPin(String pin) async {
    if (await blockedFor() > Duration.zero) return false;
    final stored = await _storage.read(key: _key);
    if (stored == null) return false;
    final parts = stored.split(':');
    if (parts.length != 2) return false;
    final salt = base64Decode(parts[0]);
    final expected = base64Decode(parts[1]);
    final actual = await _derive(pin, salt);
    if (!_constantTimeEquals(expected, actual)) {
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
    await _resetAttempts();
    await _unlock();
    return true;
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
    _unlocked = false;
    _until = null;
    _restoreUntil = null;
  }

  Future<List<int>> _derive(String pin, List<int> salt) {
    // Off the UI isolate (see [_deriveKeyInIsolate]).
    return compute(_deriveKeyInIsolate, <String, dynamic>{
      'pin': pin,
      'salt': salt,
      'iterations': _iterations,
    });
  }

  static Uint8List _randomBytes(int n) {
    final rng = Random.secure();
    final out = Uint8List(n);
    for (var i = 0; i < n; i++) {
      out[i] = rng.nextInt(256);
    }
    return out;
  }

  static bool _constantTimeEquals(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }
}
