/// Dall'offerta di un addon all'indirizzo da dare al player.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'estrattore.dart';
import 'src/rust/stremio.dart';

/// Vero se [indirizzo] è un torrent da dare al motore, non al player.
bool eTorrent(String? indirizzo) => indirizzo?.startsWith('magnet:?') ?? false;

bool eWeb(String? indirizzo) {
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
      if (flusso != null && eWeb(flusso.indirizzo)) return flusso;
    } catch (e) {
      debugPrint('[ESTRATTORE] Non risolto: ${e.runtimeType}');
    }
  }
  final diretto = eWeb(s.url) ? s.url : s.externalUrl;
  if (!eWeb(diretto) || paginaEstrattore(diretto)) return null;
  // Solo il server: il resto dell'indirizzo può contenere chiavi e token.
  debugPrint('[ESTRATTORE] Risolvo: ${Uri.parse(diretto!).host}');
  return FlussoEstratto(diretto, s.intestazioni ?? const {});
}

const serverMuto = 'Il server non risponde.';

/// Falso se il server di [url] tace; un errore HTTP è comunque una risposta.
Future<bool> serverRisponde(
  String url,
  Map<String, String>? intestazioni, {
  Duration tetto = const Duration(seconds: 3),
}) async {
  try {
    return await richiestaBreve(url, intestazioni, tetto, (_) async => true);
  } catch (_) {
    return false;
  }
}

/// Perché [url] non si apre, in parole semplici. Fa una sola richiesta.
/// [nelVideo] è l'errore HTTP visto dal player, se lo dice: con [url] che
/// risponde bene significa che mancano i pezzi del video.
Future<String> motivoDelFallimento(
  String url,
  Map<String, String>? intestazioni, {
  Duration tetto = const Duration(seconds: 3),
  int? nelVideo,
}) async {
  if (!eWeb(url)) return 'Il video non si apre.';
  try {
    final codice = await richiestaBreve(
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
      _ when (nelVideo ?? 0) >= 400 =>
        'Il video è danneggiato: sul server mancano dei pezzi ($nelVideo).',
      _ => 'Il video non si apre.',
    };
  } catch (_) {
    return serverMuto;
  }
}

Future<T> richiestaBreve<T>(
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
