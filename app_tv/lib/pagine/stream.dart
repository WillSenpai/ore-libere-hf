import 'package:material_ui/material_ui.dart';
import 'package:studio_comune/attivita.dart';
import 'package:studio_comune/core.dart';

import '../elementi.dart';
import '../stato.dart';
import '../stream.dart';

void apriStream(BuildContext context, RifOpera opera) => Navigator.push(
  context,
  MaterialPageRoute<void>(builder: (_) => PaginaStream(opera)),
);

/// Gli stream tra cui scegliere. Se uno non parte si resta qui, sul seguente.
class PaginaStream extends StatefulWidget {
  const PaginaStream(this.opera, {super.key});

  final RifOpera opera;

  @override
  State<PaginaStream> createState() => _PaginaStreamState();
}

class _PaginaStreamState extends State<PaginaStream> {
  late Future<List<SorgenteStream>> _stream = Ambito.di(context)
      .stream(widget.opera);
  final _nodi = <int, FocusNode>{};
  int? _apertura;
  String? _errore;

  @override
  void dispose() {
    for (final n in _nodi.values) {
      n.dispose();
    }
    super.dispose();
  }

  Future<void> _apri(List<SorgenteStream> tutti, int i) async {
    if (_apertura != null) return;
    final stato = Ambito.di(context);
    setState(() {
      _apertura = i;
      _errore = null;
    });
    String? esito;
    String? errore;
    try {
      esito = await stato.guarda(widget.opera, tutti[i]);
    } on String catch (testo) {
      errore = testo;
    } catch (e) {
      errore = 'Il video non si apre: $e';
    }
    if (!mounted) return;
    if (esito == 'finito') return Navigator.pop(context);
    setState(() {
      _apertura = null;
      _errore = errore;
    });
    if (errore != null) (_nodi[i + 1] ?? _nodi[i])?.requestFocus();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(margine, 28, margine, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 8,
            children: [
              Text(
                nomeOpera(widget.opera),
                style: const TextStyle(fontSize: 24),
              ),
              if (_errore != null)
                Text(
                  '$_errore Prova un\'altra sorgente.',
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
            ],
          ),
        ),
        Expanded(
          child: FutureBuilder(
            future: _stream,
            builder: (context, s) {
              if (s.connectionState != ConnectionState.done) {
                return const Center(child: CircularProgressIndicator());
              }
              final tutti = s.data ?? const [];
              if (tutti.isEmpty) {
                return Messaggio(
                  s.hasError
                      ? '${s.error}'
                      : 'Nessuno stream disponibile per la TV.',
                  azione: Pulsante(
                    'Riprova',
                    autofocus: true,
                    onTap: () => setState(() {
                      _stream = Ambito.di(context).stream(widget.opera);
                    }),
                  ),
                );
              }
              return ListView.builder(
                padding: const EdgeInsets.fromLTRB(margine, 4, margine, 28),
                itemCount: tutti.length,
                itemBuilder: (_, i) => _riga(tutti, i),
              );
            },
          ),
        ),
      ],
    ),
  );

  Widget _riga(List<SorgenteStream> tutti, int i) {
    final s = tutti[i];
    final adatta = adatto(s, Ambito.di(context).capacita);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Selezionabile(
        nodo: _nodi[i] ??= FocusNode(),
        autofocus: i == 0,
        colore: rialzo,
        onTap: () => _apri(tutti, i),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(
            spacing: 14,
            children: [
              _apertura == i
                  ? const SizedBox.square(
                      dimension: 24,
                      child: CircularProgressIndicator(strokeWidth: 3),
                    )
                  : Icon(
                      adatta ? Icons.play_arrow : Icons.warning_amber,
                      color: adatta ? oro : Colors.white60,
                    ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      s.nome ?? 'Stream ${i + 1}',
                      maxLines: 4,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (!adatta)
                      const Text(
                        'Potrebbe non funzionare su questa TV',
                        style: TextStyle(fontSize: 12, color: Colors.white60),
                      ),
                  ],
                ),
              ),
              Text(s.addon, style: const TextStyle(color: Colors.white60)),
            ],
          ),
        ),
      ),
    );
  }
}
