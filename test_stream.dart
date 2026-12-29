import 'dart:convert';
import 'dart:io';
import 'app/lib/estrattore.dart';

void main() async {
  print('🔍 TEST DIAGNOSI STREAM DIRETTI\n');
  
  // Test 1: Stream estrattore css
  print('1️⃣  Test stream css (estrattore):');
  try {
    final url = 'https://toastflix.stremio-italia.eu/extractor/css?t=ABYRFkkLAx8ROlUMB08RAG5YUkxpBwU';
    print('   URL: $url');
    final flusso = await risolviPagina(url).timeout(const Duration(seconds: 15));
    print('   ✅ RISOLTO: ${flusso?.indirizzo}');
    print('   Headers: ${flusso?.intestazioni}');
  } catch (e) {
    print('   ❌ ERRORE: $e');
  }
  
  print('');
  
  // Test 2: Stream con headers (proxy)
  print('2️⃣  Test stream proxy con headers:');
  try {
    // Simula quello che fa l'addon per uno stream con headers
    final url = 'https://v.vidxgo.co/vxfile/hls/ABYRFkkLAx8ROlUMB08RAG5YUkxpBwUVWhUXXEI/master.m3u8';
    final headers = {
      'Origin': 'https://v.vidxgo.co',
      'Referer': 'https://v.vidxgo.co/',
      'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36',
    };
    print('   URL: $url');
    print('   Headers: $headers');
    final flusso = await risolviPaginaConHeaders(url, headers).timeout(const Duration(seconds: 15));
    if (flusso != null) {
      print('   ✅ RISOLTO: ${flusso.indirizzo}');
    } else {
      print('   ⚠️  Null (non è una pagina estrattore)');
    }
  } catch (e) {
    print('   ❌ ERRORE: $e');
  }
  
  print('\n🏁 Test completati');
}
