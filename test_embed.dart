import 'dart:convert';
import 'dart:io';

void main() async {
  print('🔍 TEST EMBED VIXSRC\n');
  
  final embedUrl = 'https://vixsrc.to/embed/790935?token=35759c35528bc6409ccb1f5c616616f7&t=SW5jZXB0aW9u&expires=1798562256&lang=it&skin=vixsrc';
  
  print('Embed URL: $embedUrl\n');
  
  try {
    final client = HttpClient();
    final request = await client.openUrl('GET', Uri.parse(embedUrl));
    request.headers.set('Referer', 'https://vixsrc.to/');
    request.headers.set('Origin', 'https://vixsrc.to');
    request.headers.set('User-Agent', 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36');
    
    final response = await request.close();
    print('Status: ${response.statusCode}');
    
    final chunks = <int>[];
    await for (final chunk in response) {
      chunks.addAll(chunk);
    }
    
    final html = String.fromCharCodes(chunks);
    print('✓ HTML scaricato (${html.length} caratteri)');
    print('\nPrimi 1000 caratteri:');
    print(html.substring(0, min(1000, html.length)));
    
    // Cerca pattern che potrebbero essere la master playlist o il link diretto
    print('\n\n🔍 CERCO PATTERNE INTERESSANTI:');
    
    // Pattern per master.m3u8
    final masterPattern = RegExp(r"""['"]([^'"]*master\.m3u8[^'"]*)['"]""");
    final masterMatch = masterPattern.firstMatch(html);
    if (masterMatch != null) {
      print('✓ Trovato master.m3u8: ${masterMatch.group(1)}');
    }
    
    // Pattern per token
    final tokenPattern = RegExp(r"""['"]token['"]\s*:\s*['"]([^'"]+)['"]""");
    final tokenMatch = tokenPattern.firstMatch(html);
    if (tokenMatch != null) {
      print('✓ Trovato token: ${tokenMatch.group(1)}');
    }
    
    client.close();
    
  } catch (e, stack) {
    print('❌ ERRORE: $e');
    print(stack);
  }
}

int min(int a, int b) => a < b ? a : b;
