import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart' as mkv;

import '../attivita.dart';
import '../estrattore.dart' show FlussoEstratto;
import '../flusso_rete.dart';
import '../motore_video.dart';
import '../opzioni.dart';
import '../proxy_stream.dart';
import '../src/rust/modelli.dart';
import '../src/rust/servizi.dart';
import '../src/rust/stremio.dart';
import '../src/rust/tv.dart';
import '../stato.dart';
import '../torrent.dart';
import '../trasmissione.dart';
import 'addon.dart' show accettaTorrent;
import 'trasmetti.dart';
import 'tv.dart' show orario;

String siglaEpisodio(Video v) =>
    'S${v.stagione ?? 1} E${v.episodio}'
    '${v.episodioFine == null ? '' : '-${v.episodioFine}'}';

/// Avvia un file della libreria riprendendo da dove era rimasto.
Future<void> riproduci(
  BuildContext context,
  Video video,
  Titolo? titolo,
) async {
  final stato = Ambito.di(context);
  final navigatore = Navigator.of(context);
  final episodi = titolo?.tipo == Tipo.serie
      ? await stato.studio.videoDi(tipo: titolo!.tipo, id: titolo.tmdbId)
      : [video];
  await navigatore.push(
    // Senza dissolvenza: nel motore nativo dietro alla pagina c'è il video.
    PageRouteBuilder<void>(
      transitionDuration: Duration.zero,
      reverseTransitionDuration: Duration.zero,
      pageBuilder: (_, _, _) =>
          PaginaPlayer(video: video, titolo: titolo, episodi: episodi),
    ),
  );
  stato.cambiato();
}

/// Apre un canale; [canali] è l'elenco in cui spostarsi.
Future<void> guardaCanale(
  BuildContext context,
  Canale canale,
  List<Canale> canali,
) async {
  final stato = Ambito.di(context);
  await Navigator.push(
    context,
    PageRouteBuilder<void>(
      transitionDuration: Duration.zero,
      reverseTransitionDuration: Duration.zero,
      pageBuilder: (_, _, _) =>
          PaginaPlayer.canale(canale: canale, canali: canali),
    ),
  );
  stato.ridisegna();
}

/// Apre un video in rete, fuori dalla libreria.
/// [intestazioni] accompagnano la richiesta: alcune sorgenti (pagine
/// estrattore risolte in locale) le pretendono.
Future<void> guardaIndirizzo(
  BuildContext context,
  String indirizzo,
  String nome, {
  Map<String, String>? intestazioni,
  RifOpera? opera,
  List<SorgenteStream> alternative = const [],
}) => Navigator.push(
  context,
  PageRouteBuilder<void>(
    transitionDuration: Duration.zero,
    reverseTransitionDuration: Duration.zero,
    pageBuilder: (_, _, _) => PaginaPlayer.file(
      opzioni: Opzioni(
        sorgente: indirizzo,
        intestazioni: intestazioni,
        alternative: alternative,
      ),
      nome: nome,
      opera: opera,
    ),
  ),
);

/// Durata convenzionale che il core usa per i punti arrivati da Trakt e Simkl,
/// di cui si conosce solo la percentuale.
const _durataIgnota = 100000;

class PaginaPlayer extends StatefulWidget {
  const PaginaPlayer({
    super.key,
    required Video this.video,
    this.titolo,
    this.episodi = const [],
  }) : opzioni = const Opzioni(),
       nome = null,
       canale = null,
       canali = const [],
       opera = null;

  /// Un file qualsiasi, fuori dalla libreria.
  const PaginaPlayer.file({super.key, required this.opzioni, this.nome, this.opera})
    : video = null,
      titolo = null,
      episodi = const [],
      canale = null,
      canali = const [];

  /// Un canale dal vivo.
  const PaginaPlayer.canale({
    super.key,
    required Canale this.canale,
    required this.canali,
  }) : video = null,
       titolo = null,
       episodi = const [],
       nome = null,
       opzioni = const Opzioni(),
       opera = null;

  final Video? video;
  final Titolo? titolo;
  final List<Video> episodi;
  final Opzioni opzioni;

  /// Presente per un video in rete, aperto da una pagina di Studio.
  final String? nome;
  final Canale? canale;
  final List<Canale> canali;

  /// Di che film o episodio è lo stream: serve a ricordare dove si è arrivati.
  final RifOpera? opera;

  @override
  State<PaginaPlayer> createState() => _PaginaPlayerState();
}

class _PaginaPlayerState extends State<PaginaPlayer> {
  late final Stato _stato = Ambito.di(context);
  late Motore _modo = _stato.motore;
  MotoreVideo? _motore;

  late Video? _video = widget.video;
  late Canale? _canale = widget.canale;
  late bool _preferito = widget.canale?.preferito ?? false;

  /// Sorveglia la diretta e la riapre se si interrompe.
  Timer? _guardia;
  Timer? _riprova;
  Duration _ultima = Duration.zero;
  int _ferma = 0;
  int _regolare = 0;
  bool _partita = false;
  int _tentativi = 0;
  bool _connessione = false;

  /// In diretta il canale non è partito: si tenta con la VPN.
  bool _provaVpn = false;
  bool _conVpn = false;

  bool get _diretta => widget.canale != null;

  /// Uno stream o un file aperto dal suo indirizzo.
  bool get _fuoriLibreria => widget.opzioni.sorgente != null;
  final _ascolti = <StreamSubscription<Object?>>[];
  final _tempi = <FrameTiming>[];
  final _avvisi = <String>[];
  Timer? _nascondi;
  Timer? _salva;
  Timer? _controllo;
  Timer? _muto;

  /// Il video in rete aperto adesso: cambia se si sceglie un'alternativa.
  late List<String> _indirizzi = indirizziDaProvare(
    widget.opzioni.sorgente ?? '',
  );
  int _indirizzo = 0;
  late Map<String, String>? _intestazioni = widget.opzioni.intestazioni;
  late List<SorgenteStream> _alternative = widget.opzioni.alternative
      .where(
        (s) =>
            _web(s.url) ||
            _web(s.externalUrl) ||
            eTorrent(s.url) && _stato.torrent.pronto,
      )
      .toList();

  /// L'indirizzo aperto è quello del motore dei torrent.
  bool get _torrent => _stato.torrent.mio(_indirizzi[_indirizzo]);

  /// Aggiorna [_attesaTorrent] finché il video non parte.
  Timer? _sonda;
  String? _attesaTorrent;

  /// Da dove riprendere, anche passando all'indirizzo di riserva.
  Duration? _da;

  /// Quello che mpv sta aprendo; assente se l'esito è già noto.
  String? _aperto;

  /// Vero dall'apertura al primo avanzamento di un video in rete.
  late bool _apertura = _fuoriLibreria;
  Duration? _prima;
  File? _manifesto;
  Timer? _annuncio;
  late final AppLifecycleListener _uscita;

  /// Vero se Trakt e Simkl sanno che questo video è in riproduzione.
  bool _inOnda = false;
  bool _controlli = true;
  bool _pannello = false;

  /// Conta e salva ciò che si guarda; una per ogni video aperto.
  Registrazione? _registro;

  /// Il video è finito o sta cambiando: la posizione del player non vale.
  bool _conclusa = false;

  /// Il video è ridotto a un riquadro sopra le altre finestre.
  bool _riquadro = false;

  /// La diretta è ferma perché sta passando alla TV.
  bool _ceduta = false;

  /// Il torrent serve ancora alla TV: chiudendo il player non si ferma.
  bool _ceduto = false;
  String? _errore;
  Map<String, String> _metriche = {};

  Player? get _player => _motore?.player;

  Video? get _successivo {
    final i = widget.episodi.indexWhere((v) => v.id == _video?.id);
    return i < 0 || i + 1 >= widget.episodi.length
        ? null
        : widget.episodi[i + 1];
  }

  @override
  void initState() {
    super.initState();
    _stato.inVisione++;
    SchedulerBinding.instance.addTimingsCallback(_tempi.addAll);
    _uscita = AppLifecycleListener(
      onExitRequested: () async {
        await _segna().timeout(
          const Duration(seconds: 2),
          onTimeout: () {},
        );
        // Senza rete la pausa resta in coda: non si trattiene la chiusura.
        await _segnala(Fase.pausa)
            .timeout(const Duration(seconds: 2), onTimeout: () {});
        // mpv va fermato prima che sparisca la finestra in cui disegna.
        await _chiudiMotore().timeout(
          const Duration(seconds: 2),
          onTimeout: () {},
        );
        return AppExitResponse.exit;
      },
    );
    if (widget.opzioni.rapporto != null) {
      Timer(widget.opzioni.dopo, _scriviRapporto);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _avvia());
  }

  /// Crea il player e apre il video. Se il motore nativo non riesce a
  /// disegnare si ricomincia da soli con quello normale.
  Future<void> _avvia({Duration? da}) async {
    if (!mounted) return;
    await _stato.anteprima.sospendi(this);
    if (!mounted) return;
    final motore = MotoreVideo(_modo, opzioniMpv: widget.opzioni.mpv);
    _motore = motore;
    _ascolta(motore.player);
    try {
      await motore.prepara();
      if (!mounted) return;
      setState(() {});
      final video = _video;
      if (_diretta) {
        _guardia ??= Timer.periodic(
          const Duration(seconds: 1),
          (_) => _controllaDiretta(),
        );
        await _apriCanale();
        _mostraControlli();
        return;
      }
      if (video == null) {
        // Per gli stream degli addon, recupera la posizione salvata.
        _da = da;
        if (da == null) {
          final pos = await _salvata();
          if (!mounted || _motore != motore) return;
          if (pos != null) {
            _da = pos;
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('Riprendo da ${_formaPosizione(pos)}')),
            );
          }
        }
        await _apriIndirizzo(motore);
        if (!mounted || _motore != motore) return;
      } else {
        await (da == null
            ? _apriVideo(motore, video)
            : motore.apri(video.percorso, da: da));
        _controllo = Timer(const Duration(seconds: 5), () async {
          if (await motore.uscitaVideoAttiva() || !mounted) return;
          await _nonParte('Il video non si apre.');
        });
      }
      _salva ??= Timer.periodic(const Duration(seconds: 15), (_) => _segna());
      _mostraControlli();
    } catch (e) {
      if (mounted) await _nonParte('$e');
    }
  }

  /// Apre l'indirizzo corrente. Si comincia dal link dell'addon così com'è: se
  /// passa da un suo server, quello che contiene da solo viene rifiutato.
  Future<void> _apriIndirizzo(MotoreVideo motore) async {
    _controllo?.cancel();
    _muto?.cancel();
    _prima = null;
    _pezzi = PezziMancanti();
    final indirizzo = _indirizzi[_indirizzo];
    // Da un addon arrivano solo indirizzi web: un file o una cartella di rete
    // non si aprono mai, da qualunque strada vengano.
    if (widget.nome != null && !_web(indirizzo)) {
      await _fallito('Indirizzo non consentito.');
      return;
    }
    final leggero = await manifestoLeggero(indirizzo, _intestazioni);
    if (!mounted || _motore != motore) {
      _elimina(leggero);
      return;
    }
    _elimina(_manifesto);
    _manifesto = leggero;
    final aperto = _aperto = leggero?.path ?? indirizzo;
    await motore.apri(
      aperto,
      da: _da,
      intestazioni: _intestazioni,
      rete: _web(indirizzo),
      pazienza: Duration(seconds: _torrent ? 120 : 5),
    );
    // Se intanto è fallito ci pensa già qualcun altro.
    if (!mounted || _motore != motore || _aperto != aperto) return;
    // Dalla rete il primo fotogramma può tardare, ma un server muto si scopre
    // prima: mpv da solo lo aspetterebbe per tutto il tempo.
    if (_torrent) {
      _seguiTorrent();
    } else if (_web(indirizzo) && leggero == null) {
      _muto = Timer(const Duration(seconds: 5), () async {
        bool fermo() => mounted && _apertura && _aperto == aperto;
        if (!fermo() || await serverRisponde(indirizzo, _intestazioni)) return;
        if (!fermo() || motore.player.state.duration > Duration.zero) return;
        if (_indirizzo + 1 < _indirizzi.length) {
          await _apriRiserva();
        } else {
          await _fallito(serverMuto);
        }
      });
    }
    final attesa = Duration(
      seconds: _torrent
          ? 90
          : _web(indirizzo)
          ? 30
          : 5,
    );
    _controllo = Timer(attesa, () async {
      if (await motore.uscitaVideoAttiva()) return;
      if (!mounted || _motore != motore) return;
      // Con una durata il video è arrivato: è il motore che non lo disegna.
      if (!_web(indirizzo) || motore.player.state.duration > Duration.zero) {
        await _nonParte('Il video non si apre.');
      } else {
        await _spiega(motore);
      }
    });
  }

  void _seguiTorrent() {
    _sonda?.cancel();
    _sonda = Timer.periodic(const Duration(seconds: 1), (sonda) async {
      if (!_apertura) {
        sonda.cancel();
        _attesaTorrent = null;
        return;
      }
      final stato = await _stato.torrent.stato();
      if (mounted && _apertura && sonda.isActive && stato != null) {
        setState(() => _attesaTorrent = stato.testo);
      }
    });
  }

  /// L'indirizzo aperto non funziona: passa alla riserva, una volta sola.
  Future<void> _apriRiserva() async {
    final motore = _motore;
    if (motore == null) return;
    _aperto = null;
    _controllo?.cancel();
    _muto?.cancel();
    if (_indirizzo + 1 >= _indirizzi.length) return _spiega(motore);
    _indirizzo++;
    await _apriIndirizzo(motore);
  }

  Future<void> _spiega(MotoreVideo motore) async {
    _aperto = null;
    final motivo = _torrent
        ? await _stato.torrent.motivo()
        : await motivoDelFallimento(_indirizzi.first, _intestazioni);
    if (mounted && _motore == motore) await _fallito(motivo);
  }

  static void _elimina(File? manifesto) {
    try {
      manifesto?.parent.deleteSync(recursive: true);
    } on FileSystemException {
      // Resta tra i file temporanei, che Windows ripulisce.
    }
  }

  Future<void> _apriVideo(MotoreVideo motore, Video v) => motore.apri(
    v.percorso,
    da: v.posizioneMs > 0 && v.durataMs != _durataIgnota
        ? Duration(milliseconds: v.posizioneMs)
        : null,
    percento: v.posizioneMs > 0 ? v.posizioneMs * 100 / v.durataMs : null,
  );

  Future<void> _apriCanale() async {
    final c = _canale!;
    _riprova?.cancel();
    _ultima = Duration.zero;
    _ferma = 0;
    _regolare = 0;
    _connessione = true;
    if (mounted) setState(() => _errore = null);
    final (:vpn, :proxy) = _stato.via(c, prova: _provaVpn);
    _conVpn = vpn;
    if (_conVpn && proxy == null) {
      // Mai in diretta di nascosto.
      await _motore?.player.stop();
      if (!mounted) return;
      setState(() {
        _connessione = false;
        _errore =
            'La VPN non è collegata: controllala nelle Impostazioni.\n'
            'Premi Invio per riprovare.';
      });
      return;
    }
    // Prima il link della lista; a ogni nuovo tentativo si alterna con quello
    // che contiene, se c'è.
    final indirizzi = indirizziDaProvare(c.indirizzo);
    final indirizzoFinale = indirizzi[_tentativi % indirizzi.length];

    await _motore?.apriDiretta(
      indirizzoFinale,
      agente: c.agente,
      provenienza: c.provenienza,
      proxy: proxy,
    );
  }

  /// Una volta al secondo: se il tempo non avanza la diretta si è fermata.
  Future<void> _controllaDiretta() async {
    final motore = _motore;
    if (motore == null ||
        _ceduta ||
        (_riprova?.isActive ?? false) ||
        _errore != null) {
      return;
    }
    final stato = motore.player.state;
    if (stato.position != _ultima) {
      // Al primo avvio la posizione può saltare: conta che continui.
      if (_connessione && _ultima > Duration.zero) {
        if (!_partita) {
          _stato.visto(_canale!);
          _stato.canaleRiuscito(_canale!, vpn: _conVpn);
        }
        _partita = true;
        setState(() => _connessione = false);
        _mostraControlli();
        if (stato.width != null && !await motore.uscitaVideoAttiva()) {
          if (mounted) await _nonParte('Il video non si apre.');
          return;
        }
      }
      _ultima = stato.position;
      _ferma = 0;
      if (++_regolare == 15) _tentativi = 0;
      return;
    }
    // In pausa è normale che non avanzi.
    if (!stato.playing && !_connessione) return;
    _regolare = 0;
    if (++_ferma >= 20) _riconnetti();
  }

  /// Riapre il canale aspettando un po' di più a ogni tentativo.
  void _riconnetti() {
    if (!mounted || _ceduta || (_riprova?.isActive ?? false)) return;
    // Un canale mai partito di solito è spento: si insiste meno.
    final attese = _partita ? const [1, 2, 4, 8, 15] : const [1, 3];
    if (_tentativi >= attese.length) {
      if (!_partita && !_conVpn && _stato.vpn.proxy != null) {
        _provaVpn = true;
        _tentativi = 0;
        unawaited(_apriCanale());
        return;
      }
      final limiti = _canale!.nota.contains('alcuni paesi')
          ? ' La lista lo indica visibile solo in alcuni paesi.'
          : '';
      setState(() {
        _connessione = false;
        _errore =
            'Il canale non risponde.$limiti\n'
            'Premi Invio per riprovare o le frecce per cambiare canale.';
      });
      _mostraControlli();
      return;
    }
    setState(() => _connessione = true);
    _riprova = Timer(Duration(seconds: attese[_tentativi++]), () {
      unawaited(_apriCanale());
    });
  }

  void _cambiaCanale(int verso) {
    final elenco = widget.canali;
    final i = elenco.indexWhere((c) => c.id == _canale?.id);
    if (i < 0 || elenco.length < 2) return;
    _canale = elenco[(i + verso) % elenco.length];
    _tentativi = 0;
    _partita = false;
    _provaVpn = false;
    unawaited(_apriCanale());
    unawaited(_leggiCanale());
    _mostraControlli();
  }

  /// Preferito e programma possono essere cambiati da quando si è aperta la
  /// pagina.
  Future<void> _leggiCanale() async {
    final id = _canale!.id;
    _preferito = _canale!.preferito;
    final trovati = (await _stato.studio.canali()).where((c) => c.id == id);
    if (!mounted || trovati.isEmpty || _canale?.id != id) return;
    setState(() {
      _canale = trovati.first;
      _preferito = trovati.first.preferito;
    });
  }

  Future<void> _alternaPreferito() async {
    final canale = _canale;
    if (canale == null) return;
    setState(() => _preferito = !_preferito);
    _mostraControlli();
    await _stato.preferisci(canale, _preferito);
  }

  /// Invio e spazio: pausa, oppure nuovo tentativo se il canale non risponde.
  void _pausaORiprova() {
    if (_diretta && _errore != null) {
      _tentativi = 0;
      _provaVpn = false;
      unawaited(_apriCanale());
    } else if (_fuoriLibreria && _errore != null) {
      unawaited(_fallito(_errore!));
    } else {
      _azione((p) => p.playOrPause());
    }
  }

  void _ascolta(Player player) {
    _ascolti.addAll([
      // Molti sono tentativi falliti e recuperati (es. hwdec): non bloccanti.
      player.stream.error.listen((e) {
        _avvisi.add(e);
        // L'indirizzo di un canale può contenere le credenziali.
        if (!_diretta && !_web(widget.opzioni.sorgente)) debugPrint('mpv: $e');
        if (_diretta && e.startsWith('Failed to open')) _riconnetti();
        final aperto = _aperto;
        if (_apertura && aperto != null && aperturaFallita(e, aperto)) {
          unawaited(_apriRiserva());
        } else if (_fuoriLibreria && _pezzi.conta(e)) {
          unawaited(_danneggiato());
        }
      }),
      player.stream.position.listen((p) {
        if (!_apertura || p <= Duration.zero) return;
        // La prima può essere solo il punto di ripresa: conta che cambi.
        if ((_prima ??= p) == p) return;
        setState(() => _apertura = false);
        // Letto una volta, non serve più.
        _elimina(_manifesto);
      }),
      player.stream.playing.listen((attivo) {
        if (!attivo) _segna();
        _conta(player);
        _mostraControlli();
        _annuncia();
      }),
      player.stream.buffering.listen((_) => _conta(player)),
      player.stream.duration.listen((_) => _annuncia()),
      player.stream.videoParams.listen((_) {
        // Un altro canale può avere altre proporzioni.
        if (_riquadro) unawaited(_riduci());
      }),
      player.stream.completed.listen((finito) {
        if (!finito) return;
        // Una diretta non finisce: si è interrotta.
        if (_diretta) {
          _riconnetti();
        } else if (_web(widget.opzioni.sorgente) &&
            // Senza una durata non si può dire: se andava, è finito.
            (_apertura || player.state.duration > Duration.zero) &&
            !arrivatoInFondo(player.state.position, player.state.duration)) {
          unawaited(_interrotto());
        } else {
          unawaited(_finito());
        }
      }),
    ]);
  }

  Future<void> _nonParte(String motivo) async {
    if (_modo == Motore.nativo) {
      debugPrint('Motore nativo non riuscito ($motivo): passo alla texture.');
      final posizione = _player?.state.position;
      _modo = Motore.texture;
      await _chiudiMotore();
      if (mounted) {
        await _avvia(da: posizione == Duration.zero ? null : posizione);
      }
      return;
    }

    if (_fuoriLibreria) {
      await _fallito(motivo);
      return;
    }
    setState(() => _errore = [motivo, ..._avvisi.take(4)].join('\n'));
  }

  /// Lo stream ha smesso di arrivare prima della fine.
  Future<void> _interrotto() async {
    if (_apertura) {
      // Se l'errore è già arrivato, della riserva si occupa qualcun altro.
      if (_aperto != null) await _apriRiserva();
      return;
    }
    final motore = _motore;
    final punto = _player?.state.position;
    await _segna();
    _da = punto;
    // Se il server tace può essere caduta la rete: cambiare non servirebbe.
    final cambia =
        !_torrent && await serverRisponde(_indirizzi.first, _intestazioni);
    final motivo = _torrent
        ? await _stato.torrent.motivo()
        : 'Lo stream si è interrotto: il server non manda più dati.';
    if (_motore == motore) await _fallito(motivo, cambia: cambia);
  }

  /// I pezzi che mancano nello stream aperto.
  var _pezzi = PezziMancanti();

  /// Sul server mancano dei pezzi: si cambia sorgente, se ce n'è un'altra.
  /// Altrimenti meglio un video con qualche salto che nessun video.
  Future<void> _danneggiato() async {
    if (_chiede || _torrent || prossimaDaSola(_alternative) == null) return;
    final motore = _motore;
    // Senza rete mancano i pezzi di qualunque sorgente.
    if (!await serverRisponde(_indirizzi.first, _intestazioni)) return;
    if (!mounted || _motore != motore) return;
    if (!_apertura) {
      _da = _player?.state.position;
      await _segna();
      if (!mounted || _motore != motore) return;
    }
    await _fallito('Il video è danneggiato: sul server mancano dei pezzi.');
  }

  bool _chiede = false;

  /// L'ultima sorgente scelta tra le alternative.
  SorgenteStream? _scelta;

  /// Lo stream in rete non va: passa alla sorgente successiva o, se non ce ne
  /// sono o [cambia] è falso, lo dice e lascia decidere. Da solo non riprova
  /// mai lo stesso indirizzo.
  Future<void> _fallito(String motivo, {bool cambia = true}) async {
    if (!mounted || _chiede) return;
    _controllo?.cancel();
    _muto?.cancel();
    _aperto = null;
    final altra = cambia && !eTorrent(_scelta?.url) && !_torrent
        ? prossimaDaSola(_alternative)
        : null;
    if (altra != null) {
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(
          SnackBar(content: Text('$motivo Provo la sorgente successiva…')),
        );
      // Finché il motore si chiude possono arrivare altri suoi errori.
      _chiede = true;
      await _chiudiMotore();
      _chiede = false;
      if (mounted) await _riprovaCon(altra);
      return;
    }
    setState(() {
      _apertura = false;
      _errore = motivo;
    });
    // Altrimenti potrebbe partire più tardi, sotto al messaggio.
    unawaited(_player?.stop());
    _chiede = true;
    final scelta = await showDialog<_DopoErrore>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Stream non disponibile'),
        content: Text(motivo),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Chiudi'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, _DopoErrore.riprova),
            child: const Text('Riprova'),
          ),
          if (_alternative.isNotEmpty)
            TextButton(
              autofocus: true,
              onPressed: () => Navigator.pop(ctx, _DopoErrore.altro),
              child: const Text('Prova un altro'),
            ),
        ],
      ),
    );
    _chiede = false;
    if (!mounted) return;
    switch (scelta) {
      case _DopoErrore.riprova:
        await _riapri();
      case _DopoErrore.altro:
        final s = await showDialog<SorgenteStream>(
          context: context,
          builder: (_) => _SceltaAlternativa(alternative: _alternative),
        );
        if (s != null && mounted) await _riprovaCon(s);
      case null:
    }
  }

  /// Ricomincia dal primo indirizzo con un motore nuovo.
  Future<void> _riapri() async {
    setState(() {
      _errore = null;
      _apertura = true;
      _indirizzo = 0;
    });
    _avvisi.clear();
    await _chiudiMotore();
    if (_torrent) {
      // Il motore può essersi chiuso insieme alla VPN: il link cambia.
      try {
        final link = await _stato.torrent.riapri();
        if (!mounted) return unawaited(_stato.torrent.ferma(link));
        _indirizzi = [link];
      } on String catch (motivo) {
        return _fallito(motivo);
      }
    }
    // Si riparte da dove si era, anche se la registrazione è in pausa.
    final da = _da;
    await _avvia(da: da != null && da > const Duration(seconds: 5) ? da : null);
  }

  /// Passa a uno stream alternativo.
  Future<void> _riprovaCon(SorgenteStream s) async {
    if (eTorrent(s.url) && !await accettaTorrent(context) || !mounted) return;
    final prima = _indirizzi.first;
    _scelta = s;
    setState(() {
      _errore = null;
      _apertura = true;
      _alternative = [
        for (final a in _alternative)
          if (!identical(a, s)) a,
      ];
    });
    final FlussoEstratto? flusso;
    try {
      flusso = await risolviSorgente(s, torrent: _stato.torrent.apri);
    } on String catch (motivo) {
      return _fallito(motivo);
    }
    // Un torrent nuovo ha già preso il posto di quello di prima.
    if (!mounted) return unawaited(_stato.torrent.ferma(flusso?.indirizzo));
    unawaited(_stato.torrent.ferma(prima));
    if (flusso == null) {
      await _fallito('Questa sorgente non ha risposto.');
      return;
    }
    _indirizzi = indirizziDaProvare(flusso.indirizzo);
    _intestazioni = flusso.intestazioni;
    await _riapri();
  }

  static bool _web(String? indirizzo) {
    final l = indirizzo?.toLowerCase() ?? '';
    return l.startsWith('http://') || l.startsWith('https://');
  }

  Future<void> _chiudiMotore() async {
    _controllo?.cancel();
    _muto?.cancel();
    for (final a in _ascolti) {
      unawaited(a.cancel());
    }
    _ascolti.clear();
    final motore = _motore;
    _motore = null;
    if (mounted) setState(() {});
    final manifesto = _manifesto;
    _manifesto = null;
    await motore?.chiudi();
    _elimina(manifesto);
  }

  /// La registrazione di ciò che si guarda, o null se non si può ricordare.
  Registrazione? get _registra {
    final video = _video;
    if (video == null && widget.opera == null) return null;
    return _registro ??= Registrazione(
      _stato.studio,
      video: video?.id,
      opera: video == null ? widget.opera : null,
    );
  }

  void _conta(Player player) => _registra?.scorre(
    player.state.playing && !player.state.buffering && !_conclusa,
  );

  /// Dove si era arrivati nello stream, se conviene riprendere.
  Future<Duration?> _salvata() async {
    final opera = widget.opera;
    if (opera == null) return null;
    try {
      final v = await _stato.studio.visione(opera: opera);
      final p = Duration(milliseconds: v?.posizioneMs ?? 0);
      return p > const Duration(seconds: 5) ? p : null;
    } catch (e) {
      debugPrint('Punto non letto: $e');
      return null;
    }
  }

  /// Conserva il punto di visione; termina a salvataggio avvenuto.
  Future<void> _segna({bool finito = false}) async {
    final stato = _player?.state;
    if (stato == null || _conclusa) return;
    final posizione = finito ? stato.duration : stato.position;
    if (posizione <= Duration.zero || stato.duration <= Duration.zero) return;
    await _registra?.salva(posizione, stato.duration);
  }

  /// Minuti e secondi, o ore quando serve: per gli avvisi di ripresa.
  String _formaPosizione(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes.remainder(60);
    final s = d.inSeconds.remainder(60);
    String due(int n) => n.toString().padLeft(2, '0');
    return h > 0 ? '$h:${due(m)}:${due(s)}' : '${due(m)}:${due(s)}';
  }

  /// Dice a Trakt e Simkl che la riproduzione è partita o in pausa. Aspetta
  /// un secondo: conta lo stato finale, non ogni tocco, e nel frattempo mpv ha
  /// la posizione vera.
  void _annuncia() {
    _annuncio?.cancel();
    _annuncio = Timer(const Duration(seconds: 1), () {
      final stato = _player?.state;
      if (stato == null || stato.duration <= Duration.zero) return;
      if (stato.playing != _inOnda) {
        unawaited(_segnala(stato.playing ? Fase.inizio : Fase.pausa));
      }
    });
  }

  Future<void> _segnala(Fase fase) async {
    final video = _video;
    final stato = _player?.state;
    if (video == null || stato == null) return;
    if (fase != Fase.inizio && !_inOnda) return;
    _inOnda = fase == Fase.inizio;
    await _stato.segnala(
      video,
      fase,
      fase == Fase.fine ? stato.duration : stato.position,
      stato.duration,
    );
  }

  Future<void> _finito() async {
    unawaited(_segna(finito: true));
    _conclusa = true;
    unawaited(_segnala(Fase.fine));
    if (_successivo != null) {
      await _passaAlSuccessivo();
    } else if (mounted && (widget.video ?? widget.nome) != null) {
      Navigator.pop(context);
    }
  }

  Future<void> _passaAlSuccessivo() async {
    final prossimo = _successivo;
    if (prossimo == null) return;
    unawaited(_segna());
    unawaited(_segnala(Fase.pausa));
    // Finché non si apre il prossimo, il player ha ancora la vecchia posizione.
    _conclusa = true;
    _registro?.scorre(false);
    _registro = null;
    setState(() => _video = prossimo);
    final motore = _motore;
    if (motore != null) await _apriVideo(motore, prossimo);
    _conclusa = false;
    if (mounted && motore != null) _conta(motore.player);
  }

  Future<void> _scriviRapporto() async {
    double p95(Iterable<Duration> valori) {
      final v = valori.map((d) => d.inMicroseconds / 1000).toList()..sort();
      return v.isEmpty
          ? 0
          : v[(v.length * 0.95).floor().clamp(0, v.length - 1)];
    }

    final rapporto = {
      ...?await _motore?.metriche(),
      'errore': _errore,
      'avvisi': _avvisi,
      'flutter-frame': _tempi.length,
      'flutter-build-p95-ms': p95(_tempi.map((t) => t.buildDuration)),
      'flutter-raster-p95-ms': p95(_tempi.map((t) => t.rasterDuration)),
    };
    await File(widget.opzioni.rapporto!)
        .writeAsString(const JsonEncoder.withIndent('  ').convert(rapporto));
  }

  Timer? _misura;
  void _alternaPannello() {
    setState(() => _pannello = !_pannello);
    _misura?.cancel();
    if (!_pannello) return;
    _misura = Timer.periodic(const Duration(seconds: 1), (_) async {
      final m = await _motore?.metriche();
      if (mounted && m != null) setState(() => _metriche = m);
    });
  }

  void _mostraControlli() {
    if (!mounted) return;
    // La guida va avanti mentre si guarda.
    if (_diretta && !_controlli) unawaited(_leggiCanale());
    _nascondi?.cancel();
    if (!_controlli) setState(() => _controlli = true);
    _nascondi = Timer(const Duration(seconds: 3), () {
      final attivo = _player?.state.playing ?? false;
      if (mounted && attivo && _errore == null) {
        setState(() => _controlli = false);
      }
    });
  }

  void _azione(FutureOr<void> Function(Player player) azione) {
    final player = _player;
    if (player == null) return;
    azione(player);
    _mostraControlli();
  }

  void _sposta(int secondi) => _azione((p) {
    var meta = p.state.position + Duration(seconds: secondi);
    if (meta < Duration.zero) meta = Duration.zero;
    if (meta > p.state.duration) meta = p.state.duration;
    return p.seek(meta);
  });

  void _volume(double delta) =>
      _azione((p) => p.setVolume((p.state.volume + delta).clamp(0, 100)));

  Future<void> _schermoIntero() async {
    await MotoreVideo.impostaSchermoIntero(!MotoreVideo.schermoIntero);
    if (mounted) setState(() {});
  }

  /// Riduce la finestra, o ne aggiorna le proporzioni.
  Future<void> _riduci() async {
    final v = _player?.state.videoParams;
    final (l, a) = (v?.dw ?? 0, v?.dh ?? 0);
    final noto = l > 0 && a > 0;
    await MotoreVideo.apriRiquadro(
      noto ? l : 16,
      noto ? a : 9,
      area: _stato.preferenze.riquadro,
    );
    if (mounted) setState(() => _riquadro = MotoreVideo.riquadro);
  }

  Future<void> _ingrandisci() async {
    await MotoreVideo.chiudiRiquadro();
    if (mounted) setState(() => _riquadro = false);
    _mostraControlli();
  }

  Future<void> _trascina(int bordo) async {
    final area = await MotoreVideo.trascinaRiquadro(bordo);
    if (_riquadro && area.length == 4) _stato.preferenze.riquadro = area;
  }

  /// Chiude il video dal riquadro. Alla finestra pensa [dispose].
  Future<void> _chiudi() async {
    if (!Navigator.canPop(context)) {
      await _player?.pause();
      await MotoreVideo.chiudiRiquadro(nascondi: true);
      if (mounted) setState(() => _riquadro = false);
      return;
    }
    Navigator.pop(context);
  }

  /// Passa il video alla TV e chiude il player: i comandi restano in fondo
  /// alla finestra di Studio.
  Future<void> _trasmetti() async {
    final player = _player;
    if (player == null) return;
    final andava = player.state.playing;
    if (!_diretta) await player.pause();
    if (!mounted) return;
    final sullaTv = await scegliTv(context, (dove) async {
      final canale = _canale;
      final prova = _provaVpn;
      final Contenuto cosa;
      if (canale != null) {
        // Alcuni server accettano un solo collegamento per volta.
        _ceduta = true;
        _riprova?.cancel();
        await player.stop();
        cosa = Contenuto.canale(canale, () => _stato.via(canale, prova: prova));
      } else if (_video != null) {
        cosa = Contenuto.video(_video!, _nome, da: player.state.position);
      } else {
        // Stream di un addon: la TV lo prende dal PC, con le sue intestazioni.
        cosa = Contenuto.indirizzo(
          _indirizzi[_indirizzo],
          _nome,
          da: player.state.position,
          intestazioni: _intestazioni,
          opera: widget.opera,
        );
      }
      await _stato.trasmissione.avvia(dove, cosa);
    });
    if (!mounted) {
      return;
    }
    if (sullaTv) {
      if (_fuoriLibreria && _torrent) {
        _ceduto = true;
        _stato.torrentAllaTv(_indirizzi[_indirizzo]);
      }
      Navigator.pop(context);
      return;
    }
    // Annullato mentre si collegava.
    await _stato.trasmissione.ferma();
    if (_ceduta) {
      _ceduta = false;
      _tentativi = 0;
      await _apriCanale();
    } else if (andava) {
      await player.play();
    }
  }

  void _indietro() {
    if (_riquadro) {
      unawaited(_ingrandisci());
    } else if (MotoreVideo.schermoIntero) {
      unawaited(_schermoIntero());
    } else {
      Navigator.maybePop(context);
    }
  }

  Future<void> _sottotitoli() => _scegliTraccia<SubtitleTrack>(
    titolo: 'Sottotitoli',
    tracce: (p) => p.state.tracks.subtitle,
    attuale: (p) => p.state.track.subtitle,
    imposta: (p, t) => p.setSubtitleTrack(t),
    nome: (t, i) => _nomeTraccia(t.id, t.title, t.language, i),
  );

  Future<void> _audio() => _scegliTraccia<AudioTrack>(
    titolo: 'Audio',
    tracce: (p) => p.state.tracks.audio,
    attuale: (p) => p.state.track.audio,
    imposta: (p, t) => p.setAudioTrack(t),
    nome: (t, i) => _nomeTraccia(t.id, t.title, t.language, i),
  );

  static String _nomeTraccia(String id, String? titolo, String? lingua, int i) {
    if (id == 'auto') return 'Automatico';
    if (id == 'no') return 'Disattivato';
    final nome = [?lingua?.toUpperCase(), ?titolo].join(' · ');
    return nome.isEmpty ? 'Traccia $i' : nome;
  }

  Future<void> _scegliTraccia<T>({
    required String titolo,
    required List<T> Function(Player) tracce,
    required T Function(Player) attuale,
    required Future<void> Function(Player, T) imposta,
    required String Function(T, int) nome,
  }) async {
    final player = _player;
    if (player == null) return;
    final elenco = tracce(player);
    final scelta = await showDialog<T>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(titolo),
        children: [
          for (final (i, t) in elenco.indexed)
            ListTile(
              autofocus: t == attuale(player),
              selected: t == attuale(player),
              title: Text(nome(t, i - 1)),
              onTap: () => Navigator.pop(context, t),
            ),
        ],
      ),
    );
    if (scelta != null) await imposta(player, scelta);
  }

  @override
  void dispose() {
    _guardia?.cancel();
    _riprova?.cancel();
    if (!_diretta) {
      final stato = _stato;
      final stream = widget.opera != null;
      // Le pagine si aggiornano solo a salvataggio avvenuto.
      unawaited(
        _segna()
            .then((_) => _registro?.salvato)
            .whenComplete(() => stato.attivitaCambiata(completa: stream)),
      );
    }
    unawaited(_segnala(Fase.pausa));
    _annuncio?.cancel();
    _uscita.dispose();
    _stato.inVisione--;
    _stato.anteprima.riprendi(this);
    SchedulerBinding.instance.removeTimingsCallback(_tempi.addAll);
    _nascondi?.cancel();
    _salva?.cancel();
    _misura?.cancel();
    _controllo?.cancel();
    _muto?.cancel();
    for (final a in _ascolti) {
      unawaited(a.cancel());
    }
    unawaited(
      _riquadro
          ? MotoreVideo.chiudiRiquadro(nascondi: true)
          : MotoreVideo.impostaSchermoIntero(false),
    );
    _sonda?.cancel();
    if (_fuoriLibreria && !_ceduto) {
      unawaited(_stato.torrent.ferma(_indirizzi[_indirizzo]));
    }
    final manifesto = _manifesto;
    unawaited(_motore?.chiudi().whenComplete(() => _elimina(manifesto)));
    super.dispose();
  }

  String get _nome {
    final canale = _canale;
    if (canale != null) return canale.nome;
    final v = _video;
    final titolo =
        widget.titolo?.titolo ??
        widget.nome ??
        v?.nome ??
        widget.opzioni.sorgente!.split(Platform.pathSeparator).last;
    return v?.episodio == null ? titolo : '$titolo · ${siglaEpisodio(v!)}';
  }

  @override
  Widget build(BuildContext context) {
    final player = _player;
    final controller = _motore?.controller;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.space): _pausaORiprova,
        const SingleActivator(LogicalKeyboardKey.enter): _pausaORiprova,
        const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
            _diretta ? _cambiaCanale(1) : _sposta(10),
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
            _diretta ? _cambiaCanale(-1) : _sposta(-10),
        if (_diretta) ...{
          const SingleActivator(LogicalKeyboardKey.pageUp): () =>
              _cambiaCanale(1),
          const SingleActivator(LogicalKeyboardKey.pageDown): () =>
              _cambiaCanale(-1),
          const SingleActivator(LogicalKeyboardKey.keyP): _alternaPreferito,
        },
        const SingleActivator(LogicalKeyboardKey.arrowUp): () => _volume(5),
        const SingleActivator(LogicalKeyboardKey.arrowDown): () => _volume(-5),
        const SingleActivator(LogicalKeyboardKey.keyR): _riquadro
            ? _ingrandisci
            : _riduci,
        const SingleActivator(LogicalKeyboardKey.keyF): _riquadro
            ? _ingrandisci
            : _schermoIntero,
        // Nel riquadro le finestre di scelta non ci stanno.
        if (!_riquadro) ...{
          const SingleActivator(LogicalKeyboardKey.keyS): _sottotitoli,
          const SingleActivator(LogicalKeyboardKey.keyA): _audio,
          const SingleActivator(LogicalKeyboardKey.keyI): _alternaPannello,
        },
        const SingleActivator(LogicalKeyboardKey.keyN): _passaAlSuccessivo,
        const SingleActivator(LogicalKeyboardKey.escape): _indietro,
      },
      child: Focus(
        autofocus: true,
        child: MouseRegion(
          cursor: _controlli ? MouseCursor.defer : SystemMouseCursors.none,
          onHover: (_) => _mostraControlli(),
          child: Scaffold(
            backgroundColor: _modo == Motore.nativo && _errore == null
                ? Colors.transparent
                : Colors.black,
            body: Stack(
              fit: StackFit.expand,
              children: [
                if (controller != null)
                  mkv.Video(
                    controller: controller,
                    controls: mkv.NoVideoControls,
                    // I sottotitoli li disegna già mpv.
                    subtitleViewConfiguration:
                        const mkv.SubtitleViewConfiguration(visible: false),
                  ),
                if (!_riquadro)
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: _pausaORiprova,
                    onDoubleTap: _schermoIntero,
                  ),
                if (_pannello && !_riquadro)
                  _PannelloMetriche(metriche: _metriche),
                if ((_diretta ? _connessione : _apertura) && _errore == null)
                  Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      spacing: 16,
                      children: [
                        const CircularProgressIndicator(),
                        if (_attesaTorrent case final testo?) Text(testo),
                      ],
                    ),
                  ),
                if (_errore != null)
                  Center(
                    child: Text(
                      _errore!,
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: _riquadro ? 12 : 18),
                    ),
                  ),
                if (_riquadro)
                  ComandiRiquadro(
                    visibili: _controlli,
                    riproduzione: player?.stream.playing,
                    inRiproduzione: player?.state.playing ?? false,
                    pausa: _pausaORiprova,
                    ingrandisci: _ingrandisci,
                    chiudi: _chiudi,
                    trascina: _trascina,
                  )
                else
                  IgnorePointer(
                    ignoring: !_controlli,
                    child: AnimatedOpacity(
                      opacity: _controlli ? 1 : 0,
                      duration: const Duration(milliseconds: 200),
                      // La tastiera ha le sue scorciatoie: il focus resta al video.
                      child: ExcludeFocus(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            _Testata(
                              nome: _nome,
                              indietro:
                                  widget.opzioni.sorgente == null ||
                                      widget.nome != null
                                  ? _indietro
                                  : null,
                            ),
                            if (player != null)
                              _Comandi(
                                player: player,
                                canale: _canale,
                                preferito: _preferito,
                                cambiaCanale: widget.canali.length > 1
                                    ? _cambiaCanale
                                    : null,
                                alternaPreferito: _alternaPreferito,
                                successivo: _successivo == null
                                    ? null
                                    : _passaAlSuccessivo,
                                audio: _audio,
                                sottotitoli: _sottotitoli,
                                // Libreria, canali e stream di rete.
                                trasmetti: _diretta ||
                                        _video != null ||
                                        widget.opzioni.sorgente != null
                                ? _trasmetti
                                : null,
                                riquadro: _riduci,
                                schermoIntero: _schermoIntero,
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Testata extends StatelessWidget {
  const _Testata({required this.nome, this.indietro});

  final String nome;
  final VoidCallback? indietro;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: const BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.bottomCenter,
        end: Alignment.topCenter,
        colors: [Color(0x00000000), Color(0xCC000000)],
      ),
    ),
    child: Padding(
      padding: const EdgeInsets.fromLTRB(12, 12, 24, 40),
      child: Row(
        spacing: 12,
        children: [
          if (indietro != null)
            IconButton(
              tooltip: 'Indietro',
              onPressed: indietro,
              icon: const Icon(Icons.arrow_back),
            ),
          Expanded(
            child: Text(
              nome,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.titleLarge,
            ),
          ),
        ],
      ),
    ),
  );
}

class _Comandi extends StatelessWidget {
  const _Comandi({
    required this.player,
    required this.canale,
    required this.preferito,
    required this.cambiaCanale,
    required this.alternaPreferito,
    required this.successivo,
    required this.audio,
    required this.sottotitoli,
    required this.trasmetti,
    required this.riquadro,
    required this.schermoIntero,
  });

  final Player player;
  final Canale? canale;
  final bool preferito;
  final ValueChanged<int>? cambiaCanale;
  final VoidCallback alternaPreferito;
  final VoidCallback? successivo;
  final VoidCallback audio;
  final VoidCallback sottotitoli;
  final VoidCallback? trasmetti;
  final VoidCallback riquadro;
  final VoidCallback schermoIntero;

  /// Al posto della barra di avanzamento: una diretta non si scorre.
  List<Widget> _dalVivo(BuildContext context, Canale c) => [
    if (cambiaCanale != null) ...[
      IconButton(
        tooltip: 'Canale precedente (←)',
        onPressed: () => cambiaCanale!(-1),
        icon: const Icon(Icons.skip_previous),
      ),
      IconButton(
        tooltip: 'Canale successivo (→)',
        onPressed: () => cambiaCanale!(1),
        icon: const Icon(Icons.skip_next),
      ),
    ],
    const SizedBox(width: 8),
    const Icon(Icons.circle, size: 10, color: Colors.red),
    const SizedBox(width: 6),
    const Text('IN DIRETTA'),
    const SizedBox(width: 16),
    Expanded(
      child: Text(
        [
          if (c.ora case final p?)
            '${orario(p.inizio)}–${orario(p.fine)}  ${p.titolo}',
          if (c.dopo case final p?) 'Poi alle ${orario(p.inizio)}: ${p.titolo}',
        ].join('   ·   '),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    ),
    IconButton(
      tooltip: preferito
          ? 'Togli dai preferiti (P)'
          : 'Aggiungi ai preferiti (P)',
      onPressed: alternaPreferito,
      icon: Icon(preferito ? Icons.star : Icons.star_border),
    ),
  ];

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: const BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Color(0x00000000), Color(0xCC000000)],
      ),
    ),
    child: Padding(
      padding: const EdgeInsets.fromLTRB(16, 48, 16, 12),
      child: StreamBuilder<Duration>(
        stream: player.stream.position,
        builder: (context, _) {
          final durata = player.state.duration;
          final posizione = player.state.position;
          final massimo = durata.inMilliseconds.toDouble();
          // Lo Slider occupa tutta l'altezza disponibile: va limitato.
          return SizedBox(
            height: 48,
            child: Row(
              children: [
                IconButton(
                  tooltip: 'Riproduci o metti in pausa (spazio)',
                  onPressed: player.playOrPause,
                  icon: StreamBuilder<bool>(
                    stream: player.stream.playing,
                    initialData: player.state.playing,
                    builder: (context, s) =>
                        Icon(s.data! ? Icons.pause : Icons.play_arrow),
                  ),
                ),
                if (successivo != null)
                  IconButton(
                    tooltip: 'Episodio successivo (N)',
                    onPressed: successivo,
                    icon: const Icon(Icons.skip_next),
                  ),
                if (canale != null)
                  ..._dalVivo(context, canale!)
                else ...[
                  Text(formattaTempo(posizione)),
                  Expanded(
                    child: Slider(
                      max: massimo > 0 ? massimo : 1,
                      value: posizione.inMilliseconds
                          .clamp(0, massimo > 0 ? massimo : 1)
                          .toDouble(),
                      onChanged: massimo > 0
                          ? (v) =>
                                player.seek(Duration(milliseconds: v.round()))
                          : null,
                    ),
                  ),
                  Text(formattaTempo(durata)),
                ],
                IconButton(
                  tooltip: 'Audio (A)',
                  onPressed: audio,
                  icon: const Icon(Icons.audiotrack),
                ),
                IconButton(
                  tooltip: 'Sottotitoli (S)',
                  onPressed: sottotitoli,
                  icon: const Icon(Icons.subtitles_outlined),
                ),
                if (trasmetti != null)
                  IconButton(
                    tooltip: 'Trasmetti alla TV',
                    onPressed: trasmetti,
                    icon: const Icon(Icons.cast),
                  ),
                IconButton(
                  tooltip: 'Riquadro in primo piano (R)',
                  onPressed: riquadro,
                  icon: const Icon(Icons.picture_in_picture_alt),
                ),
                IconButton(
                  tooltip: 'Schermo intero (F)',
                  onPressed: schermoIntero,
                  icon: const Icon(Icons.fullscreen),
                ),
              ],
            ),
          );
        },
      ),
    ),
  );
}

/// Comandi del video ridotto a riquadro. La finestra non ha cornice: si sposta
/// e si ridimensiona da qui.
class ComandiRiquadro extends StatelessWidget {
  const ComandiRiquadro({
    super.key,
    required this.visibili,
    required this.riproduzione,
    required this.inRiproduzione,
    required this.pausa,
    required this.ingrandisci,
    required this.chiudi,
    required this.trascina,
  });

  final bool visibili;
  final Stream<bool>? riproduzione;
  final bool inRiproduzione;
  final VoidCallback pausa;
  final VoidCallback ingrandisci;
  final VoidCallback chiudi;

  /// Riceve il bordo preso, come WMSZ_* di Windows, o zero per spostare.
  final ValueChanged<int> trascina;

  Widget _bordo(
    int bordo,
    MouseCursor cursore, {
    double? sinistra,
    double? alto,
    double? destra,
    double? basso,
    double? larghezza,
    double? altezza,
  }) => Positioned(
    left: sinistra,
    top: alto,
    right: destra,
    bottom: basso,
    width: larghezza,
    height: altezza,
    child: MouseRegion(
      cursor: cursore,
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (_) => trascina(bordo),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      GestureDetector(
        behavior: HitTestBehavior.opaque,
        onPanStart: (_) => trascina(0),
        onDoubleTap: ingrandisci,
      ),
      IgnorePointer(
        ignoring: !visibili,
        child: AnimatedOpacity(
          opacity: visibili ? 1 : 0,
          duration: const Duration(milliseconds: 200),
          child: ExcludeFocus(
            child: Stack(
              children: [
                const Positioned.fill(
                  child: IgnorePointer(
                    child: ColoredBox(color: Color(0x66000000)),
                  ),
                ),
                Align(
                  alignment: Alignment.topLeft,
                  child: IconButton(
                    tooltip: 'Torna alla finestra (R)',
                    onPressed: ingrandisci,
                    icon: const Icon(Icons.open_in_full, size: 20),
                  ),
                ),
                Align(
                  alignment: Alignment.topRight,
                  child: IconButton(
                    tooltip: 'Chiudi il video',
                    onPressed: chiudi,
                    icon: const Icon(Icons.close, size: 20),
                  ),
                ),
                Center(
                  child: StreamBuilder<bool>(
                    stream: riproduzione,
                    initialData: inRiproduzione,
                    builder: (context, s) => IconButton(
                      tooltip: s.data! ? 'Pausa' : 'Riproduci',
                      onPressed: pausa,
                      iconSize: 36,
                      icon: Icon(s.data! ? Icons.pause : Icons.play_arrow),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      _bordo(
        1,
        SystemMouseCursors.resizeLeftRight,
        sinistra: 0,
        alto: 0,
        basso: 0,
        larghezza: 5,
      ),
      _bordo(
        2,
        SystemMouseCursors.resizeLeftRight,
        destra: 0,
        alto: 0,
        basso: 0,
        larghezza: 5,
      ),
      _bordo(
        3,
        SystemMouseCursors.resizeUpDown,
        sinistra: 0,
        destra: 0,
        alto: 0,
        altezza: 5,
      ),
      _bordo(
        6,
        SystemMouseCursors.resizeUpDown,
        sinistra: 0,
        destra: 0,
        basso: 0,
        altezza: 5,
      ),
      _bordo(
        4,
        SystemMouseCursors.resizeUpLeftDownRight,
        sinistra: 0,
        alto: 0,
        larghezza: 10,
        altezza: 10,
      ),
      _bordo(
        5,
        SystemMouseCursors.resizeUpRightDownLeft,
        destra: 0,
        alto: 0,
        larghezza: 10,
        altezza: 10,
      ),
      _bordo(
        7,
        SystemMouseCursors.resizeUpRightDownLeft,
        sinistra: 0,
        basso: 0,
        larghezza: 10,
        altezza: 10,
      ),
      _bordo(
        8,
        SystemMouseCursors.resizeUpLeftDownRight,
        destra: 0,
        basso: 0,
        larghezza: 10,
        altezza: 10,
      ),
    ],
  );
}

class _PannelloMetriche extends StatelessWidget {
  const _PannelloMetriche({required this.metriche});

  final Map<String, String> metriche;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topLeft,
    child: Container(
      margin: const EdgeInsets.fromLTRB(16, 72, 16, 16),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0x99000000),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        metriche.entries
            .where((e) => e.value.isNotEmpty)
            .map((e) => '${e.key}: ${e.value}')
            .join('\n'),
        style: const TextStyle(fontSize: 12, height: 1.4),
      ),
    ),
  );
}

/// Dialog per scegliere uno stream alternativo quando quello originale non funziona.
enum _DopoErrore { riprova, altro }

class _SceltaAlternativa extends StatelessWidget {
  const _SceltaAlternativa({required this.alternative});

  final List<SorgenteStream> alternative;

  @override
  Widget build(BuildContext context) {
    if (alternative.isEmpty) {
      return const AlertDialog(
        content: Text('Nessuno stream alternativo disponibile.'),
      );
    }

    return AlertDialog(
      title: const Text('Scegli un\'alternativa'),
      content: SizedBox(
        width: double.maxFinite,
        child: ListView.builder(
          shrinkWrap: true,
          itemCount: alternative.length,
          itemBuilder: (context, i) {
            final s = alternative[i];
            final titolo = s.nome ?? s.url ?? s.externalUrl ?? 'Sorgente ${i + 1}';
            return ListTile(
              title: Text(titolo),
              subtitle: Text(eTorrent(s.url) ? '${s.addon} · Torrent' : s.addon),
              onTap: () => Navigator.pop(context, s),
            );
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Annulla'),
        ),
      ],
    );
  }
}
