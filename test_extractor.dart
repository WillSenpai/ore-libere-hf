import 'dart:io';

void main() async {
  print('🔍 TEST ESTRATTORE CSS\n');
  
  final url = 'https://toastflix.stremio-italia.eu/extractor/css?t=ABYRFkkLAx8ROlUMB08RAG5YUkxpBwU';
  
  print('URL: $url\n');
  
  try {
    final client = HttpClient();
    final request = await client.getUrl(Uri.parse(url));
    final response = await request.close();
    
    print('Status: ${response.statusCode}');
    print('Content-Type: ${response.headers.contentType?.mimeType}');
    
    final chunks = <int>[];
    await for (final chunk in response) {
      chunks.addAll(chunk);
    }
    
    final body = String.fromCharCodes(chunks);
    print('\n✅ Body (${body.length} caratteri):');
    print(body.substring(0, min(1000, body.length)));
    
    client.close();
  } catch (e) {
    print('❌ ERRORE: $e');
  }
}

int min(int a, int b) => a < b ? a : b;
