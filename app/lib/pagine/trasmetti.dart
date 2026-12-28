import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../cast.dart';
import '../conversione.dart';
import '../opzioni.dart';
import '../trasmissione.dart';

/// Sceglie la TV e aspetta che parta. [avvia] lancia un testo da mostrare.
/// Vero se il video è sulla TV.
Future<bool> scegliTv(
  BuildContext context,
  Future<void> Function(Ricevitore dove) avvia, {
  Stream<Ricevitore> Function() cerca = cercaRicevitori,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (_) => _SceltaTv(avvia: avvia, cerca: cerca),
    ) ??
    false;

class _SceltaTv extends StatefulWidget {
  const _SceltaTv({required this.avvia, required this.cerca});

  final Future<void> Function(Ricevitore dove) avvia;
  final Stream<Ricevitore> Function() cerca;

  @override
  State<_SceltaTv> createState() => _SceltaTvState();
}

class _SceltaTvState extends State<_SceltaTv> {
  final _trovati = <Ricevitore>[];
  late final StreamSubscription<Ricevitore> _ricerca;
  late final Timer _attesa;
  bool _nessuno = false;
  Ricevitore? _scelto;
  String? _errore;

  @override
  void initState() {
    super.initState();
    _ricerca = widget.cerca().listen((r) {
      setState(() {
        _trovati
          ..add(r)
          ..sort((a, b) => a.nome.compareTo(b.nome));
      });
    });
    _attesa = Timer(
      const Duration(seconds: 6),
      () => setState(() => _nessuno = true),
    );
  }

  @override
  void dispose() {
    _attesa.cancel();
    unawaited(_ricerca.cancel());
    super.dispose();
  }

  Future<void> _usa(Ricevitore r) async {
    setState(() {
      _scelto = r;
      _errore = null;
    });
    try {
      await widget.avvia(r);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _scelto = null;
        _errore = '$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Trasmetti alla TV'),
    content: SizedBox(
      width: 380,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Flexible(
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final r in _trovati)
                  ListTile(
                    leading: const Icon(Icons.tv),
                    title: Text(r.nome),
                    subtitle: r.modello.isEmpty ? null : Text(r.modello),
                    enabled: _scelto == null,
                    trailing: r == _scelto
                        ? const SizedBox.square(
                            dimension: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : null,
                    onTap: () => _usa(r),
                  ),
              ],
            ),
          ),
          if (_trovati.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Text(
                _nessuno
                    ? 'Nessuna TV trovata. Controlla che sia accesa e sulla '
                          'stessa rete del PC.'
                    : 'Cerco le TV…',
              ),
            ),
          if (_scelto != null)
            const Padding(
              padding: EdgeInsets.only(top: 12),
              child: Text(
                'Se Windows chiede di autorizzare Studio, scegli Consenti: '
                'la TV riceve il video da questo PC.',
              ),
            ),
          if (_errore != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                _errore!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context, false),
        child: const Text('Annulla'),
      ),
    ],
  );
}

/// I comandi della TV, in basso a destra sopra a ogni pagina. Si apre a ogni
/// trasmissione; la linguetta lo riduce, senza fermare la TV.
class PannelloTrasmissione extends StatefulWidget {
  const PannelloTrasmissione(
    this.trasmissione, {
    super.key,
    required this.nascosto,
  });

  final Trasmissione trasmissione;

  /// Vero mentre un video occupa la finestra.
  final ValueListenable<bool> nascosto;

  @override
  State<PannelloTrasmissione> createState() => _PannelloTrasmissioneState();
}

class _PannelloTrasmissioneState extends State<PannelloTrasmissione> {
  static const _larghezza = 380.0;
  static const _passo = Duration(seconds: 10);

  late bool _attiva = _t.attiva;
  bool _aperto = true;

  /// Dove si stanno trascinando i cursori: alla TV si manda solo il rilascio.
  double? _punto;
  double? _volume;

  Trasmissione get _t => widget.trasmissione;

  @override
  void initState() {
    super.initState();
    _t.addListener(_cambiata);
  }

  @override
  void dispose() {
    _t.removeListener(_cambiata);
    super.dispose();
  }

  void _cambiata() => setState(() {
    if (_t.attiva && !_attiva) {
      _aperto = true;
      _punto = null;
      _volume = null;
    }
    _attiva = _t.attiva;
  });

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: widget.nascosto,
    builder: (context, nascosto, _) {
      final avviso = _t.avviso;
      if (nascosto || !_t.attiva && avviso == null) {
        return const SizedBox.shrink();
      }
      final colori = Theme.of(context).colorScheme;
      return Align(
        alignment: Alignment.bottomRight,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: _larghezza),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_t.attiva) _linguetta(colori),
                Flexible(
                  child: AnimatedSize(
                    duration: const Duration(milliseconds: 200),
                    curve: Curves.easeOut,
                    alignment: Alignment.topCenter,
                    child: _t.attiva && !_aperto
                        ? const SizedBox(width: _larghezza)
                        : Material(
                            color: colori.surfaceContainerHigh,
                            elevation: 8,
                            clipBehavior: Clip.antiAlias,
                            borderRadius: const BorderRadius.vertical(
                              top: Radius.circular(16),
                            ),
                            child: SingleChildScrollView(
                              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                              child: _t.attiva
                                  ? _comandi(context)
                                  : _messaggio(avviso!),
                            ),
                          ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );

  Widget _linguetta(ColorScheme colori) => Tooltip(
    message: _aperto
        ? 'Riduci i comandi della TV'
        : 'Mostra i comandi della TV',
    child: Material(
      color: colori.surfaceContainerHigh,
      elevation: 8,
      clipBehavior: Clip.antiAlias,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(12)),
      child: InkWell(
        onTap: () => setState(() => _aperto = !_aperto),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 8,
            children: [
              if (!_aperto) ...[
                Icon(Icons.cast_connected, size: 20, color: colori.primary),
                Flexible(
                  child: Text(
                    _t.ricevitore!.nome,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
              Icon(_aperto ? Icons.expand_more : Icons.expand_less, size: 20),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _messaggio(String avviso) => Row(
    children: [
      const Icon(Icons.cast),
      const SizedBox(width: 12),
      Expanded(child: Text(avviso)),
      IconButton(
        tooltip: 'Chiudi',
        onPressed: _t.letto,
        icon: const Icon(Icons.close),
      ),
    ],
  );

  Widget _comandi(BuildContext context) {
    final tema = Theme.of(context);
    final tv = _t.ricevitore!;
    final diretta = _t.contenuto!.canale != null;
    final scorre = !diretta && _t.puoScorrere && _t.durata > Duration.zero;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Icon(Icons.cast_connected, color: tema.colorScheme.primary),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _t.contenuto!.titolo,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: tema.textTheme.titleMedium,
                  ),
                  Text(
                    [
                      tv.nome,
                      if (tv.modello.isNotEmpty) tv.modello,
                      _t.adattando
                          ? 'Adatto il video…'
                          : _t.caricamento
                          ? 'Caricamento…'
                          : _t.inPausa
                          ? 'In pausa'
                          : 'In riproduzione',
                    ].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: tema.textTheme.bodySmall?.copyWith(
                      color: tema.hintColor,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (diretta)
          const Row(
            mainAxisAlignment: MainAxisAlignment.center,
            spacing: 6,
            children: [
              Icon(Icons.circle, size: 10, color: Colors.red),
              Text('IN DIRETTA'),
            ],
          )
        else if (_t.durata > Duration.zero)
          _avanzamento(scorre),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          spacing: 8,
          children: [
            if (scorre)
              IconButton(
                tooltip: 'Indietro di 10 secondi',
                onPressed: () => _t.sposta(-_passo),
                icon: const Icon(Icons.replay_10),
              ),
            IconButton.filled(
              tooltip: _t.inPausa ? 'Riprendi' : 'Pausa',
              onPressed: _t.puoPausa ? _t.pausaORiprendi : null,
              icon: Icon(_t.inPausa ? Icons.play_arrow : Icons.pause),
            ),
            if (scorre)
              IconButton(
                tooltip: 'Avanti di 10 secondi',
                onPressed: () => _t.sposta(_passo),
                icon: const Icon(Icons.forward_10),
              ),
            IconButton(
              tooltip: 'Interrompi la trasmissione',
              onPressed: _t.ferma,
              icon: const Icon(Icons.stop),
            ),
          ],
        ),
        _regolaVolume(),
        _scelte(diretta),
        if (_t.erroreAdatta case final errore?)
          Text(
            errore,
            textAlign: TextAlign.center,
            style: TextStyle(color: tema.colorScheme.error),
          ),
      ],
    );
  }

  Widget _avanzamento(bool scorre) {
    final massimo = _t.durata.inMilliseconds.toDouble();
    final punto = (_punto ?? _t.posizione.inMilliseconds.toDouble()).clamp(
      0.0,
      massimo,
    );
    return Row(
      children: [
        Text(formattaTempo(Duration(milliseconds: punto.round()))),
        Expanded(
          child: Slider(
            key: const ValueKey('avanzamento'),
            max: massimo,
            value: punto,
            onChanged: scorre ? (v) => setState(() => _punto = v) : null,
            onChangeEnd: (v) {
              _punto = null;
              _t.vai(Duration(milliseconds: v.round()));
            },
          ),
        ),
        Text(formattaTempo(_t.durata)),
      ],
    );
  }

  Widget _regolaVolume() {
    final volume = (_volume ?? (_t.muto ? 0.0 : _t.volume)).clamp(0.0, 1.0);
    return Row(
      children: [
        IconButton(
          tooltip: _t.muto ? 'Riattiva l’audio della TV' : 'Silenzia la TV',
          onPressed: _t.alternaMuto,
          icon: Icon(_t.muto ? Icons.volume_off : Icons.volume_up),
        ),
        Expanded(
          child: Slider(
            key: const ValueKey('volume'),
            value: volume,
            onChanged: (v) => setState(() => _volume = v),
            onChangeEnd: (v) {
              _volume = null;
              _t.impostaVolume(v);
            },
          ),
        ),
        SizedBox(
          width: 44,
          child: Text('${(volume * 100).round()}%', textAlign: TextAlign.end),
        ),
      ],
    );
  }

  /// Solo quello che la TV sa cambiare per questo video.
  Widget _scelte(bool diretta) {
    List<TracciaTv> di(TipoTraccia tipo) => [
      if (_t.puoTracce)
        for (final x in _t.tracce)
          if (x.tipo == tipo) x,
    ];
    final audio = di(TipoTraccia.audio);
    final sottotitoli = di(TipoTraccia.sottotitoli);
    final attive = _t.tracceAttive;
    return Wrap(
      alignment: WrapAlignment.center,
      children: [
        if (_t.puoAdattare) ...[
          _Scelta(
            icona: Icons.fit_screen_outlined,
            nome: 'Formato',
            attiva: !_t.adattando,
            voci: [
              for (final (f, nome) in const [
                (Formato.originale, 'Originale'),
                (Formato.riempi, 'Riempi lo schermo (taglia i bordi)'),
                (Formato.allunga, 'Allunga (deforma)'),
              ])
                (nome, _t.formato == f, () => _t.adatta(f, _t.qualita)),
            ],
          ),
          _Scelta(
            icona: Icons.high_quality_outlined,
            nome: 'Risoluzione',
            attiva: !_t.adattando,
            voci: [
              for (final (q, nome) in const [
                (Qualita.originale, 'Originale'),
                (Qualita.uhd, '4K'),
                (Qualita.fullHd, '1080p'),
                (Qualita.hd, '720p'),
              ])
                (nome, _t.qualita == q, () => _t.adatta(_t.formato, q)),
            ],
          ),
        ],
        if (!diretta && _t.puoVelocita)
          _Scelta(
            icona: Icons.speed,
            nome: 'Velocità ${_velocita(_t.velocita)}',
            voci: [
              for (final v in const [0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0])
                (_velocita(v), _t.velocita == v, () => _t.impostaVelocita(v)),
            ],
          ),
        // Con un audio solo non c'è niente da scegliere.
        if (audio.length > 1)
          _Scelta(
            icona: Icons.audiotrack,
            nome: 'Audio',
            voci: [
              for (final x in audio)
                (
                  x.nome,
                  attive.contains(x.id),
                  () => _t.scegliTraccia(TipoTraccia.audio, x.id),
                ),
            ],
          ),
        if (sottotitoli.isNotEmpty)
          _Scelta(
            icona: Icons.subtitles_outlined,
            nome: 'Sottotitoli',
            voci: [
              (
                'Nessuno',
                !sottotitoli.any((x) => attive.contains(x.id)),
                () => _t.scegliTraccia(TipoTraccia.sottotitoli, null),
              ),
              for (final x in sottotitoli)
                (
                  x.nome,
                  attive.contains(x.id),
                  () => _t.scegliTraccia(TipoTraccia.sottotitoli, x.id),
                ),
            ],
          ),
      ],
    );
  }

  static String _velocita(double v) =>
      '${v.toString().replaceFirst(RegExp(r'\.0$'), '').replaceFirst('.', ',')}×';
}

/// Un menu che funziona anche fuori dal Navigator.
class _Scelta extends StatelessWidget {
  const _Scelta({
    required this.icona,
    required this.nome,
    required this.voci,
    this.attiva = true,
  });

  final IconData icona;
  final String nome;
  final bool attiva;

  /// Nome, se è quella in uso, e che cosa fa.
  final List<(String, bool, VoidCallback)> voci;

  @override
  Widget build(BuildContext context) => MenuAnchor(
    menuChildren: [
      for (final (nome, inUso, scegli) in voci)
        MenuItemButton(
          leadingIcon: Icon(inUso ? Icons.check : null),
          onPressed: scegli,
          child: Text(nome),
        ),
    ],
    builder: (_, menu, _) => TextButton.icon(
      onPressed: attiva ? () => menu.isOpen ? menu.close() : menu.open() : null,
      icon: Icon(icona, size: 18),
      label: Text(nome),
    ),
  );
}
