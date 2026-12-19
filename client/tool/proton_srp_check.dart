// Test-vector gate for the Proton SRP port (see skill: third-party-api-integration).
//
// The vectors in proton_srp_vector.json were produced by the OFFICIAL
// python-proton-core SRP client (proton/session/srp) against a LIVE
// /core/v4/auth/info challenge with a FIXED client secret `a`.
// This script must reproduce A / M1 / M2 byte-for-byte before the port is
// allowed to talk to the network — a wrong proof and a wrong password are
// indistinguishable (both come back as error 8002).
//
// Run:  dart run tool/proton_srp_check.dart
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:privpn_client/proton/proton_srp.dart';

void main() {
  final raw = File('tool/proton_srp_vector.json').readAsStringSync();
  final v = jsonDecode(raw) as Map<String, dynamic>;

  List<int> unhex(String h) => [for (var i = 0; i < h.length; i += 2) int.parse(h.substring(i, i + 2), radix: 16)];
  Uint8List unhex8(String h) => Uint8List.fromList(unhex(h));
  final modulus = base64.decode(v['modulus_b64'] as String);
  final saltB = unhex(v['salt_hex'] as String);
  final bEphemeral = unhex8(v['B_hex'] as String);
  final fixedA = unhex8(v['a_hex'] as String);

  final p = ProtonSrp.proofs(
    modulus: modulus,
    salt: saltB,
    password: 'TestPass123!',
    serverEphemeral: bEphemeral,
    version: v['version'] as int,
    fixedSecretA: fixedA,
  );

  String hex(List<int> b) => b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();

  var failed = false;
  void check(String name, List<int> got, String wantHex) {
    final g = hex(got);
    final ok = g == wantHex;
    print('${ok ? "PASS" : "FAIL"}  $name');
    if (!ok) {
      failed = true;
      print('  want: $wantHex');
      print('  got : $g');
    }
  }

  check('modulus decoded', modulus, v['modulus_hex'] as String);
  check('A  (client ephemeral)', p.clientEphemeral, v['A_hex'] as String);
  check('M1 (client proof)', p.clientProof, v['M1_hex'] as String);
  check('M2 (expected server proof)', p.expectedServerProof, v['M2_hex'] as String);

  // sanity: bcrypt salt helper must be 22 chars of the bcrypt alphabet
  final s = ProtonSrp.bcryptSalt(saltB);
  final saltOk = s.length == 22 && RegExp(r'^[./A-Za-z0-9]{22}$').hasMatch(s);
  print('${saltOk ? "PASS" : "FAIL"}  bcrypt salt (22 chars): "$s"');
  if (!saltOk) failed = true;

  if (failed) {
    stderr.writeln('SRP VECTOR GATE FAILED — do not wire this port to the network');
    exit(1);
  }
  print('ALL VECTORS MATCH — SRP port verified against python-proton-core');
}
