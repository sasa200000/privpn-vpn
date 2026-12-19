import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:bcrypt/bcrypt.dart';
import 'package:crypto/crypto.dart';

/// SRP-6a client for Proton's API — a literal port of the official
/// references (`ProtonMail/go-srp`, `python-proton-core/proton/session/srp`).
///
/// Every byte encoding is **little-endian** (the references reverse on the
/// wire; this is the #1 source of bugs when porting SRP).
///
/// ⚠ Deferred verification: the references verify the PGP clear-signature on
/// the modulus against a pinned Proton key. This port does NOT (OpenPGP
/// verification is a large surface); TLS to vpn-api.proton.me is the
/// compensating control.
class ProtonSrp {
  static const int srpLen = 256;

  /// PMHash(d) = SHA512(d‖0) ‖ SHA512(d‖1) ‖ SHA512(d‖2) ‖ SHA512(d‖3)
  /// → 256 bytes. This replaces plain SHA-256 everywhere in SRP.
  static Uint8List pmHash(List<int> data) {
    final out = BytesBuilder();
    for (var i = 0; i < 4; i++) {
      out.add(sha512.convert(<int>[...data, i]).bytes);
    }
    return out.takeBytes();
  }

  /// Little-endian bytes → integer (python `int.from_bytes(s, 'little')`).
  static BigInt bytesToLongLE(List<int> b) {
    var n = BigInt.zero;
    for (var i = b.length - 1; i >= 0; i--) {
      n = (n << 8) | BigInt.from(b[i]);
    }
    return n;
  }

  /// Integer → fixed-width little-endian bytes (python `n.to_bytes(w, 'little')`).
  static Uint8List longToBytesLE(BigInt n, int width) {
    final out = Uint8List(width);
    var v = n;
    for (var i = 0; i < width; i++) {
      out[i] = (v & BigInt.from(0xff)).toInt();
      v >>= 8;
    }
    return out;
  }

  static const _stdB64 = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
  static const _bcryptB64 = './ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789';

  /// bcrypt's adapted base64 (alphabet `./A-Za-z0-9`, no padding) of
  /// `(salt ‖ b"proton")[:16]`, truncated to the 22 chars bcrypt needs.
  static String bcryptSalt(List<int> salt) {
    final s = <int>[...salt, ...utf8.encode('proton')].take(16).toList();
    final b64 = base64.encode(s); // std alphabet + '=' padding
    final buf = StringBuffer();
    for (var i = 0; i < b64.length; i++) {
      final ch = b64[i];
      final j = _stdB64.indexOf(ch);
      buf.write(j < 0 ? ch : _bcryptB64[j]); // '=' passes through, cut below
    }
    return buf.toString().substring(0, 22);
  }

  /// x-prehash for auth versions 3/4:
  /// `PMHash(bcrypt(password≤72B, "$2y$10$" + bcryptSalt(salt)) ‖ N_le256)`.
  static Uint8List hashPassword(int version, String password, List<int> salt, Uint8List modulusLE) {
    if (version < 3) {
      throw UnsupportedError('Proton auth version $version is unsupported (login via web once to upgrade)');
    }
    var pw = utf8.encode(password);
    if (pw.length > 72) pw = pw.sublist(0, 72); // bcrypt's hard limit (python truncates too)
    final hashed = BCrypt.hashpw(String.fromCharCodes(pw), '\$2y\$10\$${bcryptSalt(salt)}');
    return pmHash(<int>[...utf8.encode(hashed), ...modulusLE]);
  }

  /// Strip the PGP clear-sign armor around the modulus and base64-decode it.
  static Uint8List stripModulus(String signed) {
    final start = signed.indexOf('\n\n');
    final end = signed.indexOf('-----BEGIN PGP SIGNATURE-----');
    if (start < 0 || end < 0 || end <= start) {
      throw FormatException('unexpected modulus armor');
    }
    final body = signed.substring(start + 2, end).replaceAll(RegExp(r'\s'), '');
    return base64.decode(body);
  }

  static Uint8List _randomSecretA() {
    final r = Random.secure();
    final a = Uint8List(32);
    for (var i = 0; i < 32; i++) {
      a[i] = r.nextInt(256);
    }
    a[31] |= 0x80; // python get_random_of_length(32): set bit 255
    return a;
  }

  /// Run the client half of SRP-6a.
  ///
  /// [fixedSecretA] exists only for test vectors (deterministic `a`).
  /// Returns ClientEphemeral (A), ClientProof (M1) and the ExpectedServerProof
  /// (M2) — all raw bytes; the API layer base64-encodes them.
  static SrpProofs proofs({
    required Uint8List modulus, // raw bytes from auth/info (armor stripped)
    required List<int> salt,
    required String password,
    required Uint8List serverEphemeral,
    required int version,
    Uint8List? fixedSecretA,
  }) {
    final N = bytesToLongLE(modulus);
    final g = BigInt.two;
    final gLE = longToBytesLE(g, srpLen);
    final nLE = longToBytesLE(N, srpLen);

    // k = PMHash(g‖N) as int
    final k = bytesToLongLE(pmHash(<int>[...gLE, ...nLE]));

    // a (secret), A = g^a mod N — all little-endian on the wire
    final aBytes = fixedSecretA ?? _randomSecretA();
    final a = bytesToLongLE(aBytes);
    final A = g.modPow(a, N);
    final aLE = longToBytesLE(A, srpLen);

    // B = server ephemeral (little-endian int)
    final B = bytesToLongLE(serverEphemeral);
    if (B % N == BigInt.zero) {
      throw StateError('SRP safety check failed: B mod N == 0');
    }
    // u = PMHash(A‖B) as int
    final u = bytesToLongLE(pmHash(<int>[...aLE, ...serverEphemeral]));
    if (u == BigInt.zero) {
      throw StateError('SRP safety check failed: u == 0');
    }

    // x from the password, v = g^x mod N
    final x = bytesToLongLE(hashPassword(version, password, salt, nLE));
    final v = g.modPow(x, N);

    // S = (B − k·v)^(a + u·x) mod N  (normalize the base into [0, N))
    var base = (B - k * v) % N;
    if (base.isNegative) base += N;
    final S = base.modPow(a + u * x, N);
    final K = longToBytesLE(S, srpLen);

    // M1 = PMHash(A‖B‖K) ; M2 = PMHash(A‖M1‖K)
    final M1 = pmHash(<int>[...aLE, ...serverEphemeral, ...K]);
    final M2 = pmHash(<int>[...aLE, ...M1, ...K]);

    return SrpProofs(clientEphemeral: aLE, clientProof: M1, expectedServerProof: M2);
  }
}

class SrpProofs {
  final Uint8List clientEphemeral; // A
  final Uint8List clientProof; // M1
  final Uint8List expectedServerProof; // M2
  const SrpProofs({
    required this.clientEphemeral,
    required this.clientProof,
    required this.expectedServerProof,
  });
}
