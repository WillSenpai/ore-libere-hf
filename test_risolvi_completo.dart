import 'dart:convert';
import 'dart:io';

void main() async {
  print('🔍 TEST COMPLETO RISOLUZIONE ESTRATTORE CSS\n');
  
  final url = 'https://toastflix.stremio-italia.eu/extractor/css?t=ABYRFkkLAx8ROlUMB08RAG5YUkxpBwU';
  
  print('URL: $url\n');
  
  try {
    // Scarica la pagina dell'estrattore
    final client = HttpClient();
    final request = await client.getUrl(Uri.parse(url));
    final response = await request.close();
    
    print('Step 1: Scaricamento pagina estrattore...');
    print('  Status: ${response.statusCode}');
    
    final chunks = <int>[];
    await for (final chunk in response) {
      chunks.addAll(chunk);
    }
    
    final html = String.fromCharCodes(chunks);
    print('  ✓ HTML scaricato (${html.length} caratteri)');
    
    // Estrai i parametri
    final paramsIndex = html.indexOf('EXTRACTOR_PARAMS');
    if (paramsIndex == -1) {
      print('  ❌ EXTRACTOR_PARAMS non trovato');
      return;
    }
    
    final jsonStart = html.indexOf('{', paramsIndex);
    var profondita = 0;
    var jsonEnd = jsonStart;
    
    for (var i = jsonStart; i < html.length; i++) {
      if (html[i] == '{') profondita++;
      if (html[i] == '}') {
        profondita--;
        if (profondita == 0) {
          jsonEnd = i + 1;
          break;
        }
      }
    }
    
    final paramsJson = html.substring(jsonStart, jsonEnd);
    final params = jsonDecode(paramsJson) as Map<String, dynamic>;
    print('  ✓ Parametri estratti: $params');
    
    // Aggiungi i parametri dalla query string
    final uri = Uri.parse(url);
    params.addAll(uri.queryParameters);
    print('  ✓ Parametri completi: $params');
    
    // Ora simula la chiamata API di vixsrc
    print('\nStep 2: Chiamata API vixsrc...');
    final tipo = params['type']?.toString() ?? 'movie';
    final id = params['id']?.toString() ?? '';
    final apiPath = tipo == 'series' 
        ? '/api/tv/$id/${params['season']}/${params['episode']}?lang=it'
        : '/api/movie/$id?lang=it';
    
    print('  API path: $apiPath');
    
    final apiRequest = await client.openUrl('GET', Uri.parse('https://vixsrc.to$apiPath'));
    apiRequest.headers.set('Referer', tipo == 'series' ? 'https://vixsrc.to/tv/$id/${params['season']}/${params['episode']}' : 'https://vixsrc.to/movie/$id');
    apiRequest.headers.set('Origin', 'https://vixsrc.to');
    apiRequest.headers.set('User-Agent', 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36');
    
    final apiResponse = await apiRequest.close();
    print('  Status API: ${apiResponse.statusCode}');
    
    final apiChunks = <int>[];
    await for (final chunk in apiResponse) {
      apiChunks.addAll(chunk);
    }
    
    final apiBody = String.fromCharCodes(apiChunks);
    print('  ✓ Risposta API (${apiBody.length} caratteri)');
    print('  primi 500: ${apiBody.substring(0, min(500, apiBody.length))}');
    
    client.close();
    
  } catch (e, stack) {
    print('❌ ERRORE: $e');
    print(stack);
  }
}

int min(int a, int b) => a < b ? a : b;
