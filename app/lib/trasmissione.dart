/// La riproduzione su una TV: resta attiva mentre si usa Studio.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'cast.dart';
import 'ripetitore.dart';
import 'src/rust/modelli.dart';
import 'src/rust/servizi.dart';
import 'src/rust/tv.dart';

/// Il lettore che ogni ricevitore Cast ha già.
const _lettore = 'CC1AD845';

/// Che cosa mandare alla TV: un file della libreria o un canale.
class Contenuto {
  const Contenuto.video(Video this.video, this.nome, {this.da = Duration.zero})
    : canale = null,
      via = null;
  const Contenuto.canale(Canale this.canale, Via Function() this.via)
    : video = null,
      nome = null,
      da = Duration.zero;

  final Video? video;
  final Canale? canale;
  final Via Function()? via;
  final String? nome;
  final Duration da;

  String get titolo => nome ?? canale!.nome;
}

class ErroreCast implements Exception {
  const ErroreCast(this.motivo);
  final String motivo;
  @override
  String toString() => motivo;
}

const _irraggiungibile = ErroreCast(
  'La TV non riesce a raggiungere il PC: probabilmente il firewall blocca '
  'Studio.\nAutorizzalo in Sicurezza di Windows › Firewall › Consenti app '
  'tramite firewall, anche per le reti pubbliche.',
);

class Trasmissione extends ChangeNotifier {
  Trasmissione({
    required this.salva,
    required this.segnala,
    required this.sveglio,
    this.collega,
  });

  /// Conserva il punto di visione.
  final void Function(Video video, Duration posizione, Duration durata) salva;

  /// Avvisa Trakt e Simkl.
  final void Function(Video video, Fase fase, Duration pos, Duration durata)
  segnala;

  /// Il PC non deve sospendersi mentre passa il video alla TV.
  final void Function(bool attivo) sveglio;
  final Collega? collega;

  ConnessioneCast? _connessione;
  Ripetitore? _ripetitore;
  StreamSubscription<MessaggioCast>? _ascolto;
  Timer? _orologio;

  Ricevitore? ricevitore;
  Contenuto? contenuto;

  /// Vero da quando la TV mostra il video.
  bool attiva = false;

  /// Perché la trasmissione è finita, se non l'ha chiesto l'utente.
  String? avviso;

  String? _sessione;
  String? _trasporto;
  int? _media;
  bool inPausa = false;
  bool _scorre = false;
  double volume = 0;
  Duration durata = Duration.zero;
  Duration _base = Duration.zero;
  final _daBase = Stopwatch();
  int _secondi = 0;
  int _riprove = 0;

  /// Cambia a ogni avvio e chiusura: chi era in attesa capisce di non servire.
  int _turno = 0;

  /// La TV manda la posizione solo quando cambia qualcosa: il resto si conta.
  Duration get posizione {
    final p = _scorre ? _base + _daBase.elapsed : _base;
    return durata > Duration.zero && p > durata ? durata : p;
  }

  /// Manda [cosa] a [dove]. Lancia [ErroreCast] con un testo da mostrare.
  Future<void> avvia(Ricevitore dove, Contenuto cosa) async {
    await ferma();
    final turno = ++_turno;
    avviso = null;
    try {
      final ConnessioneCast c;
      try {
        c = collega == null
            ? await ConnessioneCast.apri(dove)
            : await ConnessioneCast.apri(dove, collega: collega!);
      } on Exception {
        throw ErroreCast('${dove.nome} non risponde.');
      }
      if (turno != _turno) return c.chiudi();
      _connessione = c;
      final r = await Ripetitore.apri(dove.locale, c.remoto);
      if (turno != _turno) {
        await r.chiudi();
        return;
      }
      _ripetitore = r;
      final sorgente = cosa.canale == null
          ? r.file(cosa.video!.percorso)
          : await r.canale(cosa.canale!, cosa.via!);
      if (turno != _turno) return;
      sveglio(true);
      ricevitore = dove;
      contenuto = cosa;
      durata = Duration.zero;
      _base = cosa.da;
      _scorre = false;
      _riprove = 0;
      _ascolto = c.messaggi.listen(_ricevi, onDone: _caduta);
      await _apriLettore(c);
      await _carica(sorgente);
      if (turno != _turno) return;
      attiva = true;
      _secondi = 0;
      _orologio = Timer.periodic(const Duration(seconds: 1), (_) => _batti());
      _riferisci(Fase.inizio);
      notifyListeners();
    } catch (e) {
      // Una nuova trasmissione, o la chiusura, ha già ripulito.
      if (turno != _turno) return;
      final raggiunto = _ripetitore?.raggiunto ?? false;
      final aperto = _trasporto != null;
      await ferma();
      throw switch (e) {
        ErroreCast() => e,
        FormatoNonAdatto(:final motivo) => ErroreCast(motivo),
        _ when aperto && !raggiunto => _irraggiungibile,
        _ => ErroreCast('${dove.nome} non risponde.'),
      };
    }
  }

  Future<void> _apriLettore(ConnessioneCast c) async {
    final pronto = Completer<void>();
    final ascolto = c.messaggi.listen(
      (m) {
        if (pronto.isCompleted) return;
        if (m.corpo['type'] == 'LAUNCH_ERROR') {
          pronto.completeError(
            const ErroreCast('La TV non ha aperto il lettore.'),
          );
        } else if (_lettoreIn(m.corpo) case final app?) {
          _sessione = app['sessionId'] as String?;
          _trasporto = app['transportId'] as String?;
          pronto.complete();
        }
      },
      onDone: () {
        if (!pronto.isCompleted) {
          pronto.completeError(const SocketException.closed());
        }
      },
    );
    try {
      c.invia('receiver-0', spazioRicevitore, {
        'type': 'LAUNCH',
        'appId': _lettore,
        'requestId': 0,
      });
      // Una TV in attesa ci mette un po' ad accendersi.
      await pronto.future.timeout(const Duration(seconds: 30));
    } finally {
      unawaited(ascolto.cancel());
    }
    c.collegaA(_trasporto!);
  }

  static Map<String, dynamic>? _lettoreIn(Map<String, dynamic> corpo) {
    if (corpo case {
      'type': 'RECEIVER_STATUS',
      'status': {'applications': final List<dynamic> app},
    }) {
      for (final a in app.whereType<Map<String, dynamic>>()) {
        if (a['appId'] == _lettore && a['transportId'] is String) return a;
      }
    }
    return null;
  }

  late Sorgente _sorgente;

  Future<void> _carica(Sorgente s) async {
    _sorgente = s;
    _media = null;
    final c = _connessione!;
    final cosa = contenuto!;
    final parte = Completer<void>();
    void guarda(Map<String, dynamic> corpo) {
      if (parte.isCompleted) return;
      final stato = _statoIn(corpo);
      if (corpo['type'] == 'LOAD_FAILED' ||
          corpo['type'] == 'LOAD_CANCELLED' ||
          corpo['type'] == 'INVALID_REQUEST' ||
          stato?['idleReason'] == 'ERROR') {
        parte.completeError(
          _ripetitore?.raggiunto ?? false
              ? ErroreCast(
                  '${ricevitore!.nome} non sa riprodurre questo '
                  '${cosa.canale == null ? 'file' : 'canale'}.',
                )
              : _irraggiungibile,
        );
      } else if (stato?['playerState'] case 'PLAYING' || 'PAUSED') {
        parte.complete();
      }
    }

    final ascolto = c.messaggi.listen(
      (m) {
        if (m.spazio == spazioMedia && m.da == _trasporto) guarda(m.corpo);
      },
      onDone: () {
        if (!parte.isCompleted) {
          parte.completeError(const SocketException.closed());
        }
      },
    );
    try {
      c.invia(_trasporto!, spazioMedia, {
        'type': 'LOAD',
        'requestId': 0,
        'sessionId': _sessione,
        'autoplay': true,
        'currentTime': cosa.da.inMilliseconds / 1000,
        'media': {
          'contentId': s.indirizzo,
          'contentUrl': s.indirizzo,
          'contentType': s.tipo,
          'streamType': cosa.canale == null ? 'BUFFERED' : 'LIVE',
          if (s.fmp4) ...{
            'hlsSegmentFormat': 'fmp4',
            'hlsVideoSegmentFormat': 'fmp4',
          },
          'metadata': {'metadataType': 0, 'title': cosa.titolo},
        },
      });
      await parte.future.timeout(const Duration(seconds: 40));
    } finally {
      unawaited(ascolto.cancel());
    }
  }

  static Map<String, dynamic>? _statoIn(Map<String, dynamic> corpo) =>
      switch (corpo) {
        {
          'type': 'MEDIA_STATUS',
          'status': [final Map<String, dynamic> s, ...],
        } =>
          s,
        _ => null,
      };

  void _ricevi(MessaggioCast m) {
    if (m.corpo case {'type': 'RECEIVER_STATUS', 'status': final Map stato}) {
      if (stato['volume'] case {'level': final num livello}) {
        volume = livello.toDouble();
      }
      // Un altro telefono o il telecomando hanno aperto altro.
      if (attiva && _lettoreIn(m.corpo)?['sessionId'] != _sessione) {
        unawaited(_finita(null));
        return;
      }
      notifyListeners();
      return;
    }
    if (m.da != _trasporto) return;
    if (attiva && m.corpo['type'] == 'CLOSE') {
      unawaited(_finita(null));
      return;
    }
    final stato = _statoIn(m.corpo);
    if (stato == null) return;
    _media = stato['mediaSessionId'] as int? ?? _media;
    final prima = posizione;
    final fase = stato['playerState'];
    final tempo = stato['currentTime'];
    _base = fase == 'IDLE' || tempo is! num
        ? prima
        : Duration(milliseconds: (tempo * 1000).round());
    _daBase
      ..reset()
      ..start();
    _scorre = fase == 'PLAYING';
    if (stato['media'] case {'duration': final num d} when d > 0) {
      durata = Duration(milliseconds: (d * 1000).round());
    }
    if (!attiva) return;
    final pausa = fase == 'PAUSED';
    if (fase != 'IDLE' && fase != 'BUFFERING' && pausa != inPausa) {
      inPausa = pausa;
      _riferisci(pausa ? Fase.pausa : Fase.inizio);
    }
    if (fase == 'IDLE') _ferma(stato['idleReason']);
    notifyListeners();
  }

  /// La TV ha smesso di riprodurre.
  void _ferma(Object? motivo) {
    final diretta = contenuto?.canale != null;
    if (diretta && (motivo == 'ERROR' || motivo == 'FINISHED')) {
      // Una diretta non finisce: si è interrotta.
      unawaited(_riprova());
    } else if (motivo == 'FINISHED') {
      _base = durata;
      _scorre = false;
      unawaited(_finita(null, fase: Fase.fine));
    } else if (motivo == 'ERROR') {
      unawaited(_finita('La TV ha interrotto la riproduzione.'));
    } else if (motivo != null) {
      unawaited(_finita(null));
    }
  }

  bool _riprovando = false;
  Future<void> _riprova() async {
    if (_riprovando) return;
    _riprovando = true;
    final turno = _turno;
    try {
      while (_riprove++ < 3) {
        await Future<void>.delayed(Duration(seconds: _riprove * 2));
        if (turno != _turno) return;
        try {
          await _carica(_sorgente);
          return;
        } catch (_) {
          if (turno != _turno) return;
        }
      }
      await _finita('Il canale non risponde più.');
    } finally {
      _riprovando = false;
    }
  }

  void _caduta() => unawaited(_finita('Collegamento con la TV perso.'));

  Future<void> _finita(String? motivo, {Fase fase = Fase.pausa}) async {
    if (!attiva) return;
    await ferma(fase: fase);
    avviso = motivo;
    notifyListeners();
  }

  void _batti() {
    _secondi++;
    // Un minuto regolare: i tentativi tornano da capo.
    if (_secondi % 60 == 0 && _scorre) _riprove = 0;
    if (_secondi % 15 == 0 && _scorre) _segna();
    notifyListeners();
  }

  void _segna() {
    final video = contenuto?.video;
    if (video != null && attiva && durata > Duration.zero) {
      salva(video, posizione, durata);
    }
  }

  void _riferisci(Fase fase) {
    final video = contenuto?.video;
    if (video != null && durata > Duration.zero) {
      segnala(video, fase, posizione, durata);
    }
  }

  void _comanda(Map<String, Object?> corpo) {
    if (!attiva || _media == null) return;
    _connessione?.invia(_trasporto!, spazioMedia, {
      ...corpo,
      'mediaSessionId': _media,
      'requestId': 0,
    });
  }

  void pausaORiprendi() => _comanda({'type': inPausa ? 'PLAY' : 'PAUSE'});

  void vai(Duration a) {
    _base = a;
    _daBase.reset();
    _comanda({'type': 'SEEK', 'currentTime': a.inMilliseconds / 1000});
    notifyListeners();
  }

  void impostaVolume(double livello) {
    volume = livello.clamp(0, 1);
    _connessione?.invia('receiver-0', spazioRicevitore, {
      'type': 'SET_VOLUME',
      'volume': {'level': volume},
      'requestId': 0,
    });
    notifyListeners();
  }

  void letto() {
    avviso = null;
    notifyListeners();
  }

  /// Chiude il lettore sulla TV e libera tutto.
  Future<void> ferma({Fase fase = Fase.pausa}) async {
    _turno++;
    final c = _connessione;
    if (c == null) return;
    _connessione = null;
    if (attiva) {
      _segna();
      _riferisci(fase);
    }
    attiva = false;
    inPausa = false;
    _scorre = false;
    _orologio?.cancel();
    unawaited(_ascolto?.cancel());
    if (_sessione != null) {
      c.invia('receiver-0', spazioRicevitore, {
        'type': 'STOP',
        'sessionId': _sessione,
        'requestId': 0,
      });
    }
    c.chiudi();
    _sessione = null;
    _trasporto = null;
    _media = null;
    contenuto = null;
    ricevitore = null;
    sveglio(false);
    final r = _ripetitore;
    _ripetitore = null;
    notifyListeners();
    await r?.chiudi();
  }
}
