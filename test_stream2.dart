import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:http/http.dart' as http;

void main() async {
  print('🔍 TEST HEADERS SU PROXY VIDXGO\n');
  
  final url = 'https://v.vidxgo.co/vxfile/hls/ABYRFkkLAx8ROlUMB08RAG5YUkxpBwUVWhUXXEI/master.m3u8';
  final headers = {
    'Origin': 'https://v.vidxgo.co',
    'Referer': 'https://v.vidxgo.co/',
    'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/137.0.0.0 Safari/537.36',
  };
  
  print('URL: $url');
  print('Headers: $headers\n');
  
  // Test con headers
  print('1️⃣  Con headers corretti:');
  try {
    final response = await http.get(Uri.parse(url), headers: headers);
    print('   Status: ${response.statusCode}');
    print('   Content-Length: ${response.body.length}');
    if (response.statusCode == 200) {
      print('   ✅ PRIMI 200 caratteri: ${response.body.substring(0, min(200, response.body.length))}');
    }
  } catch (e) {
    print('   ❌ ERRORE: $e');
  }
  
  print('\n2️⃣  Senza headers:');
  try {
    final response = await http.get(Uri.parse(url));
    print('   Status: ${response.statusCode}');
    print('   Content-Length: ${response.body.length}');
    if (response.statusCode == 200) {
      print('   ✅ PRIMI 200 caratteri: ${response.body.substring(0, min(200, response.body.length))}');
    } else {
      print('   ❌ Body: ${response.body.substring(0, min(200, response.body.length))}');
    }
  } catch (e) {
    print('   ❌ ERRORE: $e');
  }
}

int min(int a, int b) => a < b ? a : b;
