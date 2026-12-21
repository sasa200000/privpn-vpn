
import 'dart:convert';
import 'dart:io';
Future<void> main() async {
  final path = '/tmp/geph_test_${DateTime.now().microsecondsSinceEpoch}.sock';
  final server = await ServerSocket.bind(InternetAddress(path, type: InternetAddressType.unix), 0);
  server.listen((s) { s.add(utf8.encode('hello\n')); });
  final c = await Socket.connect(InternetAddress(path, type: InternetAddressType.unix), 0);
  final data = await c.first.timeout(const Duration(seconds: 3));
  print('unix socket works: ${utf8.decode(data).trim()}');
  c.destroy(); await server.close();
}
