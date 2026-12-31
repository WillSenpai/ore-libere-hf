/// Motore torrent: un processo a parte scarica il file e lo offre al player su
/// un link locale. Lavora solo attraverso la VPN di Studio.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint;

export 'package:studio_comune/flusso.dart' show eTorrent;

const vpnCaduta =
    'La VPN si è scollegata: il torrent è stato fermato. '
    'Ricollegala nelle Impostazioni e riprova.';

/// Vero se [indirizzo] è un link del motore. Si apre solo come video: gli
/// indirizzi scritti in una playlist si aprirebbero fuori dalla VPN.
bool delMotore(String indirizzo) =>
    RegExp(r'^http://127\.0\.0\.1:\d+/[\w-]+/video/\d+$').hasMatch(indirizzo);

/// I formati di FFmpeg ammessi per quei link.
const formatiVideo = 'matroska,mov,avi,asf,mpeg,mpegts';

class StatoTorrent {
  const StatoTorrent({
    this.trovato = false,
    this.utenti = 0,
    this.velocita = 0,
    this.errore,
  });

  /// Si sa che cosa contiene.
  final bool trovato;
  final int utenti;

  /// Byte al secondo.
  final int velocita;
  final String? errore;

  String get testo => !trovato
      ? 'Cerco chi condivide il file…'
      : '$utenti ${utenti == 1 ? 'utente' : 'utenti'} · '
            '${(velocita / 1e6).toStringAsFixed(1).replaceAll('.', ',')} MB/s';
}

/// Un torrent alla volta. Gli errori sono `String` da mostrare.
class Torrent {
  Torrent({
    required String cartella,
    required this.proxy,
    String? programma,
    this.attesa = const Duration(seconds: 30),
  }) : cartella = '$cartella${Platform.pathSeparator}torrent',
       programma =
           programma ??
           '${File(Platform.resolvedExecutable).parent.path}'
               '${Platform.pathSeparator}studio-torrent.exe';

  /// Dove stanno i file mentre si guardano.
  final String cartella;

  /// Il proxy della VPN, nullo se non è collegata.
  final String? Function() proxy;
  final String programma;
  final Duration attesa;

  Process? _processo;
  String? _base;
  String? _proxyUsato;
  String? _magnet;

  /// Il link locale aperto adesso, o l'ultimo se il motore si è fermato.
  String? _link;
  bool _acceso = false;

  /// Le operazioni sul processo vanno una dopo l'altra.
  Future<void> _coda = Future.value();

  bool get disponibile => Platform.isWindows && File(programma).existsSync();

  /// Si può aprire un torrent adesso.
  bool get pronto => disponibile && proxy() != null;

  /// Vero se [indirizzo] è il link locale di questo motore.
  bool mio(String? indirizzo) => indirizzo != null && indirizzo == _link;

  Future<T> _inCoda<T>(Future<T> Function() cosa) {
    final esito = _coda.then((_) => cosa());
    _coda = esito.then((_) {}, onError: (_) {});
    return esito;
  }

  /// Comincia a scaricare [magnet] e restituisce il link per il player.
  Future<String> apri(String magnet) => _inCoda(() async {
    final via = proxy();
    if (via == null) throw 'Per i torrent serve la VPN: collegala nelle Impostazioni.';
    if (_processo == null || _proxyUsato != via) {
      await _spegni();
      await _accendi(via);
    }
    final risposta = await _chiedi('/apri', corpo: {'magnet': magnet});
    final link = risposta['link'];
    if (link is! String) {
      throw risposta['errore'] as String? ?? 'Il torrent non si apre.';
    }
    // La VPN può essere caduta nel frattempo.
    if (proxy() != via) {
      await _spegni();
      throw vpnCaduta;
    }
    _magnet = magnet;
    _acceso = true;
    return _link = '$_base$link';
  });

  /// Di nuovo l'ultimo torrent. Se è ancora in corso si tiene ciò che è già
  /// arrivato; se il motore si è chiuso si ricomincia, con un altro link.
  Future<String> riapri() async {
    final magnet = _magnet;
    if (magnet == null) throw 'Il torrent non è più aperto.';
    if (_acceso && proxy() == _proxyUsato) {
      final s = await stato();
      if (s != null && s.errore == null) return _link!;
    }
    return apri(magnet);
  }

  /// Smette di scaricare e inviare e cancella i file, se [link] è ancora
  /// quello aperto.
  Future<void> ferma(String? link) => _inCoda(() async {
    if (!mio(link) || !_acceso) return;
    _acceso = false;
    try {
      await _chiedi('/ferma', corpo: const {}, tetto: const Duration(seconds: 12));
    } catch (_) {
      await _spegni();
    }
  });

  /// Da chiamare quando cambia la VPN: senza, o con un'altra porta, si chiude.
  void vpnCambiata() {
    if (_processo == null || proxy() == _proxyUsato) return;
    unawaited(chiudi());
  }

  Future<void> chiudi() => _inCoda(_spegni);

  /// Che cosa sta facendo; nullo se non risponde.
  Future<StatoTorrent?> stato() async {
    if (_base == null) return null;
    try {
      final s = await _chiedi('/stato', tetto: const Duration(seconds: 3));
      return StatoTorrent(
        trovato: s['trovato'] == true,
        utenti: s['utenti'] as int? ?? 0,
        velocita: s['velocita'] as int? ?? 0,
        errore: s['errore'] as String?,
      );
    } catch (_) {
      return null;
    }
  }

  /// Perché il video non parte o si è fermato.
  Future<String> motivo() async {
    if (proxy() == null || proxy() != _proxyUsato) return vpnCaduta;
    final s = await stato();
    if (s == null) return 'Il motore dei torrent si è chiuso.';
    if (s.errore case final errore?) return errore;
    if (!s.trovato || s.utenti == 0) {
      return 'Nessuno sta condividendo questo file, almeno tra gli utenti '
          'raggiungibili con la VPN. Prova un altro stream.';
    }
    return 'Il torrent arriva troppo lentamente (${s.testo}). '
        'Prova un altro stream.';
  }

  Future<void> _accendi(String via) async {
    final Process p;
    try {
      p = await Process.start(programma, [
        '--proxy',
        via,
        '--cartella',
        cartella,
      ]);
    } on ProcessException {
      throw 'Il motore dei torrent non si avvia.';
    }
    _processo = p;
    _proxyUsato = via;
    unawaited(p.stderr.drain<void>());
    unawaited(p.stdin.done.catchError((_) {}));
    unawaited(
      p.exitCode.then((_) {
        if (!identical(_processo, p)) return;
        _processo = null;
        _base = null;
      }),
    );
    try {
      final riga = await p.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .first
          .timeout(attesa);
      _base = (jsonDecode(riga) as Map<String, dynamic>)['base'] as String;
    } catch (e) {
      debugPrint('Torrent: ${e.runtimeType}');
      await _spegni();
      throw 'Il motore dei torrent non si avvia.';
    }
  }

  /// Chiuso l'ingresso il motore cancella i file e termina da solo.
  Future<void> _spegni() async {
    final p = _processo;
    _processo = null;
    _base = null;
    _acceso = false;
    if (p == null) return;
    try {
      await p.stdin.close();
    } catch (_) {
      // Era già terminato.
    }
    await p.exitCode.timeout(
      const Duration(seconds: 10),
      onTimeout: () {
        p.kill();
        return -1;
      },
    );
  }

  Future<Map<String, dynamic>> _chiedi(
    String via, {
    Map<String, Object?>? corpo,
    Duration tetto = const Duration(seconds: 15),
  }) async {
    final base = _base;
    if (base == null) throw 'Il motore dei torrent si è chiuso.';
    final http = HttpClient()..findProxy = (_) => 'DIRECT';
    try {
      return await () async {
        final r = corpo == null
            ? await http.getUrl(Uri.parse('$base$via'))
            : await http.postUrl(Uri.parse('$base$via'));
        if (corpo != null) {
          final dati = utf8.encode(jsonEncode(corpo));
          r.contentLength = dati.length;
          r.add(dati);
        }
        final testo = await utf8.decodeStream(await r.close());
        return jsonDecode(testo) as Map<String, dynamic>;
      }().timeout(tetto);
    } on String {
      rethrow;
    } catch (_) {
      throw 'Il motore dei torrent non risponde.';
    } finally {
      http.close(force: true);
    }
  }
}
