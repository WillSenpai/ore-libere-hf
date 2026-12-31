import 'package:material_ui/material_ui.dart';
import 'package:studio_comune/attivita.dart';
import 'package:studio_comune/core.dart';
import 'package:studio_comune/flusso.dart';

import '../elementi.dart';
import '../stato.dart';
import '../stream.dart';

void apriStream(BuildContext context, RifOpera opera) => Navigator.push(
  context,
  MaterialPageRoute<void>(builder: (_) => PaginaStream(opera)),
);

/// Gli stream tra cui scegliere. Se uno non va si prova da soli il seguente.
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

  /// A che punto è il torrent che si sta aprendo.
  String? _attesa;
  bool _nascosta = false;
  late final _vista = AppLifecycleListener(
    onHide: () => _nascosta = true,
    onShow: () => _nascosta = false,
  );

  @override
  void initState() {
    super.initState();
    _vista;
  }

  @override
  void dispose() {
    _vista.dispose();
    for (final n in _nodi.values) {
      n.dispose();
    }
    super.dispose();
  }

  /// Apre lo stream [scelto]; se non va passa da solo ai successivi, poi a
  /// quelli prima. Con Indietro ci si ferma. Un torrent si apre solo se lo si
  /// sceglie, e se non va si resta lì a leggere perché.
  Future<void> _apri(List<SorgenteStream> tutti, int scelto) async {
    if (_apertura != null) return;
    final stato = Ambito.di(context);
    final torrent = eTorrent(tutti[scelto].url);
    if (torrent && !await _accetta(stato)) return;
    if (!mounted) return;
    setState(() => _errore = null);
    final giro = [
      scelto,
      if (!torrent)
        for (var n = 1; n < tutti.length; n++)
          if ((scelto + n) % tutti.length case final i
              when !eTorrent(tutti[i].url))
            i,
    ];
    for (final (n, i) in giro.indexed) {
      setState(() => _apertura = i);
      _nodi[i]?.requestFocus();
      String? errore;
      var insisti = true;
      try {
        final esito = await stato.guarda(
          widget.opera,
          tutti[i],
          // Col tasto Home non si continua a scaricare di nascosto.
          ancora: () => mounted && !(torrent && _nascosta),
          segui: (testo) {
            if (mounted) setState(() => _attesa = testo);
          },
        );
        if (!mounted) return;
        if (esito == 'finito') return Navigator.pop(context);
      } on VideoInterrotto catch (e) {
        errore = '$e';
        insisti = false;
      } catch (e) {
        errore = e is String ? e : 'Il video non si apre: $e';
      }
      if (!mounted) return;
      _attesa = null;
      if (errore == null) return setState(() => _apertura = null);
      final altre = insisti && n + 1 < giro.length;
      setState(() {
        _errore = altre
            ? '$errore Provo la sorgente successiva…'
            : insisti && n > 0
            ? '$errore Nessuna sorgente funziona, per ora.'
            : errore;
        if (!altre) _apertura = null;
      });
      if (!altre) return;
    }
  }

  Future<bool> _accetta(StatoTv stato) async {
    if (stato.preferenze.torrentAccettati) return true;
    final si = await scegli(
      context,
      'Un torrent arriva da altri utenti e, mentre lo guardi, ne invii dei '
      'pezzi ad altri. Studio lo fa solo attraverso la VPN: se cade, si ferma. '
      'Chi gestisce la VPN può comunque saperlo. Il file si cancella quando '
      'chiudi il video. Usalo solo per titoli che hai il diritto di vedere e '
      'condividere.',
      [(false, 'Annulla'), (true, 'Ho capito, apri')],
    );
    if (si == true) stato.preferenze.torrentAccettati = true;
    return si == true;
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
                  _errore!,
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
                    if (_apertura == i && _attesa != null)
                      Text(_attesa!, style: const TextStyle(color: oro)),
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
