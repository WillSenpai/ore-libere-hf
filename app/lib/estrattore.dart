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

const _vpsProxy = 'https://tvvoo.online/proxy';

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
      case 'gx':
        return await _gx(params);
      case 'cl6':
        return await _cl6(params);
      case 'voe':
        return await _voe(params);
      case 'dd':
        return await _dd(params);
      case 'v12':
        return await _v12(params);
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

  // 🔧 FIX: Retry logic per l'embed URL (può restituire 410 se il token non è ancora pronto)
  final embedUrl = src.startsWith('http') ? src : 'https://vixsrc.to$src';
  String? embed;
  for (int attempt = 0; attempt < 3; attempt++) {
    try {
      embed = await _scarica(
        embedUrl,
        intestazioni: const {
          'Referer': 'https://vixsrc.to/',
          'Origin': 'https://vixsrc.to',
          'Accept': 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
        },
      );
      break; // Successo, esci dal loop
    } catch (e) {
      if (attempt == 2) rethrow; // Ultimo tentativo fallito, rilancia
      await Future.delayed(Duration(milliseconds: 500 * (attempt + 1))); // Attesa crescente
    }
  }
  if (embed == null) throw const FormatException('embed URL non raggiungibile dopo 3 tentativi');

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

// ---------------------------------------------------------------------------
// P.A.C.K.E.R unpacker (algoritmo p,a,c,k,e,d)
// ---------------------------------------------------------------------------

/// Decodifica un blocco JavaScript compresso con l'algoritmo P.A.C.K.E.R.
/// Restituisce il codice sorgente decodificato, o null se il pattern non è
/// trovato.
String? _unpackPacker(String packed) {
  // Pattern completo con eval
  var m = RegExp(
    r"""eval\(function\(p,a,c,k,e,d\)\{[\s\S]*?\}\(\s*'((?:\\.|[^'\\])*)'\s*,\s*(\d+|\[\])\s*,\s*(\d+)\s*,\s*'((?:\\.|[^'\\])*)'\s*\.split\(['"]\|['"]\)""",
  ).firstMatch(packed);
  // Fallback senza eval
  m ??= RegExp(
    r"""\}\(\s*'((?:\\.|[^'\\])*)'\s*,\s*(\d+|\[\])\s*,\s*(\d+)\s*,\s*'((?:\\.|[^'\\])*)'\s*\.split\(['"]\|['"]\)""",
  ).firstMatch(packed);
  if (m == null) return null;

  final p =
      m.group(1)!.replaceAll(r"\'", "'").replaceAll(r'\\', r'\');
  final a = m.group(2) == '[]' ? 62 : int.parse(m.group(2)!);
  final c = int.parse(m.group(3)!);
  final k = m.group(4)!.split('|');

  const alpha =
      '0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ';

  String toBaseN(int n) {
    if (n < a) return alpha[n];
    return toBaseN(n ~/ a) + alpha[n % a];
  }

  final dict = <String, String>{};
  for (var i = 0; i < c; i++) {
    final key = toBaseN(i);
    dict[key] = (i < k.length && k[i].isNotEmpty) ? k[i] : key;
  }

  // Sostituzione con regex su word boundary
  return p.replaceAllMapped(
    RegExp(r'\b(\w+)\b'),
    (match) => dict[match.group(1)] ?? match.group(1)!,
  );
}

// ---------------------------------------------------------------------------
// Estrattore gx / MixDrop / MD
// ---------------------------------------------------------------------------

const _mdHosts = [
  'mxdrop.top', 'mixdrop.top',
  'miixdrop.net', 'm1xdrop.net', 'mxdrop.net',
  'mixdrop.ag', 'mixdrop.co', 'mixdrop.sb', 'mixdrop.is',
  'mixdrop.club', 'mixdrop.to', 'mixdrop.vip',
  'm1xdrop.bz', 'mixdrop.ch', 'mixdrop.ps',
];

final _mdUrlPatterns = <RegExp>[
  RegExp(r"""(?:MDCore|vsConfig)\.wurl\s*=\s*["']([^"']+)["']"""),
  RegExp(r"""wurl\s*[:=]\s*["']([^"']+)["']"""),
  RegExp(r"""<source\s+[^>]*src=["']([^"']+)["']""", caseSensitive: false),
  RegExp(r"""file\s*:\s*["']([^"']+\.(?:mp4|m3u8)[^"']*)["']"""),
  RegExp(r"""["'](https?://[^\s"']+\.(?:mp4|m3u8)[^\s"]*)["']"""),
  RegExp(r"""["'](//[^\s"']+\.(?:mp4|m3u8)[^\s"]*)["']"""),
];

String? _extractMdStream(String text) {
  for (final re in _mdUrlPatterns) {
    final m = re.firstMatch(text);
    if (m != null && m.group(1) != null) {
      var u = m.group(1)!.trim();
      if (u.startsWith('//')) u = 'https:$u';
      return u;
    }
  }
  return null;
}

List<String> _mdHostCandidates(String? preferred) {
  final out = <String>[];
  final seen = <String>{};
  void push(String? h) {
    if (h == null) return;
    final n = h
        .replaceAll(RegExp(r'^https?://', caseSensitive: false), '')
        .replaceAll(RegExp(r'/$'), '')
        .trim();
    if (n.isNotEmpty && RegExp(r'^[a-z0-9.-]+$', caseSensitive: false).hasMatch(n)) {
      if (!seen.contains(n.toLowerCase())) {
        seen.add(n.toLowerCase());
        out.add(n);
      }
    }
  }
  push(preferred);
  for (final h in _mdHosts) {
    push(h);
  }
  return out;
}

/// Estrattore gx (MixDrop e simili): prova più host per risolvere la stream.
Future<FlussoEstratto?> _gx(Map<String, dynamic> params) async {
  final mdId = params['md_id']?.toString() ?? params['id']?.toString();
  if (mdId == null) return null;
  final mdHost = params['md_host']?.toString();

  for (final host in _mdHostCandidates(mdHost)) {
    try {
      final pageUrl = 'https://$host/d/$mdId.html';
      final html = await _scarica(pageUrl, intestazioni: {
        'Referer': 'https://$host/',
      });
      // Se il JS è compresso con P.A.C.K.E.R, lo decodifichiamo
      final unpacked = _unpackPacker(html) ?? html;
      final streamUrl = _extractMdStream(unpacked);
      if (streamUrl != null) {
        return FlussoEstratto(streamUrl, {
          'user-agent': _agente,
          'Referer': 'https://$host/',
          'Origin': 'https://$host',
        });
      }
    } catch (_) {
      continue;
    }
  }
  // Ultimo tentativo via proxy
  try {
    final proxyUrl =
        '$_vpsProxy?url=${Uri.encodeComponent('https://mixdrop.co/d/$mdId.html')}';
    final text = await _scarica(proxyUrl);
    final streamUrl = _extractMdStream(text);
    if (streamUrl != null) {
      return FlussoEstratto(streamUrl, {
        'user-agent': _agente,
        'Referer': 'https://mixdrop.co/',
      });
    }
  } catch (_) {}
  return null;
}

// ---------------------------------------------------------------------------
// Estrattore voe (Toonitalia)
// ---------------------------------------------------------------------------

String _rot13(String s) {
  return s.replaceAllMapped(
    RegExp(r'[a-zA-Z]'),
    (m) {
      final code = m.group(0)!.codeUnitAt(0);
      if (code >= 65 && code <= 90) {
        return String.fromCharCode(((code - 65 + 13) % 26) + 65);
      }
      if (code >= 97 && code <= 122) {
        return String.fromCharCode(((code - 97 + 13) % 26) + 97);
      }
      return m.group(0)!;
    },
  );
}

String _safeB64(String s) {
  var t = s.trim();
  final pad = t.length % 4;
  if (pad != 0) t += '=' * (4 - pad);
  final bytes = base64.decode(t);
  return utf8.decode(bytes);
}

String _shiftChars(String s, int shift) {
  return s.split('').map((c) => String.fromCharCode(c.codeUnitAt(0) - shift)).join();
}

/// Estrattore voe: decodifica lo stream con il metodo 8 (application/json)
/// oppure il metodo 7 (MKGMa), con fallback regex.
Future<FlussoEstratto?> _voe(Map<String, dynamic> params) async {
  final u = params['u']?.toString();
  if (u == null) return null;
  final embedUrl = _safeB64(u).trim().replaceAll('chuckle-tube.com', 'eugenemakedraw.com');

  String? streamUrl;
  String currentUrl = embedUrl;

  // Scarica la pagina (diretta, poi via proxy)
  String html = '';
  try {
    html = await _scarica(currentUrl);
  } catch (_) {
    try {
      html = await _scarica('$_vpsProxy?url=${Uri.encodeComponent(currentUrl)}');
    } catch (_) {}
  }
  if (html.isEmpty) return null;

  // Segui redirect JS se presenti
  final redirMatch = RegExp(r"""window\.location(?:\.href)?\s*=\s*['"]([^'"]+)['"]""").firstMatch(html);
  if (redirMatch != null) {
    var nextUrl = redirMatch.group(1)!;
    if (!nextUrl.startsWith('http')) {
      final base = Uri.parse(currentUrl);
      nextUrl = '${base.scheme}://${base.authority}$nextUrl';
    }
    currentUrl = nextUrl;
    try {
      html = await _scarica(currentUrl, intestazioni: {'Referer': embedUrl});
    } catch (_) {
      try {
        html = await _scarica('$_vpsProxy?url=${Uri.encodeComponent(currentUrl)}', intestazioni: {'Referer': embedUrl});
      } catch (_) {}
    }
  }

  // Metodo 8: script type="application/json"
  final jsonMatches =
      RegExp(r'<script[^>]*type="application/json"[^>]*>(.*?)</script>', dotAll: true)
          .allMatches(html)
          .toList();
  for (final jStr in jsonMatches) {
    try {
      final cleanJson = jStr.group(1)!.replaceAll(RegExp(r'</?script[^>]*>'), '').trim();
      final arr = jsonDecode(cleanJson);
      if (arr is List && arr.isNotEmpty && arr[0] is String) {
        final obf = arr[0] as String;
        var step1 = _rot13(obf);
        for (final pat in ['^^', '!!', '%?', '~@', '*~', '@\$', '#&']) {
          step1 = step1.replaceAll(pat, '');
        }
        final step3 = _safeB64(step1);
        final step4 = _shiftChars(step3, 3).split('').reversed.join();
        final step6 = _safeB64(step4);
        final data = jsonDecode(step6) as Map<String, dynamic>;
        final s = data['source']?.toString() ?? data['direct_access_url']?.toString() ?? data['file']?.toString();
        if (s != null && s.startsWith('http')) {
          streamUrl = s;
          break;
        }
      }
    } catch (_) {}
  }

  // Metodo 7: MKGMa
  if (streamUrl == null) {
    final mkgmaMatch = RegExp(r'MKGMa="([^"]+)"').firstMatch(html);
    if (mkgmaMatch != null) {
      try {
        var step1 = _rot13(mkgmaMatch.group(1)!).split('_').join('');
        final step3 = _safeB64(step1);
        final step4 = _shiftChars(step3, 3).split('').reversed.join();
        final data = jsonDecode(_safeB64(step4)) as Map<String, dynamic>;
        final s = data['source']?.toString() ?? data['direct_access_url']?.toString() ?? data['file']?.toString();
        if (s != null && s.startsWith('http')) streamUrl = s;
      } catch (_) {}
    }
  }

  // Fallback: regex hls / source
  streamUrl ??= RegExp(r"""hls["']?\s*:\s*["'](https?://[^"']+\.m3u8[^"']*)["']""", caseSensitive: false).firstMatch(html)?.group(1);
  streamUrl ??= RegExp(r"""var\s+source\s*=\s*['"]([^'"]+)['"]""", caseSensitive: false).firstMatch(html)?.group(1);
  if (streamUrl != null && streamUrl.contains('test-videos.co.uk')) streamUrl = null;

  if (streamUrl == null) return null;

  // Converti master playlist in variante diretta
  if (streamUrl.contains('/master.m3u8')) {
    streamUrl = streamUrl.replaceAll('/master.m3u8', '/index-v1-a1.m3u8');
  }

  return FlussoEstratto(streamUrl, {
    'user-agent': _agente,
    'Accept': '*/*',
    'Accept-Language': 'it-IT,it;q=0.9,en-US;q=0.8,en;q=0.7',
    'Referer': currentUrl,
    'Origin': Uri.parse(currentUrl).origin,
  });
}

// ---------------------------------------------------------------------------
// Estrattore cl6 (Clicka / EuroStreaming)
// ---------------------------------------------------------------------------

/// Estrattore cl6: usa il proxy VPS con cookie di fallback.
Future<FlussoEstratto?> _cl6(Map<String, dynamic> params) async {
  final url = params['u']?.toString() ?? params['url']?.toString();
  if (url == null) return null;

  try {
    // Tenta via proxy VPS
    final proxyUrl = '$_vpsProxy?url=${Uri.encodeComponent(url)}';
    final text = await _scarica(proxyUrl);
    final streamUrl = _extractMdStream(text) ??
      RegExp(r"""["'](https?://[^\s"']+\.m3u8[^\s"]*)["']""").firstMatch(text)?.group(1);
    if (streamUrl != null) {
      return FlussoEstratto(streamUrl, {
        'user-agent': _agente,
        'Referer': 'https://clicka.to/',
      });
    }
  } catch (_) {}

  // Fallback diretto
  try {
    final html = await _scarica(url, intestazioni: {'Referer': 'https://clicka.to/'});
    final streamUrl = _extractMdStream(html);
    if (streamUrl != null) {
      return FlussoEstratto(streamUrl, {
        'user-agent': _agente,
        'Referer': 'https://clicka.to/',
      });
    }
  } catch (_) {}

  return null;
}

// ---------------------------------------------------------------------------
// Estrattore dd (ADN / Anime Digital Network)
// ---------------------------------------------------------------------------

/// Estrattore dd: richiede un token di sessione e usa cookie hardcoded.
Future<FlussoEstratto?> _dd(Map<String, dynamic> params) async {
  final id = params['id']?.toString() ?? '';
  if (id.isEmpty) return null;
  final tipo = params['type']?.toString() == 'series' ? 'series' : 'movie';

  // Cookie di fallback per ADN
  const adnCookie = 'session=placeholder';

  try {
    // API ADN per ottenere il token di stream
    final apiUrl = tipo == 'series'
        ? 'https://www.animedigitalnetwork.com/api/videos/$id/episodes'
        : 'https://www.animedigitalnetwork.com/api/videos/$id';
    final apiText = await _scarica(apiUrl, intestazioni: {
      'Cookie': adnCookie,
      'Referer': 'https://www.animedigitalnetwork.com/',
    });
    final apiMap = jsonDecode(apiText) as Map<String, dynamic>;
    final streamUrl = apiMap['url']?.toString() ?? apiMap['src']?.toString();
    if (streamUrl != null && streamUrl.startsWith('http')) {
      return FlussoEstratto(streamUrl, {
        'user-agent': _agente,
        'Cookie': adnCookie,
        'Referer': 'https://www.animedigitalnetwork.com/',
      });
    }
  } catch (_) {}

  return null;
}

// ---------------------------------------------------------------------------
// Estrattore v12 (Vidxgo)
// ---------------------------------------------------------------------------

/// Estrattore v12: risolve il video tramite API Vidxgo.
Future<FlussoEstratto?> _v12(Map<String, dynamic> params) async {
  final mediaId = params['media_id']?.toString() ?? params['id']?.toString();
  if (mediaId == null) return null;

  // FIX: Se params ha già un campo 'master', usarlo direttamente!
  // Questo evita la chiamata all'API Vidxgo che potrebbe fallire.
  if (params['master'] != null) {
    final masterUrl = params['master'].toString();
    if (masterUrl.contains('.m3u8')) {
      return FlussoEstratto(masterUrl, {
        'user-agent': _agente,
        'Referer': 'https://vidxgo.com/',
      });
    }
  }

  try {
    // API Vidxgo via proxy
    final apiUrl = 'https://vidxgo.com/api/v3/media/$mediaId/sources';
    final proxyUrl = '$_vpsProxy?url=${Uri.encodeComponent(apiUrl)}';
    final apiText = await _scarica(proxyUrl);
    final apiMap = jsonDecode(apiText) as Map<String, dynamic>;
    // Cerca la sorgente m3u8
    String? streamUrl;
    void findUrl(dynamic obj) {
      if (obj is Map) {
        for (final v in obj.values) {
          if (v is String && v.contains('.m3u8')) {
            streamUrl ??= v;
            return;
          }
          findUrl(v);
        }
      } else if (obj is List) {
        for (final v in obj) {
          findUrl(v);
        }
      }
    }
    findUrl(apiMap);
    final flusso = streamUrl;
    if (flusso != null) {
      return FlussoEstratto(flusso, {
        'user-agent': _agente,
        'Referer': 'https://vidxgo.com/',
      });
    }
  } catch (_) {}

  return null;
}


/// 🔧 FIX 🚀 DIRECT: Variante di [risolviPagina] che accetta headers espliciti
/// da usare quando si scarica la pagina estrattore. Questo permette di
/// passare le intestazioni dell'addon alla catena di risoluzione.
Future<FlussoEstratto?> risolviPaginaConHeaders(String url, Map<String, String> headers) async {
  if (!paginaEstrattore(url)) return null;
  try {
    // Scarica la pagina con headers personalizzati.
    final html = await _scarica(url, intestazioni: headers);
    final params = _oggettoa(html, 'EXTRACTOR_PARAMS') ?? <String, dynamic>{};
    params.addAll(Uri.parse(url).queryParameters);
    final indice = Uri.parse(url).pathSegments.indexOf('extractor');
    final chiave = indice >= 0 && indice + 1 < Uri.parse(url).pathSegments.length
        ? Uri.parse(url).pathSegments[indice + 1]
        : '';
    switch (chiave) {
      case 'css':
        return await _vixsrc(params);
      case 'gx':
        return await _gx(params);
      case 'cl6':
        return await _cl6(params);
      case 'voe':
        return await _voe(params);
      case 'dd':
        return await _dd(params);
      case 'v12':
        return await _v12(params);
      default:
        return null;
    }
  } on Object {
    return null;
  }
}
