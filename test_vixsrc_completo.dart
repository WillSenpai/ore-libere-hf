import 'dart:convert';
import 'dart:io';

void main() async {
  print('🔍 TEST COMPLETO VIXSRC\n');
  
  final client = HttpClient();
  
  try {
    // Step 1: Chiama l'API
    print('Step 1: API vixsrc...');
    final apiRequest = await client.openUrl('GET', Uri.parse('https://vixsrc.to/api/movie/tt1375666?lang=it'));
    apiRequest.headers.set('Referer', 'https://vixsrc.to/movie/tt1375666');
    apiRequest.headers.set('Origin', 'https://vixsrc.to');
    apiRequest.headers.set('User-Agent', 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36');
    
    final apiResponse = await apiRequest.close();
    final apiBody = await apiResponse.transform(utf8.decoder).join();
    final apiData = jsonDecode(apiBody);
    
    print('  ✓ API response: $apiData');
    
    final src = apiData['src'] as String;
    final embedUrl = src.startsWith('http') ? src : 'https://vixsrc.to$src';
    
    print('  Embed URL: $embedUrl');
    print('  Tempo corrente: ${DateTime.now().toIso8601String()}');
    
    // Step 2: Chiama l'embed SUBITO
    print('\nStep 2: Embed URL (immediatamente)...');
    final embedRequest = await client.openUrl('GET', Uri.parse(embedUrl));
    embedRequest.headers.set('Referer', 'https://vixsrc.to/');
    embedRequest.headers.set('Origin', 'https://vixsrc.to');
    embedRequest.headers.set('User-Agent', 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36');
    embedRequest.headers.set('Accept', 'text/html,application/xhtml+xml');
    
    final embedResponse = await embedRequest.close();
    print('  Status: ${embedResponse.statusCode}');
    
    if (embedResponse.statusCode == 200) {
      final embedBody = await embedResponse.transform(utf8.decoder).join();
      print('  ✓ Embed HTML (${embedBody.length} caratteri)');
      
      // Cerca il token e la playlist
      final tokenPattern = RegExp(r"""['"]token['"]\s*:\s*['"]([^'"]+)['"]""");
      final expiresPattern = RegExp(r"""['"]expires['"]\s*:\s*['"]([^'"]+)['"]""");
      final playlistPattern = RegExp(r"""['"]([^'"]*\.m3u8[^'"]*)['"]""");
      
      final tokenMatch = tokenPattern.firstMatch(embedBody);
      final expiresMatch = expiresPattern.firstMatch(embedBody);
      final playlistMatch = playlistPattern.firstMatch(embedBody);
      
      if (tokenMatch != null) print('  ✓ Token: ${tokenMatch.group(1)}');
      if (expiresMatch != null) print('  ✓ Expires: ${expiresMatch.group(1)}');
      if (playlistMatch != null) print('  ✓ Playlist: ${playlistMatch.group(1)}');
      
      if (tokenMatch != null && expiresMatch != null && playlistMatch != null) {
        final playlist = '${playlistMatch.group(1)}?token=${tokenMatch.group(1)}&expires=${expiresMatch.group(1)}';
        print('\n✅ RISOLUZIONE RIUSCITA!');
        print('   Playlist finale: $playlist');
      }
    } else {
      final embedBody = await embedResponse.transform(utf8.decoder).join();
      print('  ❌ Errore: ${embedResponse.statusCode}');
      print('  Body: ${embedBody.substring(0, min(300, embedBody.length))}');
    }
    
    client.close();
    
  } catch (e, stack) {
    print('❌ ERRORE: $e');
    print(stack);
    client.close();
  }
}

int min(int a, int b) => a < b ? a : b;
