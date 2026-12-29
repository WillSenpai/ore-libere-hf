import 'dart:io';
import 'dart:async';

void main() async {
  print('🔍 TEST PROXY VIDXGO CON/SENZA HEADERS\n');
  
  final url = 'https://v.vidxgo.co/vxfile/hls/ABYRFkkLAx8ROlUMB08RAG5YUkxpBwUVWhUXXEI/master.m3u8';
  final headers = {
    'Origin': 'https://v.vidxgo.co',
    'Referer': 'https://v.vidxgo.co/',
    'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/137.0.0.0 Safari/537.36',
  };
  
  print('URL: $url\n');
  
  // Test con headers
  print('1️⃣  Con headers:');
  try {
    final client = HttpClient();
    final request = await client.getUrl(Uri.parse(url));
    headers.forEach((key, value) => request.headers.add(key, value));
    final response = await request.close();
    
    print('   Status: ${response.statusCode}');
    print('   Content-Type: ${response.headers.contentType?.mimeType}');
    
    final chunks = <int>[];
    await for (final chunk in response) {
      chunks.addAll(chunk);
      if (chunks.length > 500) break;
    }
    
    if (response.statusCode == 200) {
      final body = String.fromCharCodes(chunks.take(300));
      print('   ✅ PRIMI 300 caratteri: $body');
    } else {
      final body = String.fromCharCodes(chunks.take(200));
      print('   ❌ Body: $body');
    }
    client.close();
  } catch (e) {
    print('   ❌ ERRORE: $e');
  }
  
  print('\n2️⃣  Senza headers:');
  try {
    final client = HttpClient();
    final request = await client.getUrl(Uri.parse(url));
    final response = await request.close();
    
    print('   Status: ${response.statusCode}');
    print('   Content-Type: ${response.headers.contentType?.mimeType}');
    
    final chunks = <int>[];
    await for (final chunk in response) {
      chunks.addAll(chunk);
      if (chunks.length > 500) break;
    }
    
    if (response.statusCode == 200) {
      final body = String.fromCharCodes(chunks.take(300));
      print('   ✅ PRIMI 300 caratteri: $body');
    } else {
      final body = String.fromCharCodes(chunks.take(200));
      print('   ❌ Body: $body');
    }
    client.close();
  } catch (e) {
    print('   ❌ ERRORE: $e');
  }
}
