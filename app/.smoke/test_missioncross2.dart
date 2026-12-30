import 'dart:convert';
import 'dart:io';
import '../lib/estrattore.dart';

Future<void> main() async {
  // Mission-Cross 2 ID: tt38958590
  final imdbId = 'tt38958590';
  
  // Costruisci gli URL degli estrattori con i parametri corretti
  final extractorUrls = {
    'css': 'https://toastflix.stremio-italia.eu/extractor/css?imdb_id=$imdbId&type=movie',
    'gx': 'https://toastflix.stremio-italia.eu/extractor/gx?imdb_id=$imdbId',
    'voe': 'https://toastflix.stremio-italia.eu/extractor/voe?imdb_id=$imdbId',
    'dd': 'https://toastflix.stremio-italia.eu/extractor/dd?imdb_id=$imdbId',
    'v12': 'https://toastflix.stremio-italia.eu/extractor/v12?imdb_id=$imdbId',
    'cl6': 'https://toastflix.stremio-italia.eu/extractor/cl6?imdb_id=$imdbId',
  };

  final results = <String, Map<String, dynamic>>{};
  
  print('🧪 Test E2E per Mission-Cross 2 (tt38958590)');
  print('=' * 60);
  
  for (final entry in extractorUrls.entries) {
    final provider = entry.key;
    final url = entry.value;
    
    stdout.write('[$provider] Risoluzione pagina... ');
    
    try {
      final flusso = await risolviPagina(url).timeout(Duration(seconds: 45));
      
      if (flusso == null) {
        print('❌ NULL');
        results[provider] = {'status': 'failed', 'error': 'Risoluzione restituita null'};
        continue;
      }
      
      stdout.write('✅ indirizzo=\${flusso.indirizzo.substring(0, math_min(flusso.indirizzo.length, 50))}... ');
      
      // Verifica del media finale con Range header
      final client = HttpClient()..badCertificateCallback = (_, __, ___) => true;
      try {
        final req = await client.openUrl('GET', Uri.parse(flusso.indirizzo))
            .timeout(Duration(seconds: 20));
        flusso.intestazioni.forEach((k, v) => req.headers.set(k, v));
        req.headers.set('Range', 'bytes=0-4095');
        
        final resp = await req.close().timeout(Duration(seconds: 20));
        final body = await resp.transform(const SystemEncoding().decoder).join();
        
        final ok = resp.statusCode == 200 || resp.statusCode == 206;
        print('HTTP \${resp.statusCode} \${ok ? "✅" : "❌"} len=\${body.length}');
        
        results[provider] = {
          'status': ok ? 'success' : 'failed',
          'url': flusso.indirizzo,
          'httpStatus': resp.statusCode,
          'bodyLength': body.length,
          'hasIntestazioni': flusso.intestazioni.isNotEmpty,
        };
      } catch (e) {
        print('❌ ECCEZIONE verifica media: \$e');
        results[provider] = {'status': 'error', 'error': e.toString()};
      } finally {
        client.close(force: true);
      }
    } catch (e) {
      print('❌ ECCEZIONE: \$e');
      results[provider] = {'status': 'error', 'error': e.toString()};
    }
    
    await Future.delayed(Duration(milliseconds: 500));
  }
  
  print('\n' + '=' * 60);
  print('📊 RISULTATI FINALI');
  print('=' * 60);
  
  results.forEach((provider, data) {
    final status = data['status'] == 'success' ? '✅ PASS' : '❌ FAIL';
    print('$provider: $status');
    if (data.containsKey('url')) {
      final urlStr = data['url'] as String;
      print('  URL: ${urlStr.substring(0, math_min(urlStr.length, 80))}...');
    }
    if (data.containsKey('httpStatus')) {
      print('  HTTP: ${data['httpStatus']}, Body: ${data['bodyLength']} byte');
    }
    if (data.containsKey('error')) {
      print('  Errore: ${data['error']}');
    }
  });
  
  final successCount = results.values.where((v) => v['status'] == 'success').length;
  print('\n✅ Successi: \$successCount/\${results.length}');
}

int math_min(int a, int b) => a < b ? a : b;
