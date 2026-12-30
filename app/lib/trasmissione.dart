/// La riproduzione su una TV: resta attiva mentre si usa Studio.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'cast.dart';
import 'conversione.dart';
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
      via = null,
      indirizzo = null,
      intestazioni = null,
      opera = null;
  const Contenuto.canale(Canale this.canale, Via Function() this.via)
    : video = null,
      nome = null,
      da = Duration.zero,
      indirizzo = null,
      intestazioni = null,
      opera = null;

  /// Uno stream di rete, per esempio quello che fornisce un addon.
  const Contenuto.indirizzo(
    String this.indirizzo,
    this.nome, {
    this.da = Duration.zero,
    this.intestazioni,
    this.opera,
  }) : video = null,
       canale = null,
       via = null;

  final Video? video;
  final Canale? canale;
  final Via Function()? via;
  final String? nome;
  final Duration da;

  /// L'indirizzo di uno stream di rete, con le eventuali intestazioni.
  final String? indirizzo;
  final Map<String, String>? intestazioni;

  /// Di che film o episodio è lo stream.
  final RifOpera? opera;

  String get titolo => nome ?? canale?.nome ?? 'Video';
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

enum TipoTraccia { audio, sottotitoli }

/// Un audio o dei sottotitoli che la TV sa scegliere.
typedef TracciaTv = ({int id, TipoTraccia tipo, String nome});

/// I bit di `supportedMediaCommands`.
const _puoPausa = 1 << 0;
const _puoScorrere = 1 << 1;
const _puoTracce = 1 << 12;
const _puoVelocita = 1 << 13;

class Trasmissione extends ChangeNotifier {
  Trasmissione({
    required this.salva,
    required this.segnala,
    required this.sveglio,
    this.collega,
    this.convertitore,
  });

  /// Conserva il punto di visione di un file o di uno stream.
  final void Function(Contenuto cosa, Duration posizione, Duration durata)
  salva;

  /// Avvisa Trakt e Simkl.
  final void Function(Video video, Fase fase, Duration pos, Duration durata)
  segnala;

  /// Il PC non deve sospendersi mentre passa il video alla TV.
  final void Function(bool attivo) sveglio;
  final Collega? collega;

  /// Adatta il video allo schermo, se c'è FFmpeg.
  final Convertitore? convertitore;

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
  bool muto = false;

  /// La TV aspetta i dati.
  bool caricamento = false;
  double velocita = 1;
  List<TracciaTv> tracce = const [];
  Set<int> tracceAttive = const {};

  /// Finché la TV non dice che cosa sa fare: pausa e avanzamento.
  static const _comandiSoliti = _puoPausa | _puoScorrere;
  int _comandi = _comandiSoliti;
  bool get puoPausa => _comandi & _puoPausa != 0;
  bool get puoScorrere => _comandi & _puoScorrere != 0;
  bool get puoTracce => _comandi & _puoTracce != 0;
  bool get puoVelocita => _comandi & _puoVelocita != 0;

  Formato formato = Formato.originale;
  Qualita qualita = Qualita.originale;

  /// Si sta passando a un altro formato: intanto la TV va avanti.
  bool adattando = false;

  /// Perché l'ultimo adattamento non è riuscito.
  String? erroreAdatta;

  /// Una diretta non ha una durata su cui preparare i pezzi.
  bool get puoAdattare =>
      attiva &&
      contenuto?.canale == null &&
      durata > Duration.zero &&
      (convertitore?.disponibile ?? false);

  Duration durata = Duration.zero;
  Duration _base = Duration.zero;
  final _daBase = Stopwatch();
  int _secondi = 0;
  int _riprove = 0;

  /// Quanto si è guardato davvero di questo contenuto.
  Duration guardato = Duration.zero;

  /// Cambia a ogni avvio e chiusura: chi era in attesa capisce di non servire.
  int _turno = 0;

  /// La TV manda la posizione solo quando cambia qualcosa: il resto si conta.
  Duration get posizione {
    final p = _scorre ? _base + _daBase.elapsed * velocita : _base;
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
      final Sorgente sorgente;
      if (cosa.canale != null) {
        sorgente = await r.canale(cosa.canale!, cosa.via!);
      } else if (cosa.indirizzo != null) {
        sorgente = await r.remoto(
          cosa.indirizzo!,
          intestazioni: cosa.intestazioni,
        );
      } else {
        sorgente = r.file(cosa.video!.percorso);
      }
      if (turno != _turno) return;
      sveglio(true);
      ricevitore = dove;
      contenuto = cosa;
      guardato = Duration.zero;
      durata = Duration.zero;
      _base = cosa.da;
      _scorre = false;
      _riprove = 0;
      _originale = sorgente;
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

  /// Il video com'è, senza adattarlo.
  late Sorgente _originale;

  /// La riproduzione che si sta sostituendo: la TV ne annuncia la fine.
  int? _sostituita;
  bool _cambio = false;

  /// Cambia formato e risoluzione, dallo stesso punto. Se non riesce si torna
  /// al video originale.
  Future<void> adatta(Formato f, Qualita q) async {
    if (!puoAdattare || adattando || (f, q) == (formato, qualita)) return;
    final turno = _turno;
    final r = _ripetitore!;
    final cosa = contenuto!;
    adattando = true;
    erroreAdatta = null;
    notifyListeners();
    var toccata = false;
    try {
      final originale = f == Formato.originale && q == Qualita.originale;
      final Sorgente sorgente;
      if (originale) {
        sorgente = _originale;
      } else {
        final conversione = await convertitore!.prepara(
          (
            indirizzo: cosa.video?.percorso ?? cosa.indirizzo!,
            remoto: cosa.video == null,
            intestazioni: cosa.intestazioni,
          ),
          f,
          q,
          durata: durata,
          da: posizione,
        );
        if (turno != _turno) return await conversione.chiudi();
        sorgente = r.converti(conversione);
      }
      toccata = true;
      await _sostituisci(sorgente);
      if (turno != _turno) return;
      if (originale) r.smetti();
      formato = f;
      qualita = q;
    } catch (e) {
      if (turno != _turno) return;
      erroreAdatta = e is ErroreConversione
          ? e.motivo
          : 'La TV non accetta il video adattato.';
      if (!toccata) return;
      try {
        await _sostituisci(_originale);
        if (turno != _turno) return;
        r.smetti();
        formato = Formato.originale;
        qualita = Qualita.originale;
      } catch (_) {
        if (turno == _turno) {
          await _finita('La TV ha interrotto la riproduzione.');
        }
      }
    } finally {
      if (turno == _turno) {
        adattando = false;
        notifyListeners();
      }
    }
  }

  Future<void> _sostituisci(Sorgente s) async {
    final da = posizione;
    _base = da;
    _scorre = false;
    // Se il primo tentativo non è arrivato a riprodurre, resta quella di prima.
    _sostituita = _media ?? _sostituita;
    _cambio = true;
    try {
      await _carica(s, da: da);
    } finally {
      _cambio = false;
    }
  }

  Future<void> _carica(Sorgente s, {Duration? da}) async {
    _sorgente = s;
    _media = null;
    _azzeraParametri();
    final c = _connessione!;
    final cosa = contenuto!;
    final parte = Completer<void>();
    void guarda(Map<String, dynamic> corpo) {
      if (parte.isCompleted) return;
      final stato = _statoIn(corpo);
      if (_vecchio(stato)) return;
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
        'autoplay': !inPausa,
        'currentTime': (da ?? cosa.da).inMilliseconds / 1000,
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

  void _azzeraParametri() {
    caricamento = false;
    velocita = 1;
    tracce = const [];
    tracceAttive = const {};
    _comandi = _comandiSoliti;
  }

  static List<TracciaTv> _leggiTracce(List<dynamic> elenco) => [
    for (final t in elenco)
      if (t case {'trackId': final int id, 'type': final String genere}
          when genere == 'AUDIO' || genere == 'TEXT')
        (
          id: id,
          tipo: genere == 'AUDIO'
              ? TipoTraccia.audio
              : TipoTraccia.sottotitoli,
          nome: switch (t) {
            {'name': final String nome} when nome.isNotEmpty => nome,
            {'language': final String lingua} when lingua.isNotEmpty => lingua,
            _ => 'Traccia $id',
          },
        ),
  ];

  bool _vecchio(Map<String, dynamic>? stato) =>
      _sostituita != null && stato?['mediaSessionId'] == _sostituita;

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
      if (stato['volume'] case {'muted': final bool m}) muto = m;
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
    if (stato == null || _vecchio(stato)) return;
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
    caricamento = fase == 'BUFFERING' || fase == 'LOADING';
    if (stato['playbackRate'] case final num v when v > 0) {
      velocita = v.toDouble();
    }
    if (stato['supportedMediaCommands'] case final int c) _comandi = c;
    // L'elenco arriva solo quando cambia.
    if (stato['media'] case {'tracks': final List<dynamic> elenco}) {
      tracce = _leggiTracce(elenco);
    }
    if (stato['activeTrackIds'] case final List<dynamic> attive) {
      tracceAttive = attive.whereType<int>().toSet();
    }
    if (stato['media'] case {'duration': final num d} when d > 0) {
      durata = Duration(milliseconds: (d * 1000).round());
    }
    if (!attiva) return;
    final pausa = fase == 'PAUSED';
    if (fase != 'IDLE' && fase != 'BUFFERING' && pausa != inPausa) {
      inPausa = pausa;
      _riferisci(pausa ? Fase.pausa : Fase.inizio);
    }
    // Durante un cambio ci pensa chi l'ha chiesto.
    if (fase == 'IDLE' && !_cambio) _ferma(stato['idleReason']);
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
    if (_scorre) guardato += const Duration(seconds: 1);
    // Un minuto regolare: i tentativi tornano da capo.
    if (_secondi % 60 == 0 && _scorre) _riprove = 0;
    if (_secondi % 15 == 0 && _scorre) _segna();
    notifyListeners();
  }

  void _segna() {
    final cosa = contenuto;
    if ((cosa?.video != null || cosa?.opera != null) &&
        attiva &&
        durata > Duration.zero) {
      salva(cosa!, posizione, durata);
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

  void sposta(Duration di) {
    final a = posizione + di;
    vai(
      a < Duration.zero
          ? Duration.zero
          : durata > Duration.zero && a > durata
          ? durata
          : a,
    );
  }

  /// Vale quando la TV lo conferma: può anche rifiutare.
  void impostaVelocita(double v) =>
      _comanda({'type': 'SET_PLAYBACK_RATE', 'playbackRate': v});

  /// Sceglie una traccia di quel tipo, o nessuna. La TV vuole l'elenco intero:
  /// si ripetono quelle dell'altro tipo.
  void scegliTraccia(TipoTraccia tipo, int? id) {
    // Non tutte le TV ripetono l'elenco: si tiene da qui.
    tracceAttive = {
      for (final t in tracce)
        if (t.tipo != tipo && tracceAttive.contains(t.id)) t.id,
      ?id,
    };
    _comanda({
      'type': 'EDIT_TRACKS_INFO',
      'activeTrackIds': [...tracceAttive],
    });
    notifyListeners();
  }

  void alternaMuto() {
    muto = !muto;
    _connessione?.invia('receiver-0', spazioRicevitore, {
      'type': 'SET_VOLUME',
      'volume': {'muted': muto},
      'requestId': 0,
    });
    notifyListeners();
  }

  void impostaVolume(double livello) {
    if (muto) alternaMuto();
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
    _azzeraParametri();
    _sostituita = null;
    formato = Formato.originale;
    qualita = Qualita.originale;
    adattando = false;
    erroreAdatta = null;
    contenuto = null;
    ricevitore = null;
    sveglio(false);
    final r = _ripetitore;
    _ripetitore = null;
    notifyListeners();
    await r?.chiudi();
  }
}
