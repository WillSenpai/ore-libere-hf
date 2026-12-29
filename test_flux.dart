import 'dart:convert';
import 'dart:io';

void main() async {
  print('🔍 TEST RISOLUZIONE FLUSSO\n');
  
  // Simula quello che fa l'app quando l'utente clicca su uno stream
  final externalUrl = 'https://toastflix.stremio-italia.eu/extractor/css?t=ABYRFkkLAx8ROlUMB08RAG5YUkxpBwU';
  
  print('External URL: $externalUrl\n');
  print('Tentativo di risoluzione...\n');
  
  // Prova a risolvere come se fosse un estrattore
  try {
    final client = HttpClient();
    final request = await client.getUrl(Uri.parse(externalUrl));
    final response = await request.close();
    
    print('Status HTTP: ${response.statusCode}');
    print('Content-Type: ${response.headers.contentType?.mimeType}');
    
    if (response.statusCode == 200) {
      final chunks = <int>[];
      await for (final chunk in response) {
        chunks.addAll(chunk);
      }
      
      final body = String.fromCharCodes(chunks);
      print('✓ Ricevuto contenuto HTML (${body.length} caratteri)');
      print('\n⚠️  QUESTO È UN ESTRATTORE, NON UNO STREAM DIRETTO!');
      print('   Il codice dovrebbe riconoscerlo e risolvere il link reale.');
    }
    
    client.close();
  } catch (e) {
    print('❌ ERRORE: $e');
  }
}
