import 'dart:convert';
import 'dart:io';
import '../lib/estrattore.dart';

Future<void> main() async {
  final urls = Map<String, String>.from(
      jsonDecode(File('.smoke/urls_provider.json').readAsStringSync()));

  final client = HttpClient()..badCertificateCallback = (_, __, ___) => true;

  for (final entry in urls.entries) {
    final prov = entry.key;
    final url = entry.value;
    stdout.write('[$prov] risolvo pagina... ');
    try {
      final flusso = await risolviPagina(url).timeout(Duration(seconds: 45));
      if (flusso == null) { print('NULL ❌'); continue; }
      stdout.write('indirizzo=${flusso.indirizzo.substring(0, math_min(flusso.indirizzo.length, 70))} ... ');
      // verifica del media finale
      final req = await client.openUrl('GET', Uri.parse(flusso.indirizzo))
          .timeout(Duration(seconds: 20));
      flusso.intestazioni.forEach((k, v) => req.headers.set(k, v));
      req.headers.set('Range', 'bytes=0-2047');
      final resp = await req.close().timeout(Duration(seconds: 20));
      final body = await resp.transform(const SystemEncoding().decoder).join();
      final ok = resp.statusCode == 200 || resp.statusCode == 206;
      print('HTTP ${resp.statusCode} ${ok ? 'OK ✅' : 'FAIL ❌'} len=${body.length}');
    } catch (e) {
      print('ECCEZIONE ❌ $e');
    }
  }
  client.close();
}

int math_min(int a, int b) => a < b ? a : b;
