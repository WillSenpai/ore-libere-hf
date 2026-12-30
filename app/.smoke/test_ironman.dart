import 'dart:io';
import 'package:flutter_rust_bridge/flutter_rust_bridge.dart';

Future<void> main() async {
  print('🧪 Test E2E per Iron Man (tt0371746)');
  print('=' * 60);
  
  final imdbId = 'tt0371746';
  final baseUrl = 'https://toastflix.stremio-italia.eu';
  
  // Test per ciascun provider
  final providers = ['css', 'gx', 'voe', 'dd', 'v12', 'cl6'];
  final results = <String, bool>{};
  
  for (final provider in providers) {
    print('\n[$provider] Test in corso...');
    try {
      final url = '$baseUrl/extractor/$provider?t=';
      final client = HttpClient();
      final request = await client.getUrl(Uri.parse(url));
      final response = await request.close();
      final html = await response.transform(SystemEncoding().decoder).join();
      
      if (html.contains('EXTRACTOR_PARAMS') && !html.contains('EXTRACTOR_PARAMS = {}')) {
        print('✅ $provider: HTML con parametri presenti');
        results[provider] = true;
      } else if (html.contains('EXTRACTOR_PARAMS = {}')) {
        print('❌ $provider: Parametri vuoti');
        results[provider] = false;
      } else {
        print('❌ $provider: Risposta inattesa');
        results[provider] = false;
      }
      client.close();
    } catch (e) {
      print('❌ $provider: Errore $e');
      results[provider] = false;
    }
  }
  
  print('\n' + '=' * 60);
  print('📊 RISULTATI');
  print('=' * 60);
  
  final successCount = results.values.where((v) => v).length;
  for (final entry in results.entries) {
    print('${entry.key}: ${entry.value ? '✅ OK' : '❌ FAIL'}');
  }
  
  print('\n✅ Successi: $successCount/${results.length}');
  
  if (successCount == results.length) {
    print('\n🎉 Tutti gli estrattori funzionano per Iron Man!');
  } else {
    print('\n⚠️  Alcuni estrattori falliscono');
  }
}
