/// Quello che serve ad aprire uno stream di un addon senza far aspettare.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:studio_comune/flusso.dart';

import 'src/rust/stremio.dart';

export 'package:studio_comune/flusso.dart'
    show
        arrivatoInFondo,
        motivoDelFallimento,
        risolviSorgente,
        serverMuto,
        serverRisponde;

/// La sorgente da provare da soli se quella aperta non va. Mai un torrent:
/// comporta inviare dati ad altri, e lo decide chi guarda.
SorgenteStream? prossimaDaSola(List<SorgenteStream> alternative) =>
    alternative.where((s) => !eTorrent(s.url)).firstOrNull;

/// Con più sottotitoli di così l'avvio diventa lento.
const _sottotitoliTollerati = 4;
const _lingueUtili = {'it', 'ita', 'en', 'eng'};

/// Vero se [errore] di mpv riguarda proprio [aperto]. Un sottotitolo o un
/// segmento che manca dà lo stesso messaggio, ma il video parte.
bool aperturaFallita(String errore, String aperto) =>
    errore.trim() == 'Failed to open $aperto.' ||
    errore.startsWith('Failed to recognize file format');

/// Riconosce uno stream a cui mancano dei pezzi. Per mpv non è un errore: dopo
/// qualche tentativo salta avanti. Gli avvisi di FFmpeg lo direbbero, ma
/// arrivano a un solo motore alla volta: si contano i tentativi falliti.
class PezziMancanti {
  final _falliti = <String, int>{};

  /// Vero quando [errore] di mpv conferma che i pezzi persi sono almeno due.
  bool conta(String errore) {
    if (!errore.startsWith('Failed to open http')) return false;
    final volte = _falliti.update(errore, (n) => n + 1, ifAbsent: () => 1);
    return volte == 3 && _falliti.values.where((n) => n >= 3).length >= 2;
  }
}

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
    if (u == null || !eWeb('${base.resolveUri(u)}')) return null;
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
  if (!eWeb(url) || !Uri.parse(url).path.toLowerCase().endsWith('.m3u8')) {
    return null;
  }
  try {
    final testo = await richiestaBreve(url, intestazioni, tetto, (r) async {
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
