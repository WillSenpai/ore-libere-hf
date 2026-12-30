import 'dart:io';
import '../lib/estrattore.dart';

Future<void> main() async {
  final provider = [
    ('dd', 'https://tvvoo.online/proxy?url=https%3A%2F%2Ftoastflix.stremio-italia.eu%2Fextractor%2Fdd%3Ft%3DE2A5JgQZpRwXmLkNvUcYbA'),
    ('cl6', 'https://tvvoo.online/proxy?url=https%3A%2F%2Ftoastflix.stremio-italia.eu%2Fextractor%2Fcl6%3Ft%3DP9qK2sV4rMnLxWzYtJdHcQ'),
    ('voe', 'https://tvvoo.online/proxy?url=https%3A%2F%2Ftoastflix.stremio-italia.eu%2Fextractor%2Fvoe%3Ft%3DA8bN3mK5pRqWvXzYtJdHcQ'),
    ('gx', 'https://tvvoo.online/proxy?url=https%3A%2F%2Ftoastflix.stremio-italia.eu%2Fextractor%2Fgx%3Ft%3DB7cM4nL6qSpXwYzYtJdHcQ'),
    ('v12', 'https://tvvoo.online/proxy?url=https%3A%2F%2Ftoastflix.stremio-italia.eu%2Fextractor%2Fv12%3Ft%3DC6dN5oM7rTqXwYzYtJdHcQ'),
  ];

  for (final (name, url) in provider) {
    print('━━━ $name ━━━');
    try {
      final flusso = await risolviPagina(url);
      if (flusso == null) {
        print('  ❌ Risoluzione fallita');
        continue;
      }
      print('  ✅ Playlist: ${flusso.indirizzo.substring(0, flusso.indirizzo.length < 60 ? flusso.indirizzo.length : 60)}...');
      final client = HttpClient()..badCertificateCallback = (_, __, ___) => true;
      final req = await client.openUrl('GET', Uri.parse(flusso.indirizzo));
      flusso.intestazioni.forEach((k, v) => req.headers.set(k, v));
      final resp = await req.close();
      final corpo = await resp.transform(const SystemEncoding().decoder).join();
      final ok = corpo.contains("#EXTM3U") || corpo.contains("http");
      print('  HTTP ${resp.statusCode}, è valido: $ok');
      client.close();
    } catch (e) {
      print('  ❌ Errore: $e');
    }
    await Future.delayed(Duration(seconds: 1));
  }
}
