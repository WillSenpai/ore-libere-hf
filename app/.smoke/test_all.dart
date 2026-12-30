import 'dart:convert';
import 'dart:io';
import '../lib/estrattore.dart';

Future<void> main() async {
  final urls = jsonDecode(await File('/tmp/urls.json').readAsString()) as Map<String, dynamic>;
  final client = HttpClient()..badCertificateCallback = (_, __, ___) => true;

  Future<String?> check(String label, String url) async {
    print('=== $label ===');
    try {
      final flusso = await risolviPagina(url);
      if (flusso == null) { print('  RISULTATO: null (risoluzione fallita)'); return 'FALLITO (null)'; }
      print('  playlist: ${flusso.indirizzo}');
      final req = await client.openUrl('GET', Uri.parse(flusso.indirizzo));
      flusso.intestazioni.forEach((k, v) => req.headers.set(k, v));
      final resp = await req.close().timeout(const Duration(seconds: 25));
      final corpo = (await resp.transform(const SystemEncoding().decoder).join()).trim();
      final eM3u8 = corpo.startsWith('#EXTM3U');
      print('  HTTP ${resp.statusCode}, corpo[0..80]: ${corpo.substring(0, corpo.length < 80 ? corpo.length : 80)}');
      if (eM3u8) {
        // playlist master -> variant -> segments
        final variante = corpo.split('\n').firstWhere(
          (l) => l.trim().isNotEmpty && !l.startsWith('#'), orElse: () => '');
        if (variante.isNotEmpty) {
          final varUrl = variante.startsWith('http') ? variante
              : Uri.parse(flusso.indirizzo).resolve(variante).toString();
          final r2 = await client.openUrl('GET', Uri.parse(varUrl));
          flusso.intestazioni.forEach((k, v) => r2.headers.set(k, v));
          final resp2 = await r2.close().timeout(const Duration(seconds: 25));
          final c2 = (await resp2.transform(const SystemEncoding().decoder).join()).trim();
          final seg = RegExp(r'^[^#].+', multiLine: true).firstMatch(c2)?.group(0) ?? '';
          print('  variante HTTP ${resp2.statusCode}, segmento[0..100]: ${seg.isEmpty ? "NESSUNO" : seg.substring(0, seg.length < 100 ? seg.length : 100)}');
          if (seg.isNotEmpty && !seg.startsWith('http')) {
            final r3 = await client.openUrl('GET', Uri.parse(varUrl).resolve(seg));
            flusso.intestazioni.forEach((k, v) => r3.headers.set(k, v));
            final resp3 = await r3.close().timeout(const Duration(seconds: 25));
            await resp3.drain<void>();
            print('  segmento HTTP ${resp3.statusCode}');
            if (resp3.statusCode != 200) return 'FALLITO (segmento ${resp3.statusCode})';
          } else if (seg.isNotEmpty) {
            final r3 = await client.openUrl('GET', Uri.parse(seg));
            flusso.intestazioni.forEach((k, v) => r3.headers.set(k, v));
            final resp3 = await r3.close().timeout(const Duration(seconds: 25));
            await resp3.drain<void>();
            print('  segmento HTTP ${resp3.statusCode}');
            if (resp3.statusCode != 200) return 'FALLITO (segmento ${resp3.statusCode})';
          }
        }
        return 'OK';
      } else if (corpo.startsWith('http') || corpo.contains('="')) {
        return 'OK (risposta non-HLS)';
      } else {
        return 'SOSPETTO: ${resp.statusCode} corpo inatteso';
      }
    } catch (e) {
      return 'ECCEZIONE: $e';
    }
  }

  for (final k in ['css', 'gx', 'voe', 'cl6', 'dd', 'v12']) {
    if (!urls.containsKey(k)) { print('=== $k === URL mancante'); continue; }
    final r = await check(k, urls[k] as String);
    print('>>> $k: $r\n');
  }
  client.close();
}
