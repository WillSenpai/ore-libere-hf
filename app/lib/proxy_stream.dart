import 'dart:convert';

/// Riconosce gli indirizzi degli addon che ne contengono un altro nella query
/// (`manifest.m3u8?master=...`, `index.m3u8?m=...`) e restituisce quello
/// contenuto. Null se non c'è, o se non è un indirizzo web.
///
/// È solo analisi di testo: nessuna richiesta di rete.
String? risolviProxyUrl(String url) {
  try {
    final uri = Uri.parse(url);
    final query = uri.queryParameters;
    final path = uri.path.toLowerCase();

    if (path.endsWith('manifest.m3u8') && query.containsKey('master')) {
      final master = query['master']!;
      final q = query['quality'];
      return _seWeb(
        q == null || q.isEmpty || !_web(master)
            ? master
            : '$master${master.contains('?') ? '&' : '?'}quality=$q',
      );
    }

    if (path.endsWith('index.m3u8') && query.containsKey('m')) {
      final base = _seWeb(_daBase64(query['m']!));
      final relativo = query['p'];
      return base == null || relativo == null
          ? base
          : _seWeb(Uri.parse(base).resolve(_daBase64(relativo)).toString());
    }

    for (final chiave in ['u', 'url', 'src', 'source', 'file', 'video']) {
      final trovato = _seWeb(query[chiave]);
      if (trovato != null) return trovato;
    }
  } on FormatException {
    // Indirizzo o base64 malformato: resta l'originale.
  }
  return null;
}

/// Gli indirizzi da tentare, in ordine e senza ripetizioni: prima il link
/// dell'addon, che spesso è l'unico accettato, poi quello che contiene.
List<String> indirizziDaProvare(String url) {
  final risolto = risolviProxyUrl(url);
  return [url, if (risolto != null && risolto != url) risolto];
}

String _daBase64(String testo) =>
    utf8.decode(base64Url.decode(base64Url.normalize(testo)));

bool _web(String indirizzo) {
  final u = Uri.tryParse(indirizzo);
  return u != null &&
      (u.scheme == 'http' || u.scheme == 'https') &&
      u.host.isNotEmpty;
}

String? _seWeb(String? indirizzo) =>
    indirizzo != null && _web(indirizzo) ? indirizzo : null;
