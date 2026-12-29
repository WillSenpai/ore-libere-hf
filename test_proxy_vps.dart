import 'dart:convert';
import 'dart:io';

void main() async {
  print('🔍 TEST VPS PROXY\n');
  
  // Testa il VPS proxy con l'estrattore
  final extractorUrl = 'https://toastflix.stremio-italia.eu/extractor/css?t=ABYRFkkLAx8ROlUMB08RAG5YUkxpBwU';
  final proxyUrl = 'https://tvvoo.online/proxy';
  
  // Costruisci l'URL per il proxy
  final fullProxyUrl = '$proxyUrl?url=${Uri.encodeComponent(extractorUrl)}';
  
  print('Proxy URL: $fullProxyUrl\n');
  
  try {
    final client = HttpClient();
    final request = await client.getUrl(Uri.parse(fullProxyUrl));
    final response = await request.close();
    
    print('Status: ${response.statusCode}');
    print('Content-Type: ${response.headers.contentType?.mimeType}');
    
    final chunks = <int>[];
    await for (final chunk in response) {
      chunks.addAll(chunk);
    }
    
    final body = String.fromCharCodes(chunks);
    print('Body (${body.length} caratteri):');
    print(body.substring(0, min(500, body.length)));
    
    client.close();
  } catch (e) {
    print('❌ ERRORE: $e');
  }
}

int min(int a, int b) => a < b ? a : b;
