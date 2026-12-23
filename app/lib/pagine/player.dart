import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart' as mkv;

import '../motore_video.dart';
import '../opzioni.dart';
import '../src/rust/modelli.dart';
import '../src/rust/servizi.dart';
import '../stato.dart';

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

/// Durata convenzionale che il core usa per i punti arrivati da Trakt e Simkl,
/// di cui si conosce solo la percentuale.
const _durataIgnota = 100000;

class PaginaPlayer extends StatefulWidget {
  const PaginaPlayer({
    super.key,
    required Video this.video,
    this.titolo,
    this.episodi = const [],
  }) : opzioni = const Opzioni();

  /// Un file qualsiasi, fuori dalla libreria.
  const PaginaPlayer.file({super.key, required this.opzioni})
    : video = null,
      titolo = null,
      episodi = const [];

  final Video? video;
  final Titolo? titolo;
  final List<Video> episodi;
  final Opzioni opzioni;

  @override
  State<PaginaPlayer> createState() => _PaginaPlayerState();
}

class _PaginaPlayerState extends State<PaginaPlayer> {
  late final Stato _stato = Ambito.di(context);
  late Motore _modo = _stato.motore;
  MotoreVideo? _motore;

  late Video? _video = widget.video;
  final _ascolti = <StreamSubscription<Object?>>[];
  final _tempi = <FrameTiming>[];
  final _avvisi = <String>[];
  Timer? _nascondi;
  Timer? _salva;
  Timer? _controllo;
  Timer? _annuncio;
  late final AppLifecycleListener _uscita;

  /// Vero se Trakt e Simkl sanno che questo video è in riproduzione.
  bool _inOnda = false;
  bool _controlli = true;
  bool _pannello = false;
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
    SchedulerBinding.instance.addTimingsCallback(_tempi.addAll);
    _uscita = AppLifecycleListener(
      onExitRequested: () async {
        _segna();
        // Senza rete la pausa resta in coda: non si trattiene la chiusura.
        await _segnala(Fase.pausa)
            .timeout(const Duration(seconds: 2), onTimeout: () {});
        // mpv va fermato prima che sparisca la finestra in cui disegna.
        await _chiudiMotore()
            .timeout(const Duration(seconds: 2), onTimeout: () {});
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
    final motore = MotoreVideo(_modo, opzioniMpv: widget.opzioni.mpv);
    _motore = motore;
    _ascolta(motore.player);
    try {
      await motore.prepara();
      if (!mounted) return;
      setState(() {});
      final video = _video;
      if (video == null || da != null) {
        await motore.apri(video?.percorso ?? widget.opzioni.sorgente!, da: da);
      } else {
        await _apriVideo(motore, video);
      }
      _controllo = Timer(const Duration(seconds: 5), () async {
        if (await motore.uscitaVideoAttiva() || !mounted) return;
        await _nonParte('Il video non si apre.');
      });
      _salva ??= Timer.periodic(const Duration(seconds: 15), (_) => _segna());
      _mostraControlli();
    } catch (e) {
      if (mounted) await _nonParte('$e');
    }
  }

  Future<void> _apriVideo(MotoreVideo motore, Video v) => motore.apri(
    v.percorso,
    da: v.posizioneMs > 0 && v.durataMs != _durataIgnota
        ? Duration(milliseconds: v.posizioneMs)
        : null,
    percento: v.posizioneMs > 0 ? v.posizioneMs * 100 / v.durataMs : null,
  );

  void _ascolta(Player player) {
    _ascolti.addAll([
      // Molti sono tentativi falliti e recuperati (es. hwdec): non bloccanti.
      player.stream.error.listen((e) {
        _avvisi.add(e);
        debugPrint('mpv: $e');
      }),
      player.stream.playing.listen((attivo) {
        if (!attivo) _segna();
        _mostraControlli();
        _annuncia();
      }),
      player.stream.duration.listen((_) => _annuncia()),
      player.stream.completed.listen((finito) {
        if (finito) unawaited(_finito());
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
    setState(() => _errore = [motivo, ..._avvisi.take(4)].join('\n'));
  }

  Future<void> _chiudiMotore() async {
    _controllo?.cancel();
    for (final a in _ascolti) {
      unawaited(a.cancel());
    }
    _ascolti.clear();
    final motore = _motore;
    _motore = null;
    if (mounted) setState(() {});
    await motore?.chiudi();
  }

  /// Conserva il punto di visione.
  void _segna({bool finito = false}) {
    final video = _video;
    final stato = _player?.state;
    if (video == null || stato == null) return;
    final posizione = finito ? stato.duration : stato.position;
    if (posizione <= Duration.zero || stato.duration <= Duration.zero) return;
    unawaited(
      _stato.studio
          .salvaVisione(
            video: video.id,
            posizioneMs: posizione.inMilliseconds,
            durataMs: stato.duration.inMilliseconds,
          )
          .catchError((Object e) => debugPrint('Punto non salvato: $e')),
    );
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
    _segna(finito: true);
    unawaited(_segnala(Fase.fine));
    if (_successivo != null) {
      await _passaAlSuccessivo();
    } else if (mounted && widget.video != null) {
      Navigator.pop(context);
    }
  }

  Future<void> _passaAlSuccessivo() async {
    final prossimo = _successivo;
    if (prossimo == null) return;
    unawaited(_segnala(Fase.pausa));
    setState(() => _video = prossimo);
    final motore = _motore;
    if (motore != null) await _apriVideo(motore, prossimo);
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
    _nascondi?.cancel();
    if (!_controlli) setState(() => _controlli = true);
    _nascondi = Timer(const Duration(seconds: 3), () {
      if (mounted && (_player?.state.playing ?? false)) {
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

  void _indietro() {
    if (MotoreVideo.schermoIntero) {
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
    _segna();
    unawaited(_segnala(Fase.pausa));
    _annuncio?.cancel();
    _uscita.dispose();
    SchedulerBinding.instance.removeTimingsCallback(_tempi.addAll);
    _nascondi?.cancel();
    _salva?.cancel();
    _misura?.cancel();
    _controllo?.cancel();
    for (final a in _ascolti) {
      unawaited(a.cancel());
    }
    unawaited(MotoreVideo.impostaSchermoIntero(false));
    unawaited(_motore?.chiudi());
    super.dispose();
  }

  String get _nome {
    final v = _video;
    final titolo =
        widget.titolo?.titolo ??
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
        const SingleActivator(LogicalKeyboardKey.space): () =>
            _azione((p) => p.playOrPause()),
        const SingleActivator(LogicalKeyboardKey.enter): () =>
            _azione((p) => p.playOrPause()),
        const SingleActivator(LogicalKeyboardKey.arrowRight): () => _sposta(10),
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () => _sposta(-10),
        const SingleActivator(LogicalKeyboardKey.arrowUp): () => _volume(5),
        const SingleActivator(LogicalKeyboardKey.arrowDown): () => _volume(-5),
        const SingleActivator(LogicalKeyboardKey.keyF): _schermoIntero,
        const SingleActivator(LogicalKeyboardKey.keyS): _sottotitoli,
        const SingleActivator(LogicalKeyboardKey.keyA): _audio,
        const SingleActivator(LogicalKeyboardKey.keyN): _passaAlSuccessivo,
        const SingleActivator(LogicalKeyboardKey.keyI): _alternaPannello,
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
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _azione((p) => p.playOrPause()),
                  onDoubleTap: _schermoIntero,
                ),
                if (_pannello) _PannelloMetriche(metriche: _metriche),
                if (_errore != null)
                  Center(
                    child: Text(
                      _errore!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 18),
                    ),
                  ),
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
                            indietro: widget.video == null ? null : _indietro,
                          ),
                          if (player != null)
                            _Comandi(
                              player: player,
                              successivo: _successivo == null
                                  ? null
                                  : _passaAlSuccessivo,
                              audio: _audio,
                              sottotitoli: _sottotitoli,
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
    required this.successivo,
    required this.audio,
    required this.sottotitoli,
    required this.schermoIntero,
  });

  final Player player;
  final VoidCallback? successivo;
  final VoidCallback audio;
  final VoidCallback sottotitoli;
  final VoidCallback schermoIntero;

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
                Text(formattaTempo(posizione)),
                Expanded(
                  child: Slider(
                    max: massimo > 0 ? massimo : 1,
                    value: posizione.inMilliseconds
                        .clamp(0, massimo > 0 ? massimo : 1)
                        .toDouble(),
                    onChanged: massimo > 0
                        ? (v) => player.seek(Duration(milliseconds: v.round()))
                        : null,
                  ),
                ),
                Text(formattaTempo(durata)),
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
