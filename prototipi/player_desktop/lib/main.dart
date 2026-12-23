import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import 'motore_video.dart';
import 'opzioni.dart';

void main(List<String> argomenti) {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  runApp(App(opzioni: Opzioni.leggi(argomenti)));
}

class App extends StatelessWidget {
  const App({super.key, required this.opzioni});

  final Opzioni opzioni;

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: ThemeData.dark(),
    color: Colors.transparent,
    home: PaginaPlayer(opzioni: opzioni),
  );
}

class PaginaPlayer extends StatefulWidget {
  const PaginaPlayer({super.key, required this.opzioni});

  final Opzioni opzioni;

  @override
  State<PaginaPlayer> createState() => _PaginaPlayerState();
}

class _PaginaPlayerState extends State<PaginaPlayer> {
  late final MotoreVideo _motore = MotoreVideo(
    widget.opzioni.motore,
    opzioniMpv: widget.opzioni.mpv,
  );
  Player get _player => _motore.player;

  final _tempi = <FrameTiming>[];
  final _avvisi = <String>[];
  bool _pronto = false;
  bool _controlliVisibili = true;
  bool _pannello = true;
  String? _errore;
  Map<String, String> _metriche = {};
  Timer? _nascondi;
  Timer? _aggiorna;
  Timer? _controlloVideo;
  StreamSubscription<String>? _errori;

  @override
  void initState() {
    super.initState();
    SchedulerBinding.instance.addTimingsCallback(_tempi.addAll);
    unawaited(_avvia());
  }

  Future<void> _avvia() async {
    try {
      // Molti sono tentativi falliti e recuperati (es. hwdec): non bloccanti.
      _errori = _player.stream.error.listen((e) {
        _avvisi.add(e);
        debugPrint('mpv: $e');
      });
      await _motore.prepara();
      if (!mounted) return;
      setState(() => _pronto = true);
      final sorgente = widget.opzioni.sorgente;
      if (sorgente != null) {
        await _motore.apri(sorgente);
        _controlloVideo = Timer(const Duration(seconds: 5), () async {
          if (await _motore.uscitaVideoAttiva() || !mounted) return;
          setState(
            () => _errore = [
              'Uscita video non inizializzata',
              ..._avvisi,
            ].join('\n'),
          );
        });
      }
      _aggiorna = Timer.periodic(const Duration(seconds: 1), (_) async {
        final m = await _motore.metriche();
        if (mounted) setState(() => _metriche = m);
      });
      if (widget.opzioni.rapporto != null) {
        Timer(widget.opzioni.dopo, _scriviRapporto);
      }
      _mostraControlli();
    } catch (e) {
      if (mounted) setState(() => _errore = '$e');
    }
  }

  Future<void> _scriviRapporto() async {
    double p95(Iterable<Duration> valori) {
      final v = valori.map((d) => d.inMicroseconds / 1000).toList()..sort();
      return v.isEmpty
          ? 0
          : v[(v.length * 0.95).floor().clamp(0, v.length - 1)];
    }

    final rapporto = {
      ...await _motore.metriche(),
      'errore': _errore,
      'avvisi': _avvisi,
      'flutter-frame': _tempi.length,
      'flutter-build-p95-ms': p95(_tempi.map((t) => t.buildDuration)),
      'flutter-raster-p95-ms': p95(_tempi.map((t) => t.rasterDuration)),
    };
    await File(widget.opzioni.rapporto!)
        .writeAsString(const JsonEncoder.withIndent('  ').convert(rapporto));
  }

  void _mostraControlli() {
    _nascondi?.cancel();
    if (!_controlliVisibili) setState(() => _controlliVisibili = true);
    _nascondi = Timer(const Duration(seconds: 3), () {
      if (mounted && _player.state.playing) {
        setState(() => _controlliVisibili = false);
      }
    });
  }

  Future<void> _sposta(Duration delta) {
    final durata = _player.state.duration;
    var meta = _player.state.position + delta;
    if (meta < Duration.zero) meta = Duration.zero;
    if (meta > durata) meta = durata;
    return _player.seek(meta);
  }

  void _azione(FutureOr<void> Function() azione) {
    azione();
    _mostraControlli();
  }

  @override
  void dispose() {
    SchedulerBinding.instance.removeTimingsCallback(_tempi.addAll);
    _nascondi?.cancel();
    _aggiorna?.cancel();
    _controlloVideo?.cancel();
    unawaited(_errori?.cancel());
    unawaited(_motore.chiudi());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _motore.controller;
    final nativo = widget.opzioni.motore == Motore.nativo;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.space): () =>
            _azione(_player.playOrPause),
        const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
            _azione(() => _sposta(const Duration(seconds: 5))),
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
            _azione(() => _sposta(const Duration(seconds: -5))),
        const SingleActivator(LogicalKeyboardKey.keyF): () =>
            _azione(_motore.alternaSchermoIntero),
        const SingleActivator(LogicalKeyboardKey.keyI): () =>
            setState(() => _pannello = !_pannello),
      },
      child: Focus(
        autofocus: true,
        child: MouseRegion(
          onHover: (_) => _mostraControlli(),
          child: Scaffold(
            backgroundColor: nativo ? Colors.transparent : Colors.black,
            body: Stack(
              fit: StackFit.expand,
              children: [
                if (_pronto && controller != null)
                  Video(controller: controller, controls: NoVideoControls),
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _azione(_player.playOrPause),
                  onDoubleTap: () => _azione(_motore.alternaSchermoIntero),
                ),
                if (_pannello) _PannelloMetriche(metriche: _metriche),
                if (_errore != null || widget.opzioni.sorgente == null)
                  Center(
                    child: Text(
                      _errore ?? 'Indica un file: player_desktop video.mkv',
                      style: const TextStyle(fontSize: 18),
                    ),
                  ),
                Align(
                  alignment: Alignment.bottomCenter,
                  child: IgnorePointer(
                    ignoring: !_controlliVisibili,
                    child: AnimatedOpacity(
                      opacity: _controlliVisibili ? 1 : 0,
                      duration: const Duration(milliseconds: 250),
                      child: _Controlli(
                        player: _player,
                        schermoIntero: () =>
                            _azione(_motore.alternaSchermoIntero),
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

class _Controlli extends StatelessWidget {
  const _Controlli({required this.player, required this.schermoIntero});

  final Player player;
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
                  tooltip: 'Riproduci o metti in pausa',
                  onPressed: player.playOrPause,
                  icon: StreamBuilder<bool>(
                    stream: player.stream.playing,
                    initialData: player.state.playing,
                    builder: (context, s) =>
                        Icon(s.data! ? Icons.pause : Icons.play_arrow),
                  ),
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
                  tooltip: 'Schermo intero',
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
      margin: const EdgeInsets.all(16),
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
