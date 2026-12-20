
import 'dart:convert';
import 'package:cryptography/cryptography.dart';

Future<void> main() async {
  final a = await X25519().newKeyPair();
  final priv = await a.extractPrivateKeyBytes();
  final pubA = (await a.extractPublicKey()).bytes;
  final b = await X25519().newKeyPairFromSeed(priv);
  final pubB = (await b.extractPublicKey()).bytes;
  print('priv len ${priv.length} b64 ${base64.encode(priv).length}');
  print('pub  len ${pubA.length} b64 ${base64.encode(pubA).length}');
  print('self-consistent: ${listEquals(pubA, pubB)}');
  // two different keys differ
  final c = await X25519().newKeyPair();
  final pubC = (await c.extractPublicKey()).bytes;
  print('distinct: ${!listEquals(pubA, pubC)}');
}
bool listEquals(List<int> a, List<int> b) => a.length == b.length && !a.asMap().entries.any((e) => e.value != b[e.key]);
