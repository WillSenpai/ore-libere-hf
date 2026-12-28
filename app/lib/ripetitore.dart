/// Passa alla TV un file o un canale: le TV non sanno mandare le intestazioni
/// che alcuni server chiedono, e non passano dalla VPN.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import 'controllo.dart';
import 'conversione.dart';
import 'src/rust/tv.dart';

typedef Via = ({bool vpn, String? proxy});
typedef Sorgente = ({String indirizzo, String tipo, bool fmp4});

class FormatoNonAdatto implements Exception {
  const FormatoNonAdatto(this.motivo);
  final String motivo;
  @override
  String toString() => motivo;
}

const _tipi = {
  'mp4': 'video/mp4',
  'm4v': 'video/mp4',
  'mov': 'video/mp4',
  'webm': 'video/webm',
  'mkv': 'video/x-matroska',
  'ts': 'video/mp2t',
  'm2ts': 'video/mp2t',
};

const _tipoHls = 'application/x-mpegurl';
const _tipoDash = 'application/dash+xml';
const _limite = 4 << 20;

String _cifra(String testo) =>
    base64Url.encode(utf8.encode(testo)).replaceAll('=', '');
String _decifra(String testo) =>
    utf8.decode(base64Url.decode(base64Url.normalize(testo)));

class Ripetitore {
  Ripetitore._(this._server, this._solo) {
    _server.listen(
      (r) => unawaited(_servi(r)),
      onError: (Object e) => debugPrint('Ripetitore: ${e.runtimeType}'),
    );
  }

  /// Ascolta su [locale] e risponde soltanto a [solo], la TV.
  static Future<Ripetitore> apri(
    InternetAddress locale,
    InternetAddress solo,
  ) async => Ripetitore._(await HttpServer.bind(locale, 0), solo);

  final HttpServer _server;
  final InternetAddress _solo;
  final String _chiave = _cifra(
    String.fromCharCodes(
      List.generate(18, (_) => Random.secure().nextInt(128)),
    ),
  );

  /// Non esce mai dal PC: firma gli indirizzi che la TV può chiedere.
  final _segreto = Hmac(
    sha256,
    List.generate(32, (_) => Random.secure().nextInt(256)),
  );

  String _firma(String tipo, String cifrato) =>
      '${_segreto.convert(utf8.encode('$tipo/$cifrato'))}';

  String _firmato(String tipo, String indirizzo) {
    final cifrato = _cifra(indirizzo);
    return '$_base/$tipo/$cifrato.${_firma(tipo, cifrato)}';
  }

  /// L'indirizzo, o nullo se non l'ha creato questo ripetitore: la TV non può
  /// far chiedere al PC altro.
  String? _verificato(String tipo, String parte) {
    final (cifrato, firma) = switch (parte.split('.')) {
      [final c, final f] => (c, f),
      _ => ('', ''),
    };
    return firma == _firma(tipo, cifrato) ? _decifra(cifrato) : null;
  }

  File? _file;
  Canale? _canale;
  Map<String, String>? _intestazioni;

  /// Si riporta uno stream di rete, anche se non chiede intestazioni.
  bool _remoto = false;
  Via Function()? _via;
  final _client = <String?, HttpClient>{};

  /// La TV è riuscita a raggiungere il PC.
  bool raggiunto = false;

  String get _base =>
      'http://${_server.address.address}:${_server.port}/$_chiave';

  Sorgente file(String percorso) {
    final file = File(percorso);
    final estensione = percorso.split('.').last.toLowerCase();
    final tipo = _tipi[estensione];
    if (tipo == null) {
      throw FormatoNonAdatto('La TV non legge i file .$estensione.');
    }
    if (!file.existsSync()) {
      throw const FormatoNonAdatto('Il file non si trova più.');
    }
    _file = file;
    return (indirizzo: '$_base/f/video.$estensione', tipo: tipo, fmp4: false);
  }

  Conversione? _conversione;
  int _conversioni = 0;

  /// Le conversioni sostituite che stanno ancora chiudendo.
  Future<void> _smesse = Future.value();

  /// Il video adattato allo schermo, al posto di quello di prima.
  Sorgente converti(Conversione c) {
    smetti();
    _conversione = c;
    // Un indirizzo nuovo ogni volta: la TV può ricordare i pezzi vecchi.
    return (
      indirizzo: '$_base/c/${++_conversioni}/video.m3u8',
      tipo: _tipoHls,
      fmp4: true,
    );
  }

  /// La TV è tornata al video originale.
  void smetti() {
    final c = _conversione;
    _conversione = null;
    if (c != null) _smesse = Future.wait([_smesse, c.chiudi()]);
  }

  /// Uno stream di rete (per esempio quello di un addon): la TV lo chiede al
  /// PC, che lo riporta con le intestazioni che il server pretende.
  Future<Sorgente> remoto(
    String url, {
    Map<String, String>? intestazioni,
  }) async {
    _via = () => (vpn: false, proxy: null);
    _intestazioni = intestazioni;
    _remoto = true;
    var tipo = 'video/mp4';
    var fmp4 = false;
    try {
      final origine = await _chiedi(Uri.parse(url))
          .timeout(const Duration(seconds: 15));
      final pezzi = StreamIterator(origine);
      try {
        final dati = await _inizio(pezzi);
        final testo = origine.statusCode == HttpStatus.ok
            ? await _testo(pezzi, dati)
            : null;
        if (testo != null) {
          tipo = testo.contains('<MPD') ? _tipoDash : _tipoHls;
          fmp4 = testo.contains('#EXT-X-MAP');
        } else {
          final estensione = Uri.parse(
            url,
          ).pathSegments.lastOrNull?.split('.').last.toLowerCase();
          tipo = _tipi[estensione] ?? tipo;
        }
      } finally {
        _lascia(pezzi);
      }
    } on Exception {
      // Anche senza sonda la TV riceve lo stream: il tipo è solo un indizio.
    }
    return (indirizzo: _firmato('u', url), tipo: tipo, fmp4: fmp4);
  }

  /// Legge l'inizio del canale per sapere che formato usa.
  Future<Sorgente> canale(Canale canale, Via Function() via) async {
    _canale = canale;
    _via = via;
    final origine = Uri.parse(indirizzoEffettivo(canale.indirizzo));
    const muto = FormatoNonAdatto('Il canale non risponde.');
    try {
      var (testo, fine) = await _playlist(origine);
      if (testo == null) {
        throw const FormatoNonAdatto(
          'Questo canale usa un formato che la TV non legge.',
        );
      }
      if (testo.contains('<MPD')) {
        final cartella = '${fine.resolve('.')}';
        return (
          indirizzo:
              '${_firmato('d', cartella)}/'
              '${'$fine'.substring(cartella.length)}',
          tipo: _tipoDash,
          fmp4: false,
        );
      }
      // I segmenti sono descritti nella playlist più interna.
      if (!testo.contains('#EXTINF')) {
        final righe = const LineSplitter()
            .convert(testo)
            .map((r) => r.trim())
            .where((r) => r.isNotEmpty && !r.startsWith('#'));
        if (righe.isEmpty) throw muto;
        testo = (await _playlist(fine.resolve(righe.first))).$1 ?? '';
      }
      return (
        indirizzo: _hls(origine, 'canale.m3u8'),
        tipo: _tipoHls,
        fmp4: testo.contains('#EXT-X-MAP'),
      );
    } on FormatoNonAdatto {
      rethrow;
    } on Exception {
      throw muto;
    }
  }

  /// Il testo di una playlist, o nullo se è altro, e il suo vero indirizzo.
  Future<(String?, Uri)> _playlist(Uri indirizzo) async {
    final r = await _chiedi(indirizzo).timeout(const Duration(seconds: 15));
    if (r.statusCode != HttpStatus.ok) {
      unawaited(r.drain<void>().catchError((_) {}));
      throw HttpException('Risposta ${r.statusCode}');
    }
    final pezzi = StreamIterator(r);
    try {
      return (await _testo(pezzi, await _inizio(pezzi)), _fine(indirizzo, r));
    } finally {
      _lascia(pezzi);
    }
  }

  Future<HttpClientResponse> _chiedi(
    Uri indirizzo, {
    String? intervallo,
  }) async {
    final (:vpn, :proxy) = _via!();
    // Mai in diretta di nascosto.
    if (vpn && proxy == null) {
      throw const FormatoNonAdatto('La VPN non è collegata.');
    }
    final canale = _canale;
    final http = _client[proxy] ??= clientHttp(proxy: proxy)
      ..userAgent = canale?.agente ?? agentePredefinito;
    final richiesta = await http.getUrl(indirizzo);
    // Il proxy della VPN serve un solo server per connessione.
    if (proxy != null) richiesta.persistentConnection = false;
    if (canale?.provenienza case final p?) {
      richiesta.headers.set(HttpHeaders.refererHeader, p);
    }
    if (_intestazioni case final h?) {
      for (final voce in h.entries) {
        richiesta.headers.set(voce.key, voce.value);
      }
    }
    if (intervallo != null) {
      richiesta.headers.set(HttpHeaders.rangeHeader, intervallo);
    }
    return richiesta.close();
  }

  /// Smette di leggere: se la connessione è già caduta non importa più.
  static void _lascia(StreamIterator<List<int>> pezzi) =>
      unawaited(pezzi.cancel().then((_) {}, onError: (_) {}));

  static Uri _fine(Uri indirizzo, HttpClientResponse r) =>
      r.redirects.fold(indirizzo, (da, x) => da.resolveUri(x.location));

  /// I primi byte: bastano a distinguere una playlist da un video.
  static Future<List<int>> _inizio(StreamIterator<List<int>> pezzi) async {
    final dati = <int>[];
    while (dati.length < 512 && await pezzi.moveNext()) {
      dati.addAll(pezzi.current);
    }
    return dati;
  }

  /// Il resto, se [dati] è l'inizio di una playlist.
  static Future<String?> _testo(
    StreamIterator<List<int>> pezzi,
    List<int> dati,
  ) async {
    final inizio = utf8
        .decode(dati.take(512).toList(), allowMalformed: true)
        .trimLeft();
    if (!inizio.startsWith('#EXTM3U') && !inizio.contains('<MPD')) return null;
    while (dati.length < _limite && await pezzi.moveNext()) {
      dati.addAll(pezzi.current);
    }
    return utf8.decode(dati, allowMalformed: true);
  }

  String _hls(Uri indirizzo, [String? nome]) {
    nome ??= indirizzo.pathSegments.lastOrNull ?? '';
    // L'estensione aiuta la TV a capire che cosa riceve.
    final pulito = nome.replaceAll(RegExp(r'[^\w.\-]'), '_');
    return '${_firmato('u', '$indirizzo')}/${pulito.isEmpty ? 'x' : pulito}';
  }

  String _riscriviHls(String testo, Uri base) {
    String nuovo(String s) {
      final uri = Uri.tryParse(s);
      if (uri == null) return s;
      final intero = base.resolveUri(uri);
      return intero.isScheme('http') || intero.isScheme('https')
          ? _hls(intero)
          : s;
    }

    return const LineSplitter()
        .convert(testo)
        .map((riga) {
          final r = riga.trim();
          if (r.isEmpty) return r;
          if (!r.startsWith('#')) return nuovo(r);
          return r.replaceAllMapped(
            RegExp('URI="([^"]+)"'),
            (m) => 'URI="${nuovo(m[1]!)}"',
          );
        })
        .join('\n');
  }

  /// Gli indirizzi relativi restano validi da soli: si cambia solo l'inizio di
  /// quelli completi, che contengono segnaposto da non toccare.
  String _riscriviDash(String testo) => testo.replaceAllMapped(
    RegExp(
      '(<(?:BaseURL|Location)[^>]*>\\s*|(?:media|initialization|sourceURL|value)=")'
      '(https?://[^/"<]+/)',
    ),
    (m) => '${m[1]}${_firmato('d', m[2]!)}/',
  );

  Future<void> _servi(HttpRequest richiesta) async {
    final risposta = richiesta.response;
    try {
      final parti = richiesta.uri.path.split('/');
      if (richiesta.connectionInfo?.remoteAddress.address != _solo.address ||
          parti.length < 4 ||
          parti[1] != _chiave) {
        risposta.statusCode = HttpStatus.notFound;
        return;
      }
      raggiunto = true;
      risposta.headers
        ..set('Access-Control-Allow-Origin', '*')
        ..set('Access-Control-Allow-Headers', '*')
        ..set(
          'Access-Control-Expose-Headers',
          'Content-Length, Content-Range, Accept-Ranges',
        );
      if (richiesta.method == 'OPTIONS') {
        risposta.statusCode = HttpStatus.noContent;
        return;
      }
      if (richiesta.method != 'GET' && richiesta.method != 'HEAD') {
        risposta.statusCode = HttpStatus.methodNotAllowed;
        return;
      }
      switch (parti[2]) {
        case 'f' when _file != null:
          await _serviFile(richiesta, _file!);
        case 'c' when _conversione != null && parti[3] == '$_conversioni':
          await _serviPezzo(richiesta, _conversione!, parti.last);
        case 'u' || 'd' when _canale != null || _remoto:
          final base = _verificato(parti[2], parti[3]);
          final resto = parti.skip(4).join('/');
          final domanda = richiesta.uri.hasQuery
              ? '?${richiesta.uri.query}'
              : '';
          final indirizzo = base == null
              ? null
              : Uri.parse(parti[2] == 'u' ? base : '$base$resto$domanda');
          // Con «..» si uscirebbe dalla cartella firmata.
          if (indirizzo == null || !'$indirizzo'.startsWith(base!)) {
            risposta.statusCode = HttpStatus.notFound;
            return;
          }
          await _passa(richiesta, indirizzo);
        default:
          risposta.statusCode = HttpStatus.notFound;
      }
    } catch (e) {
      // Di solito la TV ha chiuso a metà. L'indirizzo può contenere
      // credenziali: non si scrive.
      debugPrint('Ripetitore: ${e.runtimeType}');
      try {
        risposta.statusCode = HttpStatus.badGateway;
      } on StateError {
        // Le intestazioni erano già partite.
      }
    } finally {
      unawaited(risposta.close().then((_) {}, onError: (_) {}));
    }
  }

  static Future<void> _serviFile(HttpRequest richiesta, File file) async {
    final risposta = richiesta.response;
    final lunghezza = await file.length();
    var da = 0;
    var a = lunghezza - 1;
    risposta.bufferOutput = false;
    risposta.headers
      ..set(
        HttpHeaders.contentTypeHeader,
        _tipi[file.path.split('.').last.toLowerCase()]!,
      )
      ..set(HttpHeaders.acceptRangesHeader, 'bytes');
    final intervallo = RegExp(r'^bytes=(\d*)-(\d*)$')
        .firstMatch(richiesta.headers.value(HttpHeaders.rangeHeader) ?? '');
    if (intervallo != null && (intervallo[1]! + intervallo[2]!).isNotEmpty) {
      if (intervallo[1]!.isEmpty) {
        da = max(0, lunghezza - int.parse(intervallo[2]!));
      } else {
        da = int.parse(intervallo[1]!);
        if (intervallo[2]!.isNotEmpty) a = min(a, int.parse(intervallo[2]!));
      }
      if (da > a) {
        risposta
          ..statusCode = HttpStatus.requestedRangeNotSatisfiable
          ..headers.set(HttpHeaders.contentRangeHeader, 'bytes */$lunghezza');
        return;
      }
      risposta
        ..statusCode = HttpStatus.partialContent
        ..headers.set(
          HttpHeaders.contentRangeHeader,
          'bytes $da-$a/$lunghezza',
        );
    }
    risposta.contentLength = a - da + 1;
    if (richiesta.method == 'GET') {
      await risposta.addStream(file.openRead(da, a + 1));
    }
  }

  static Future<void> _serviPezzo(
    HttpRequest richiesta,
    Conversione conversione,
    String nome,
  ) async {
    final risposta = richiesta.response;
    final playlist = nome == 'video.m3u8';
    final dati = switch (nome) {
      'video.m3u8' => utf8.encode(conversione.playlist),
      'init.mp4' => await conversione.iniziale(),
      _ => await conversione.pezzo(int.tryParse(nome.split('.').first) ?? -1),
    };
    if (dati == null) {
      risposta.statusCode = HttpStatus.notFound;
      return;
    }
    risposta.headers.set(
      HttpHeaders.contentTypeHeader,
      playlist ? _tipoHls : 'video/mp4',
    );
    risposta.contentLength = dati.length;
    if (richiesta.method == 'GET') risposta.add(dati);
  }

  Future<void> _passa(HttpRequest richiesta, Uri indirizzo) async {
    final risposta = richiesta.response;
    // Una playlist va riscritta intera, ma molti chiedono «da 0 in poi» e
    // riceverebbero una risposta parziale.
    final intervallo = richiesta.headers.value(HttpHeaders.rangeHeader);
    final intera =
        intervallo == 'bytes=0-' ||
        RegExp(r'\.(m3u8?|mpd)$').hasMatch(indirizzo.path.toLowerCase());
    final origine = await _chiedi(
      indirizzo,
      intervallo: intera ? null : intervallo,
    );
    final pezzi = StreamIterator(origine.timeout(const Duration(seconds: 30)));
    try {
      risposta.statusCode = origine.statusCode;
      final dati = await _inizio(pezzi);
      final testo = origine.statusCode == HttpStatus.ok
          ? await _testo(pezzi, dati)
          : null;
      if (testo != null) {
        final dash = testo.contains('<MPD');
        final nuovo = utf8.encode(
          dash
              ? _riscriviDash(testo)
              : _riscriviHls(testo, _fine(indirizzo, origine)),
        );
        risposta.headers
          ..set(HttpHeaders.contentTypeHeader, dash ? _tipoDash : _tipoHls)
          ..set(HttpHeaders.cacheControlHeader, 'no-cache');
        risposta.contentLength = nuovo.length;
        if (richiesta.method == 'GET') risposta.add(nuovo);
        return;
      }
      for (final nome in const [
        HttpHeaders.contentTypeHeader,
        HttpHeaders.contentRangeHeader,
        HttpHeaders.acceptRangesHeader,
      ]) {
        final valore = origine.headers.value(nome);
        if (valore != null) risposta.headers.set(nome, valore);
      }
      // Se era compresso la lunghezza non vale più: qui è già decompresso.
      if (origine.compressionState !=
          HttpClientResponseCompressionState.decompressed) {
        risposta.contentLength = origine.contentLength;
      }
      if (richiesta.method == 'HEAD') return;
      risposta.add(dati);
      await risposta.addStream(_resto(pezzi));
    } finally {
      _lascia(pezzi);
    }
  }

  static Stream<List<int>> _resto(StreamIterator<List<int>> pezzi) async* {
    try {
      while (await pezzi.moveNext()) {
        yield pezzi.current;
      }
    } on Exception {
      // Caduta l'origine, o la TV ha già chiuso: nessuno aspetta più l'errore.
      // Con la lunghezza dichiarata la TV si accorge da sola che manca il resto.
    }
  }

  Future<void> chiudi() async {
    smetti();
    await _smesse;
    for (final c in _client.values) {
      c.close(force: true);
    }
    await _server.close(force: true);
  }
}
