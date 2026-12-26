import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Flusso diretto risolto da una pagina di estrattore: indirizzo del
/// media e intestazioni che il server pretenda per consegnarlo.
class FlussoEstratto {
  const FlussoEstratto(this.indirizzo, this.intestazioni);

  /// URL della playlist (o della variante) da passare al player.
  final String indirizzo;

  /// Intestazioni da allegare alle richieste del player.
  final Map<String, String> intestazioni;
}

const _agente =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/137.0.0.0 Safari/537.36';

/// True se [url] punta a una pagina degli estrattori dell'addon.
bool paginaEstrattore(String? url) {
  if (url == null) return false;
  final u = Uri.tryParse(url);
  return u != null && u.pathSegments.contains('extractor');
}

/// Risolve in modo nativo la pagina di estrattore [url], replicando la
/// catena di richieste che il browser farebbe: pagina -> API del provider
/// -> embed -> playlist. Restituisce null se non è una pagina conosciuta o
/// se la risoluzione fallisce.
Future<FlussoEstratto?> risolviPagina(String url) async {
  if (!paginaEstrattore(url)) return null;
  try {
    final html = await _scarica(url);
    final params = _oggettoa(html, 'EXTRACTOR_PARAMS') ?? <String, dynamic>{};
    // Come getParams(): la query della pagina prevale sul JSON.
    params.addAll(Uri.parse(url).queryParameters);
    final indice = Uri.parse(url).pathSegments.indexOf('extractor');
    final chiave =
        indice >= 0 && indice + 1 < Uri.parse(url).pathSegments.length
        ? Uri.parse(url).pathSegments[indice + 1]
        : '';
    switch (chiave) {
      case 'css':
        return await _vixsrc(params);
      default:
        return null;
    }
  } on Object {
    return null;
  }
}

Future<String> _scarica(String url, {Map<String, String>? intestazioni}) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  try {
    final req = await client
        .openUrl('GET', Uri.parse(url))
        .timeout(const Duration(seconds: 15));
    req.headers.set('User-Agent', _agente);
    req.headers.set('Accept', '*/*');
    req.headers.set('Accept-Language', 'it-IT,it;q=0.9,en-US;q=0.8,en;q=0.7');
    req.headers.set('Accept-Encoding', 'identity');
    if (intestazioni != null) {
      intestazioni.forEach((k, v) => req.headers.set(k, v));
    }
    final res = await req.close().timeout(const Duration(seconds: 20));
    if (res.statusCode != 200) {
      throw FormatException('HTTP ${res.statusCode} per $url');
    }
    return await res
        .transform(utf8.decoder)
        .join()
        .timeout(const Duration(seconds: 20));
  } finally {
    client.close(force: true);
  }
}

/// Estrae l'oggetto JSON assegnato a [marca] (es. `window.EXTRACTOR_PARAMS
/// = {...}`), bilanciando le graffe e ignorando quelle dentro le stringhe.
Map<String, dynamic>? _oggettoa(String html, String marca) {
  final i = html.indexOf(marca);
  if (i < 0) return null;
  final inizio = html.indexOf('{', i + marca.length);
  if (inizio < 0) return null;
  var profondita = 0;
  var dentroStringa = false;
  var escape = false;
  for (var f = inizio; f < html.length; f++) {
    final c = html[f];
    if (dentroStringa) {
      if (escape) {
        escape = false;
      } else if (c == r'\') {
        escape = true;
      } else if (c == '"') {
        dentroStringa = false;
      }
      continue;
    }
    if (c == '"') {
      dentroStringa = true;
      continue;
    }
    if (c == '{') {
      profondita++;
    } else if (c == '}') {
      profondita--;
      if (profondita == 0) {
        return jsonDecode(html.substring(inizio, f + 1))
            as Map<String, dynamic>;
      }
    }
  }
  return null;
}

final _masterPlaylist = RegExp(
  r"""(?:window\.)?masterPlaylist\s*=\s*\{[\s\S]*?params\s*:\s*\{([\s\S]*?)\}\s*,\s*url\s*:\s*['"]([^'"]+)['"]""",
);
final _tokenSingolo = RegExp(
  r"""(?:'token'\s*:\s*'([^']+)'|"token"\s*:\s*"([^"]+)")""",
);
final _expiresSingolo = RegExp(
  r"""(?:'expires'\s*:\s*'([^']+)'|"expires"\s*:\s*"([^"]+)")""",
);
final _urlSingolo = RegExp(r"""(?:url\s*:\s*'([^']+)'|url\s*:\s*"([^"]+)")""");
final _canPlayFhd = RegExp(r'window\.canPlayFHD\s*=\s*(true|false)');

/// Estrattore `css`: StreamingCommunity/VixSrc. La catena è la stessa
/// dell'addon: API -> embed -> master playlist firmata.
Future<FlussoEstratto> _vixsrc(Map<String, dynamic> params) async {
  final tipo = params['type']?.toString() == 'series' ? 'series' : 'movie';
  final id = params['id']?.toString() ?? '';
  if (id.isEmpty) throw const FormatException('id mancante');
  final season = int.tryParse(params['season']?.toString() ?? '') ?? 0;
  final episode = int.tryParse(params['episode']?.toString() ?? '') ?? 0;

  final apiPath = tipo == 'series'
      ? '/api/tv/$id/$season/$episode?lang=it'
      : '/api/movie/$id?lang=it';
  final pageRef = tipo == 'series'
      ? 'https://vixsrc.to/tv/$id/$season/$episode'
      : 'https://vixsrc.to/movie/$id';

  final api = jsonDecode(
    await _scarica(
      'https://vixsrc.to$apiPath',
      intestazioni: {'Referer': pageRef, 'Origin': 'https://vixsrc.to'},
    ),
  );
  // L'API del provider putta `src` in cima all'oggetto (la vecchia forma
  // annidata sotto `data` è ancora accettata per backward compatibility).
  final apiMap = api as Map<String, dynamic>;
  final src =
      apiMap['src']?.toString() ??
      (apiMap['data'] as Map<String, dynamic>?)?['src']?.toString();
  if (src == null || src.isEmpty) {
    throw const FormatException('percorso embed mancante');
  }

  final embed = await _scarica(
    src.startsWith('http') ? src : 'https://vixsrc.to$src',
    intestazioni: const {
      'Referer': 'https://vixsrc.to/',
      'Origin': 'https://vixsrc.to',
    },
  );

  String? token;
  String? expires;
  String? urlV;
  var fhd = false;

  final mp = _masterPlaylist.firstMatch(embed);
  if (mp != null) {
    urlV = mp.group(2)!.replaceAll(r'\', '');
    final t = RegExp(r"""['"]token['"]\s*:\s*['"]([^'"]+)['"]""")
        .firstMatch(mp.group(1)!);
    final e = RegExp(r"""['"]expires['"]\s*:\s*['"]([^'"]+)['"]""")
        .firstMatch(mp.group(1)!);
    token = t?.group(1);
    expires = e?.group(1);
  }
  token ??= _tokenSingolo.firstMatch(embed)?.group(1);
  token ??= _tokenSingolo.firstMatch(embed)?.group(2);
  expires ??= _expiresSingolo.firstMatch(embed)?.group(1);
  expires ??= _expiresSingolo.firstMatch(embed)?.group(2);
  urlV ??= _urlSingolo.firstMatch(embed)?.group(1);
  urlV ??= _urlSingolo.firstMatch(embed)?.group(2);
  fhd = _canPlayFhd.firstMatch(embed)?.group(1) == 'true';

  if (urlV == null || token == null || expires == null) {
    throw const FormatException("playlist non trovata nell'embed");
  }

  final separatore = urlV.contains('?') ? '&' : '?';
  var playlist =
      '$urlV$separatore'
      'token=$token&expires=$expires';
  if (fhd) {
    playlist += '&h=1';
  }
  // Come nell'addon: il primo "?" diventa ".m3u8?" così il percorso resta
  // leggibile al player.
  playlist = playlist.replaceFirst('?', '.m3u8?');

  return FlussoEstratto(playlist, {
    'user-agent': _agente,
    'Referer': 'https://vixsrc.to/',
    'Origin': 'https://vixsrc.to',
    'Accept': '*/*',
  });
}
