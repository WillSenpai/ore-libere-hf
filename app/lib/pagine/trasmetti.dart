import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../cast.dart';
import '../opzioni.dart';
import '../stato.dart';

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

/// In fondo alla finestra finché la TV riproduce.
class BarraTrasmissione extends StatefulWidget {
  const BarraTrasmissione({super.key});

  @override
  State<BarraTrasmissione> createState() => _BarraTrasmissioneState();
}

class _BarraTrasmissioneState extends State<BarraTrasmissione> {
  /// Dove si sta trascinando il cursore: alla TV si manda solo il rilascio.
  double? _punto;

  @override
  Widget build(BuildContext context) {
    final t = Ambito.di(context).trasmissione;
    return ListenableBuilder(
      listenable: t,
      builder: (context, _) {
        final colori = Theme.of(context).colorScheme;
        final Widget riga;
        if (t.attiva) {
          final massimo = t.durata.inMilliseconds.toDouble();
          final diretta = t.contenuto!.canale != null;
          final punto = _punto ?? t.posizione.inMilliseconds.toDouble();
          riga = Row(
            children: [
              Icon(Icons.cast_connected, color: colori.primary),
              const SizedBox(width: 12),
              Expanded(
                flex: 2,
                child: Text(
                  '${t.contenuto!.titolo}  ·  ${t.ricevitore!.nome}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              IconButton(
                tooltip: t.inPausa ? 'Riprendi' : 'Pausa',
                onPressed: t.pausaORiprendi,
                icon: Icon(t.inPausa ? Icons.play_arrow : Icons.pause),
              ),
              if (!diretta && massimo > 0) ...[
                Text(formattaTempo(Duration(milliseconds: punto.round()))),
                Expanded(
                  flex: 3,
                  child: Slider(
                    max: massimo,
                    value: punto.clamp(0, massimo).toDouble(),
                    onChanged: (v) => setState(() => _punto = v),
                    onChangeEnd: (v) {
                      t.vai(Duration(milliseconds: v.round()));
                      setState(() => _punto = null);
                    },
                  ),
                ),
                Text(formattaTempo(t.durata)),
              ],
              IconButton(
                tooltip: 'Abbassa il volume della TV',
                onPressed: () => t.impostaVolume(t.volume - 0.05),
                icon: const Icon(Icons.volume_down),
              ),
              IconButton(
                tooltip: 'Alza il volume della TV',
                onPressed: () => t.impostaVolume(t.volume + 0.05),
                icon: const Icon(Icons.volume_up),
              ),
              IconButton(
                tooltip: 'Interrompi la trasmissione',
                onPressed: t.ferma,
                icon: const Icon(Icons.stop),
              ),
            ],
          );
        } else if (t.avviso case final avviso?) {
          riga = Row(
            children: [
              const Icon(Icons.cast),
              const SizedBox(width: 12),
              Expanded(child: Text(avviso)),
              IconButton(
                tooltip: 'Chiudi',
                onPressed: t.letto,
                icon: const Icon(Icons.close),
              ),
            ],
          );
        } else {
          return const SizedBox.shrink();
        }
        return Material(
          color: colori.surfaceContainerHigh,
          child: SizedBox(
            height: 56,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: riga,
            ),
          ),
        );
      },
    );
  }
}
