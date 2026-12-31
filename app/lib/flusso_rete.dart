/// Quello che serve ad aprire uno stream di un addon senza far aspettare.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'estrattore.dart';
import 'src/rust/stremio.dart';
import 'torrent.dart';

/// Con più sottotitoli di così l'avvio diventa lento.
const _sottotitoliTollerati = 4;
const _lingueUtili = {'it', 'ita', 'en', 'eng'};

bool _web(String? indirizzo) {
  final u = indirizzo == null ? null : Uri.tryParse(indirizzo);
  return u != null &&
      (u.scheme == 'http' || u.scheme == 'https') &&
      u.host.isNotEmpty;
}

/// L'indirizzo da aprire per [s]. Le pagine estrattore si risolvono, con un
/// tetto di 25 secondi; gli stream diretti si usano subito. Null se non c'è
/// nulla che il player possa aprire. Di un torrent [torrent] dà il link locale;
/// i suoi errori sono testi da mostrare.
Future<FlussoEstratto?> risolviSorgente(
  SorgenteStream s, {
  Future<FlussoEstratto?> Function(String) estrai = risolviPagina,
  Future<String> Function(String magnet)? torrent,
}) async {
  if (eTorrent(s.url)) {
    return torrent == null ? null : FlussoEstratto(await torrent(s.url!), {});
  }
  for (final pagina in [s.url, s.externalUrl]) {
    if (!paginaEstrattore(pagina)) continue;
    try {
      final flusso = await estrai(pagina!).timeout(
        const Duration(seconds: 25),
      );
      // L'indirizzo viene da una pagina esterna: mai file locali o cartelle di
      // rete, a cui Windows manderebbe le credenziali.
      if (flusso != null && _web(flusso.indirizzo)) return flusso;
    } catch (e) {
      debugPrint('[ESTRATTORE] Non risolto: ${e.runtimeType}');
    }
  }
  final diretto = _web(s.url) ? s.url : s.externalUrl;
  if (!_web(diretto) || paginaEstrattore(diretto)) return null;
  // Solo il server: il resto dell'indirizzo può contenere chiavi e token.
  debugPrint('[ESTRATTORE] Risolvo: ${Uri.parse(diretto!).host}');
  return FlussoEstratto(diretto, s.intestazioni ?? const {});
}

/// Vero se [errore] di mpv riguarda proprio [aperto]. Un sottotitolo o un
/// segmento che manca dà lo stesso messaggio, ma il video parte.
bool aperturaFallita(String errore, String aperto) =>
    errore.trim() == 'Failed to open $aperto.' ||
    errore.startsWith('Failed to recognize file format');

/// Toglie da un manifesto HLS i sottotitoli nelle lingue che non servono.
/// FFmpeg legge tutte le playlist elencate prima del primo fotogramma: con
/// trenta lingue passa mezzo minuto. Null se non c'è nulla da togliere.
String? alleggerisciManifesto(String testo, Uri base) {
  final righe = const LineSplitter().convert(testo);
  if (righe.isEmpty ||
      !righe.first.startsWith('#EXTM3U') ||
      !testo.contains('#EXT-X-STREAM-INF')) {
    return null;
  }
  bool sottotitolo(String r) =>
      r.startsWith('#EXT-X-MEDIA:') && r.contains('TYPE=SUBTITLES');
  if (righe.where(sottotitolo).length <= _sottotitoliTollerati) return null;

  bool utile(String r) {
    final lingua = RegExp('LANGUAGE="([^"]*)"').firstMatch(r)?[1];
    return _lingueUtili.contains(lingua?.toLowerCase().split('-').first);
  }

  // I file li vieta già MotoreVideo. Qui in più non si riscrive ciò che non si
  // capisce del tutto: caratteri di controllo, URI senza virgolette o non web.
  if (RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f]').hasMatch(testo) ||
      righe.any(
        (r) =>
            r.startsWith('#') &&
            RegExp(r'URI\s*=').allMatches(r).length !=
                RegExp('URI="[^"]*"').allMatches(r).length,
      )) {
    return null;
  }
  final indirizzi = [
    for (final r in righe)
      if (r.startsWith('#'))
        for (final m in RegExp('URI="([^"]*)"').allMatches(r)) m[1]!
      else if (r.trim().isNotEmpty)
        r.trim(),
  ];
  for (final i in indirizzi) {
    final u = Uri.tryParse(i);
    if (u == null || !_web('${base.resolveUri(u)}')) return null;
  }

  final tenuti = righe.where((r) => sottotitolo(r) && utile(r)).length;
  return [
    for (final r in righe)
      if (!sottotitolo(r) || utile(r))
        if (r.startsWith('#'))
          (tenuti == 0 ? r.replaceAll(RegExp(',SUBTITLES="[^"]*"'), '') : r)
              .replaceAllMapped(
                RegExp('URI="([^"]*)"'),
                (m) => 'URI="${base.resolve(m[1]!)}"',
              )
        else if (r.trim().isEmpty)
          r
        else
          '${base.resolve(r.trim())}',
  ].join('\n');
}

/// Il manifesto di [url] alleggerito, in un file temporaneo da eliminare con
/// la sua cartella. Null, e quindi si apre [url], se non serve o non riesce.
Future<File?> manifestoLeggero(
  String url,
  Map<String, String>? intestazioni, {
  Duration tetto = const Duration(seconds: 5),
}) async {
  if (!_web(url) || !Uri.parse(url).path.toLowerCase().endsWith('.m3u8')) {
    return null;
  }
  try {
    final testo = await _richiesta(url, intestazioni, tetto, (r) async {
      if (r.statusCode != HttpStatus.ok) return null;
      final byte = <int>[];
      await for (final pezzo in r) {
        byte.addAll(pezzo);
        // Un manifesto è piccolo: questo è altro.
        if (byte.length > 1 << 20) return null;
      }
      var base = Uri.parse(url);
      for (final salto in r.redirects) {
        base = base.resolveUri(salto.location);
      }
      return alleggerisciManifesto(
        utf8.decode(byte, allowMalformed: true),
        base,
      );
    });
    if (testo == null) return null;
    final cartella = await Directory.systemTemp.createTemp('studio-hls');
    return await File('${cartella.path}${Platform.pathSeparator}video.m3u8')
        .writeAsString(testo);
  } catch (_) {
    return null;
  }
}

const serverMuto = 'Il server non risponde.';

/// Falso se il server di [url] tace; un errore HTTP è comunque una risposta.
Future<bool> serverRisponde(
  String url,
  Map<String, String>? intestazioni, {
  Duration tetto = const Duration(seconds: 3),
}) async {
  try {
    return await _richiesta(url, intestazioni, tetto, (_) async => true);
  } catch (_) {
    return false;
  }
}

/// Perché [url] non si apre, in parole semplici. Fa una sola richiesta.
Future<String> motivoDelFallimento(
  String url,
  Map<String, String>? intestazioni, {
  Duration tetto = const Duration(seconds: 3),
}) async {
  if (!_web(url)) return 'Il video non si apre.';
  try {
    final codice = await _richiesta(
      url,
      intestazioni,
      tetto,
      (r) async => r.statusCode,
    );
    return switch (codice) {
      410 => "Link scaduto: l'addon ha fornito un indirizzo non più valido.",
      401 || 403 => 'Il server ha rifiutato la richiesta.',
      404 => 'Video non trovato sul server.',
      >= 400 => 'Il server ha risposto con un errore ($codice).',
      _ => 'Il video non si apre.',
    };
  } catch (_) {
    return serverMuto;
  }
}

Future<T> _richiesta<T>(
  String url,
  Map<String, String>? intestazioni,
  Duration tetto,
  Future<T> Function(HttpClientResponse) leggi,
) async {
  final http = HttpClient()..connectionTimeout = tetto;
  try {
    return await () async {
      final richiesta = await http.getUrl(Uri.parse(url));
      intestazioni?.forEach(richiesta.headers.set);
      return leggi(await richiesta.close());
    }().timeout(tetto);
  } finally {
    http.close(force: true);
  }
}

/// Vero se il video è arrivato in fondo. Quando un server smette di mandare i
/// pezzi, mpv dichiara la fine anche a metà: non è un film visto.
bool arrivatoInFondo(Duration posizione, Duration durata) =>
    durata > Duration.zero &&
    (durata - posizione <= const Duration(seconds: 10) ||
        posizione.inMilliseconds >= durata.inMilliseconds * 0.97);
