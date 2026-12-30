import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:studio/proxy_stream.dart';

String _b64(String s) => base64Url.encode(utf8.encode(s)).replaceAll('=', '');

void main() {
  const vero = 'https://s.it/hls/film/playlist.m3u8';

  test('manifest.m3u8?master=', () {
    final u = 'https://p.it/x/manifest.m3u8?master=${Uri.encodeComponent(vero)}';
    expect(risolviProxyUrl(u), vero);
    expect(risolviProxyUrl('$u&quality=1080p'), '$vero?quality=1080p');
  });

  test('index.m3u8?m=, anche con il percorso relativo in p', () {
    final u = 'https://p.it/x/index.m3u8?m=${_b64(vero)}';
    expect(risolviProxyUrl(u), vero);
    expect(
      risolviProxyUrl('$u&p=${_b64('audio/it/audio.m3u8')}'),
      'https://s.it/hls/film/audio/it/audio.m3u8',
    );
  });

  test('playlist.m3u8?u= e varianti', () {
    for (final k in ['u', 'url', 'src', 'source', 'file', 'video']) {
      expect(
        risolviProxyUrl(
          'https://p.it/playlist.m3u8?$k=${Uri.encodeComponent(vero)}',
        ),
        vero,
        reason: k,
      );
    }
  });

  test('ciò che non è un indirizzo web non viene restituito', () {
    for (final u in [
      'https://p.it/v.mp4',
      'https://p.it/v.mp4?file=abc',
      'https://p.it/v.mp4?url=file%3A%2F%2F%2FC%3A%2Fx.mp4',
      'https://p.it/index.m3u8?m=%25%25%25',
      'https://p.it/index.m3u8?m=${_b64('non un indirizzo')}',
      'https://p.it/manifest.m3u8?master=',
      r'C:\film\a.mkv',
      '',
    ]) {
      expect(risolviProxyUrl(u), isNull, reason: u);
    }
  });

  test("prima il link dell'addon, poi al massimo quello risolto", () {
    final u = 'https://p.it/manifest.m3u8?master=${Uri.encodeComponent(vero)}';
    expect(indirizziDaProvare(u), [u, vero]);
    expect(indirizziDaProvare(vero), [vero]);
    expect(indirizziDaProvare(r'C:\film\a.mkv'), [r'C:\film\a.mkv']);
  });
}
