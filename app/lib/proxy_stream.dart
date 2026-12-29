import 'dart:convert';

/// Riconosce e risolve gli URL proxy stile addon che contengono l'URL reale
/// nella query string (es. "manifest.m3u8?master=..." o "index.m3u8?m=<base64>").
/// Restituisce l'URL reale se riconosciuto, null altrimenti.
String? risolviProxyUrl(String url) {
  try {
    final uri = Uri.parse(url);
    final query = uri.queryParameters;
    final path = uri.pathSegments.join('/').toLowerCase();

    // Pattern: manifest.m3u8?master=<url>&quality=...
    if (path.endsWith('manifest.m3u8') && query.containsKey('master')) {
      final masterUrl = query['master']!;
      final q = query['quality'];
      if (q != null && q.isNotEmpty) {
        return '$masterUrl${masterUrl.contains('?') ? '&' : '?'}quality=$q';
      }
      return masterUrl;
    }

    // Pattern: index.m3u8?m=<base64>
    if (path.endsWith('index.m3u8') && query.containsKey('m')) {
      final mParam = query['m']!;
      // Decodifica base64 URL-safe (gestisci padding mancante).
      var b64 = mParam.replaceAll('-', '+').replaceAll('_', '/');
      b64 += '=' * ((4 - b64.length % 4) % 4);
      try {
        return utf8.decode(base64.decode(b64));
      } catch (_) {
        // Se il base64 non è valido, prova a usare l'URL così com'è.
        return mParam;
      }
    }

    // Pattern: playlist.m3u8?u=<url> o varianti comuni.
    for (final chiave in ['u', 'url', 'src', 'source', 'file', 'video']) {
      if (query.containsKey(chiave)) {
        return query[chiave]!;
      }
    }

    return null;
  } catch (_) {
    return null;
  }
}
