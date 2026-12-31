import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

/// Cost of the parental PIN's key derivation.
///
/// For four digits the count is not the barrier (ten thousand guesses are
/// quick on a PC at any cost a TV can pay): that is the OS secure storage and
/// the growing wait between attempts. So it is fitted to the device, and
/// stored next to the hash so it can be raised later.
abstract final class PinCost {
  static const target = Duration(milliseconds: 300);
  static const min = 10000;

  /// A PIN from a fast phone also has to open on a slow TV, once: then the TV
  /// stores it again at its own cost.
  static const max = 60000;

  /// What PINs without a stored count were made with.
  static const legacy = 120000;

  /// The count that takes about [target], when [probe] rounds took [elapsed].
  static int fit(int probe, Duration elapsed) {
    final perTarget =
        probe * target.inMicroseconds ~/ math.max(1, elapsed.inMicroseconds);
    return perTarget.clamp(min, max);
  }

  static int measure() {
    const probe = 2000;
    final salt = Uint8List(16);
    pbkdf2Sha256(const [0], salt, 100); // tables and buffers, not counted
    final watch = Stopwatch()..start();
    pbkdf2Sha256(const [0], salt, probe);
    return fit(probe, watch.elapsed);
  }
}

/// `salt:hash:iterations`, or `salt:hash` for PINs saved up to 2.23.
class PinHash {
  const PinHash(this.salt, this.hash, this.iterations, {this.legacy = false});

  factory PinHash.of(String pin, {int? iterations}) {
    final random = math.Random.secure();
    final salt = Uint8List.fromList([
      for (var i = 0; i < 16; i++) random.nextInt(256),
    ]);
    final count = iterations ?? PinCost.measure();
    return PinHash(salt, pbkdf2Sha256(utf8.encode(pin), salt, count), count);
  }

  /// Null when [stored] is neither format. The ceiling is there because a
  /// backup is outside data: a huge count would hang the lock screen.
  static PinHash? tryParse(String stored) {
    final parts = stored.split(':');
    if (parts.length != 2 && parts.length != 3) return null;
    final legacy = parts.length == 2;
    final iterations = legacy ? PinCost.legacy : int.tryParse(parts[2]);
    if (iterations == null || iterations < 1 || iterations > 1000000) {
      return null;
    }
    try {
      final salt = base64Decode(parts[0]);
      final hash = base64Decode(parts[1]);
      if (salt.isEmpty || hash.length != 32) return null;
      return PinHash(salt, hash, iterations, legacy: legacy);
    } on FormatException {
      return null;
    }
  }

  final Uint8List salt;
  final Uint8List hash;
  final int iterations;
  final bool legacy;

  String encode() => '${base64Encode(salt)}:${base64Encode(hash)}:$iterations';

  bool matches(String pin) {
    final actual = pbkdf2Sha256(utf8.encode(pin), salt, iterations);
    if (actual.length != hash.length) return false;
    var diff = 0;
    for (var i = 0; i < actual.length; i++) {
      diff |= actual[i] ^ hash[i];
    }
    return diff == 0;
  }

  /// Checks [pin]; when it is right but this device pays too much for it (or it
  /// has no stored count, or one below [PinCost.min]), [better] is what to store instead.
  ({bool ok, String? better}) check(String pin) {
    final watch = Stopwatch()..start();
    if (!matches(pin)) return (ok: false, better: null);
    final slow = watch.elapsed > PinCost.target * 2;
    // Too cheap only comes from a backup somebody edited.
    final cheap = iterations < PinCost.min;
    if (!legacy && !cheap && !(slow && iterations > PinCost.min)) {
      return (ok: true, better: null);
    }
    final count = PinCost.measure();
    if (!legacy && !cheap && count >= iterations) {
      return (ok: true, better: null);
    }
    return (ok: true, better: PinHash.of(pin, iterations: count).encode());
  }
}

/// PBKDF2-HMAC-SHA256, one 32-byte block.
///
/// `package:cryptography` rebuilds the HMAC state on every round, which took
/// six seconds on a 32-bit television. Here the key's two states are computed
/// once, so a round is two compressions over fixed buffers.
Uint8List pbkdf2Sha256(List<int> password, List<int> salt, int iterations) {
  final w = Uint32List(64);
  var key = password;
  if (key.length > 64) key = _bytes(_hash(_start(), key, 0, w));
  final inner = _start();
  final outer = _start();
  _compress(inner, _pad(key, 0x36), w);
  _compress(outer, _pad(key, 0x5c), w);

  final state = Uint32List(8);
  // A digest is always the second block of its message: 64 + 32 bytes.
  final block = Uint32List(16);
  block[8] = 0x80000000;
  block[15] = 96 * 8;

  void outerHash() {
    block.setRange(0, 8, state);
    state.setAll(0, outer);
    _compress(state, block, w);
  }

  state.setAll(0, inner);
  _hash(state, [...salt, 0, 0, 0, 1], 64, w);
  outerHash();
  final result = Uint32List.fromList(state);
  for (var i = 1; i < iterations; i++) {
    block.setRange(0, 8, state);
    state.setAll(0, inner);
    _compress(state, block, w);
    outerHash();
    for (var j = 0; j < 8; j++) {
      result[j] ^= state[j];
    }
  }
  return _bytes(result);
}

Uint32List _start() => Uint32List.fromList(const [
  0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, //
  0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
]);

Uint32List _pad(List<int> key, int value) {
  final bytes = Uint8List(64)..fillRange(0, 64, value);
  for (var i = 0; i < key.length; i++) {
    bytes[i] ^= key[i];
  }
  return _words(bytes);
}

Uint32List _words(Uint8List bytes) {
  final data = ByteData.sublistView(bytes);
  final out = Uint32List(bytes.length ~/ 4);
  for (var i = 0; i < out.length; i++) {
    out[i] = data.getUint32(i * 4);
  }
  return out;
}

Uint8List _bytes(Uint32List words) {
  final data = ByteData(words.length * 4);
  for (var i = 0; i < words.length; i++) {
    data.setUint32(i * 4, words[i]);
  }
  return data.buffer.asUint8List();
}

/// Finishes hashing [message] into [state], which already took [before] bytes.
Uint32List _hash(
  Uint32List state,
  List<int> message,
  int before,
  Uint32List w,
) {
  final padded = Uint8List((message.length + 9 + 63) ~/ 64 * 64)
    ..setAll(0, message);
  padded[message.length] = 0x80;
  final words = _words(padded);
  words[words.length - 1] = (before + message.length) * 8;
  for (var i = 0; i < words.length; i += 16) {
    _compress(state, Uint32List.sublistView(words, i, i + 16), w);
  }
  return state;
}

void _compress(Uint32List state, Uint32List block, Uint32List w) {
  for (var i = 0; i < 16; i++) {
    w[i] = block[i];
  }
  for (var i = 16; i < 64; i++) {
    final x = w[i - 15];
    final y = w[i - 2];
    final s0 = ((x >>> 7) | (x << 25)) ^ ((x >>> 18) | (x << 14)) ^ (x >>> 3);
    final s1 = ((y >>> 17) | (y << 15)) ^ ((y >>> 19) | (y << 13)) ^ (y >>> 10);
    w[i] = w[i - 16] + s0 + w[i - 7] + s1;
  }
  var a = state[0], b = state[1], c = state[2], d = state[3];
  var e = state[4], f = state[5], g = state[6], h = state[7];
  for (var i = 0; i < 64; i++) {
    final s1 =
        ((e >>> 6) | (e << 26)) ^
        ((e >>> 11) | (e << 21)) ^
        ((e >>> 25) | (e << 7));
    final t1 = (h + s1 + (g ^ (e & (f ^ g))) + _k[i] + w[i]) & 0xffffffff;
    final s0 =
        ((a >>> 2) | (a << 30)) ^
        ((a >>> 13) | (a << 19)) ^
        ((a >>> 22) | (a << 10));
    final t2 = s0 + ((a & b) | (c & (a | b)));
    h = g;
    g = f;
    f = e;
    e = (d + t1) & 0xffffffff;
    d = c;
    c = b;
    b = a;
    a = (t1 + t2) & 0xffffffff;
  }
  state[0] += a;
  state[1] += b;
  state[2] += c;
  state[3] += d;
  state[4] += e;
  state[5] += f;
  state[6] += g;
  state[7] += h;
}

final Uint32List _k = Uint32List.fromList(const [
  0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, //
  0x923f82a4, 0xab1c5ed5, 0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3,
  0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174, 0xe49b69c1, 0xefbe4786,
  0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
  0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147,
  0x06ca6351, 0x14292967, 0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13,
  0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85, 0xa2bfe8a1, 0xa81a664b,
  0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
  0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a,
  0x5b9cca4f, 0x682e6ff3, 0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208,
  0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
]);
