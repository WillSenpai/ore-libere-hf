import 'dart:async';

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';

import '../elementi.dart';
import '../src/rust/tv.dart';
import '../stato.dart';
import 'player.dart';

/// Le liste usano quasi sempre le categorie inglesi di iptv-org.
const _categorie = {
  'animation': 'Animazione',
  'auto': 'Motori',
  'business': 'Economia',
  'classic': 'Classici',
  'comedy': 'Commedia',
  'cooking': 'Cucina',
  'culture': 'Cultura',
  'documentary': 'Documentari',
  'education': 'Istruzione',
  'entertainment': 'Intrattenimento',
  'family': 'Famiglia',
  'general': 'Generalisti',
  'kids': 'Bambini',
  'legislative': 'Istituzioni',
  'lifestyle': 'Stile di vita',
  'movies': 'Film',
  'music': 'Musica',
  'news': 'Notizie',
  'outdoor': 'Natura',
  'religious': 'Religione',
  'series': 'Serie',
  'shop': 'Televendite',
  'sports': 'Sport',
  'travel': 'Viaggi',
  'weather': 'Meteo',
};

String _categoria(String gruppo) => _categorie[gruppo.toLowerCase()] ?? gruppo;

String orario(int secondi) {
  final d = DateTime.fromMillisecondsSinceEpoch(secondi * 1000);
  String due(int n) => '$n'.padLeft(2, '0');
  return '${due(d.hour)}:${due(d.minute)}';
}

double _avanzamento(Programma p) {
  final ora = DateTime.now().millisecondsSinceEpoch / 1000;
  return ((ora - p.inizio) / (p.fine - p.inizio)).clamp(0, 1);
}

class PaginaTv extends StatefulWidget {
  const PaginaTv({super.key});

  @override
  State<PaginaTv> createState() => _PaginaTvState();
}

class _PaginaTvState extends State<PaginaTv> {
  static const _tutti = '';
  static const _preferiti = '\u0000preferiti';

  String _gruppo = _tutti;
  String _testo = '';
  late final Timer _minuto;

  @override
  void initState() {
    super.initState();
    // Aggiorna il programma in onda.
    _minuto = Timer.periodic(
      const Duration(minutes: 1),
      (_) => Ambito.di(context).ridisegna(),
    );
  }

  @override
  void dispose() {
    _minuto.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Carica<List<Canale>>(
    leggi: (s) => s.studio.canali(),
    costruisci: (context, canali) {
      if (canali.isEmpty) {
        return const Messaggio(
          icona: Icons.live_tv,
          testo:
              'Importa una lista M3U, da un file o da un indirizzo, oppure '
              'aggiungi un canale alla volta.',
          azione: PulsantiTv(),
        );
      }
      final gruppi = <String, int>{};
      for (final c in canali) {
        for (final g in c.gruppi.isEmpty ? ['Altro'] : c.gruppi) {
          gruppi.update(_categoria(g), (n) => n + 1, ifAbsent: () => 1);
        }
      }
      final nomi = gruppi.keys.toList()
        ..sort(
          (a, b) => a == 'Altro' || b == 'Altro'
              ? (a == 'Altro' ? 1 : 0) - (b == 'Altro' ? 1 : 0)
              : a.toLowerCase().compareTo(b.toLowerCase()),
        );
      final preferiti = canali.where((c) => c.preferito).length;
      // Il gruppo scelto può sparire quando la lista viene riletta.
      final gruppo =
          gruppi.containsKey(_gruppo) ||
              (_gruppo == _preferiti && preferiti > 0)
          ? _gruppo
          : _tutti;
      final cercato = _testo.trim().toLowerCase();
      final visibili = canali
          .where(
            (c) =>
                (gruppo == _tutti ||
                    (gruppo == _preferiti && c.preferito) ||
                    (c.gruppi.isEmpty
                        ? gruppo == 'Altro'
                        : c.gruppi.any((g) => _categoria(g) == gruppo))) &&
                (cercato.isEmpty ||
                    c.nome.toLowerCase().contains(cercato) ||
                    (c.ora?.titolo.toLowerCase().contains(cercato) ?? false)),
          )
          .toList();
      Widget scelta(String valore, String nome, int numero) => ChoiceChip(
        label: Text('$nome  $numero'),
        selected: gruppo == valore,
        showCheckmark: false,
        onSelected: (_) => setState(() => _gruppo = valore),
      );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(margine, 24, margine, 12),
            child: Row(
              spacing: 16,
              children: [
                Expanded(
                  child: TextField(
                    onChanged: (t) => setState(() => _testo = t),
                    decoration: const InputDecoration(
                      prefixIcon: Icon(Icons.search),
                      hintText: 'Cerca un canale o un programma',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                const PulsantiTv(),
              ],
            ),
          ),
          SizedBox(
            height: 48,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: margine),
              children: [
                for (final w in [
                  scelta(_tutti, 'Tutti', canali.length),
                  if (preferiti > 0) scelta(_preferiti, 'Preferiti', preferiti),
                  for (final g in nomi) scelta(g, g, gruppi[g]!),
                ])
                  Padding(padding: const EdgeInsets.only(right: 8), child: w),
              ],
            ),
          ),
          Expanded(
            child: visibili.isEmpty
                ? const Messaggio(
                    icona: Icons.search_off,
                    testo: 'Nessun canale trovato.',
                  )
                : GridView.builder(
                    padding: const EdgeInsets.fromLTRB(
                      margine,
                      16,
                      margine,
                      margine,
                    ),
                    gridDelegate:
                        const SliverGridDelegateWithMaxCrossAxisExtent(
                          maxCrossAxisExtent: 216,
                          mainAxisExtent: RiquadroCanale.altezza,
                          crossAxisSpacing: 16,
                          mainAxisSpacing: 16,
                        ),
                    itemCount: visibili.length,
                    itemBuilder: (_, i) => RiquadroCanale(
                      visibili[i],
                      key: ValueKey(visibili[i].id),
                      canali: visibili,
                    ),
                  ),
          ),
        ],
      );
    },
  );
}

class RiquadroCanale extends StatelessWidget {
  const RiquadroCanale(this.canale, {super.key, required this.canali});

  static const larghezza = 200.0;
  static const altezza = 164.0;

  final Canale canale;

  /// Elenco in cui muoversi dal player.
  final List<Canale> canali;

  Future<void> _categoriaCanale(BuildContext context) async {
    final stato = Ambito.di(context);
    // Si suggeriscono le categorie note e quelle già usate dai canali.
    final suggerite = {
      ..._categorie.values,
      for (final c in await stato.studio.canali()) ...c.gruppi.map(_categoria),
    }.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (_) => _Categoria(stato, canale, suggerite),
    );
  }

  Future<void> _rimuovi(BuildContext context) async {
    final stato = Ambito.di(context);
    final conferma = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Rimuovere ${canale.nome}?'),
        content: Text(
          canale.manuale
              ? 'Il canale viene eliminato.'
              : 'Non tornerà quando la lista viene riletta. Si può '
                    'ripristinare dalle impostazioni.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Annulla'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Rimuovi'),
          ),
        ],
      ),
    );
    if (conferma != true) return;
    await stato.studio.rimuoviCanale(id: canale.id);
    stato.ridisegna();
  }

  @override
  Widget build(BuildContext context) {
    final ora = canale.ora;
    return Riquadro(
      titolo: canale.nome,
      sottotitolo: ora?.titolo ?? canale.nota,
      avanzamento: ora == null ? null : _avanzamento(ora),
      onTap: () => guardaCanale(context, canale, canali),
      immagine: Stack(
        fit: StackFit.expand,
        children: [
          LogoCanale(canale),
          // Con la tastiera si usa P durante la visione.
          Align(
            alignment: Alignment.topRight,
            child: ExcludeFocus(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: canale.preferito
                        ? 'Togli dai preferiti'
                        : 'Aggiungi ai preferiti',
                    iconSize: 20,
                    onPressed: () =>
                        Ambito.di(context)
                            .preferisci(canale, !canale.preferito),
                    icon: Icon(
                      canale.preferito ? Icons.star : Icons.star_border,
                      color: canale.preferito
                          ? Theme.of(context).colorScheme.primary
                          : Theme.of(context).hintColor,
                    ),
                  ),
                  PopupMenuButton<Future<void> Function(BuildContext)>(
                    tooltip: 'Modifica o rimuovi',
                    iconSize: 20,
                    onSelected: (azione) => azione(context),
                    itemBuilder: (_) => [
                      PopupMenuItem(
                        value: _categoriaCanale,
                        child: const Text('Cambia categoria'),
                      ),
                      PopupMenuItem(
                        value: _rimuovi,
                        child: const Text('Rimuovi canale'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class LogoCanale extends StatelessWidget {
  const LogoCanale(this.canale, {super.key});

  final Canale canale;

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    final nome = Center(
      child: Text(
        canale.nome,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        textAlign: TextAlign.center,
        style: tema.textTheme.titleMedium?.copyWith(color: tema.hintColor),
      ),
    );
    return ColoredBox(
      color: tema.colorScheme.surfaceContainerHighest,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(28, 24, 28, 16),
        child: canale.logo == null
            ? nome
            : Image.network(
                canale.logo!,
                fit: BoxFit.contain,
                cacheWidth: 320,
                errorBuilder: (_, _, _) => nome,
              ),
      ),
    );
  }
}

/// Importa una lista o aggiunge un canale: nella pagina TV e nelle impostazioni.
class PulsantiTv extends StatelessWidget {
  const PulsantiTv({super.key});

  Future<void> _esporta(BuildContext context) async {
    final studio = Ambito.di(context).studio;
    final messaggi = ScaffoldMessenger.of(context);
    final posto = await getSaveLocation(
      suggestedName: 'canali.m3u',
      acceptedTypeGroups: const [
        XTypeGroup(label: 'Liste di canali', extensions: ['m3u']),
      ],
    );
    if (posto == null) return;
    var percorso = posto.path;
    // La finestra di salvataggio non sempre aggiunge l'estensione.
    if (!percorso.toLowerCase().endsWith('.m3u') &&
        !percorso.toLowerCase().endsWith('.m3u8')) {
      percorso = '$percorso.m3u';
    }
    String esito;
    try {
      final quanti = await studio.esportaCanali(percorso: percorso);
      esito = '$quanti canali esportati.';
    } catch (e) {
      esito = '$e';
    }
    messaggi.showSnackBar(SnackBar(content: Text(esito)));
  }

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    spacing: 12,
    children: [
      FilledButton.icon(
        onPressed: () => showDialog<void>(
          context: context,
          builder: (_) => _Importa(Ambito.di(context)),
        ),
        icon: const Icon(Icons.playlist_add),
        label: const Text('Importa lista'),
      ),
      OutlinedButton.icon(
        onPressed: () => showDialog<void>(
          context: context,
          builder: (_) => _NuovoCanale(Ambito.di(context)),
        ),
        icon: const Icon(Icons.add),
        label: const Text('Aggiungi canale'),
      ),
      OutlinedButton.icon(
        onPressed: () => _esporta(context),
        icon: const Icon(Icons.file_download),
        label: const Text('Esporta'),
      ),
    ],
  );
}

/// Finestra con campi, errore e un'operazione che può durare.
class _Finestra extends StatefulWidget {
  const _Finestra({
    required this.titolo,
    required this.conferma,
    required this.campi,
    required this.esegui,
  });

  final String titolo;
  final String conferma;
  final List<Widget> campi;

  /// Restituisce un messaggio da mostrare dopo la chiusura, se serve.
  final Future<String?> Function() esegui;

  @override
  State<_Finestra> createState() => _FinestraState();
}

class _FinestraState extends State<_Finestra> {
  bool _inCorso = false;
  String? _errore;

  Future<void> _esegui() async {
    final messaggi = ScaffoldMessenger.of(context);
    setState(() {
      _inCorso = true;
      _errore = null;
    });
    try {
      final esito = await widget.esegui();
      if (mounted) Navigator.pop(context);
      if (esito != null) messaggi.showSnackBar(SnackBar(content: Text(esito)));
    } catch (e) {
      if (mounted) {
        setState(() {
          _errore = '$e';
          _inCorso = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.titolo),
    content: SizedBox(
      width: 520,
      child: SingleChildScrollView(
        // Spazio per l'etichetta del primo campo.
        padding: const EdgeInsets.only(top: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 16,
          children: [
            ...widget.campi,
            if (_errore != null)
              Text(
                _errore!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Annulla'),
      ),
      FilledButton(
        onPressed: _inCorso ? null : _esegui,
        child: Text(_inCorso ? 'Lettura in corso…' : widget.conferma),
      ),
    ],
  );
}

class _Importa extends StatefulWidget {
  const _Importa(this.stato);

  final Stato stato;

  @override
  State<_Importa> createState() => _ImportaState();
}

class _ImportaState extends State<_Importa> {
  final _origine = TextEditingController();
  final _guida = TextEditingController();

  @override
  void dispose() {
    _origine.dispose();
    _guida.dispose();
    super.dispose();
  }

  Future<void> _scegli() async {
    final file = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(label: 'Liste di canali', extensions: ['m3u', 'm3u8']),
      ],
    );
    if (file != null) _origine.text = file.path;
  }

  Future<String?> _importa() async {
    final studio = widget.stato.studio;
    final id = await studio.aggiungiListaTv(
      origine: _origine.text,
      guida: _guida.text,
    );
    widget.stato.ridisegna();
    final lista = (await studio.listeTv()).firstWhere((l) => l.id == id);
    return '${lista.canali} canali importati.'
        '${lista.errore == null ? '' : ' ${lista.errore}'}';
  }

  @override
  Widget build(BuildContext context) => _Finestra(
    titolo: 'Importa una lista di canali',
    conferma: 'Importa',
    esegui: _importa,
    campi: [
      Row(
        spacing: 12,
        children: [
          Expanded(
            child: TextField(
              controller: _origine,
              autofocus: true,
              decoration: const InputDecoration(
                labelText: 'Indirizzo o file M3U',
                border: OutlineInputBorder(),
              ),
            ),
          ),
          OutlinedButton(onPressed: _scegli, child: const Text('Scegli file')),
        ],
      ),
      TextField(
        controller: _guida,
        decoration: const InputDecoration(
          labelText: 'Guida TV in formato XMLTV (facoltativa)',
          border: OutlineInputBorder(),
        ),
      ),
      const Text('Usa solo liste di canali che hai il diritto di guardare.'),
    ],
  );
}

class _NuovoCanale extends StatefulWidget {
  const _NuovoCanale(this.stato);

  final Stato stato;

  @override
  State<_NuovoCanale> createState() => _NuovoCanaleState();
}

class _NuovoCanaleState extends State<_NuovoCanale> {
  final _nome = TextEditingController();
  final _indirizzo = TextEditingController();
  final _gruppo = TextEditingController();

  @override
  void dispose() {
    _nome.dispose();
    _indirizzo.dispose();
    _gruppo.dispose();
    super.dispose();
  }

  Future<String?> _aggiungi() async {
    await widget.stato.studio.aggiungiCanale(
      nome: _nome.text,
      indirizzo: _indirizzo.text,
      gruppo: _gruppo.text,
    );
    widget.stato.ridisegna();
    return null;
  }

  @override
  Widget build(BuildContext context) => _Finestra(
    titolo: 'Aggiungi un canale',
    conferma: 'Aggiungi',
    esegui: _aggiungi,
    campi: [
      for (final (controllo, etichetta) in [
        (_nome, 'Nome'),
        (_indirizzo, 'Indirizzo della diretta (di solito finisce in .m3u8)'),
        (_gruppo, 'Gruppo (facoltativo)'),
      ])
        TextField(
          controller: controllo,
          autofocus: controllo == _nome,
          decoration: InputDecoration(
            labelText: etichetta,
            border: const OutlineInputBorder(),
          ),
        ),
    ],
  );
}

class _Categoria extends StatefulWidget {
  const _Categoria(this.stato, this.canale, this.suggerite);

  final Stato stato;
  final Canale canale;
  final List<String> suggerite;

  @override
  State<_Categoria> createState() => _CategoriaState();
}

class _CategoriaState extends State<_Categoria> {
  late final _testo = TextEditingController(
    text: widget.canale.gruppi.map(_categoria).join('; '),
  );

  @override
  void dispose() {
    _testo.dispose();
    super.dispose();
  }

  Future<String?> _salva() async {
    await widget.stato.studio.impostaGruppiCanale(
      id: widget.canale.id,
      gruppi: _testo.text,
    );
    widget.stato.ridisegna();
    return null;
  }

  @override
  Widget build(BuildContext context) => _Finestra(
    titolo: 'Categoria di ${widget.canale.nome}',
    conferma: 'Salva',
    esegui: _salva,
    campi: [
      TextField(
        controller: _testo,
        autofocus: true,
        decoration: const InputDecoration(
          labelText: 'Categoria',
          helperText:
              'Più categorie separate da ; — vuoto per tornare a quella '
              'della lista.',
          border: OutlineInputBorder(),
        ),
      ),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final nome in widget.suggerite)
            ActionChip(label: Text(nome), onPressed: () => _testo.text = nome),
        ],
      ),
    ],
  );
}

/// Liste importate, nelle impostazioni.
class SezioneTv extends StatelessWidget {
  const SezioneTv({super.key});

  Future<void> _guida(BuildContext context, ListaTv lista) async {
    final stato = Ambito.di(context);
    final testo = TextEditingController(text: lista.guida);
    await showDialog<void>(
      context: context,
      builder: (_) => _Finestra(
        titolo: 'Guida TV di ${lista.nome}',
        conferma: 'Salva',
        esegui: () async {
          await stato.studio.impostaGuidaTv(id: lista.id, guida: testo.text);
          stato.ridisegna();
          return null;
        },
        campi: [
          TextField(
            controller: testo,
            autofocus: true,
            decoration: const InputDecoration(
              labelText: 'Indirizzo XMLTV, anche compresso (.gz)',
              helperText: 'Vuoto per usare quella indicata dalla lista.',
              border: OutlineInputBorder(),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _ripristina(BuildContext context) async {
    final stato = Ambito.di(context);
    final messaggi = ScaffoldMessenger.of(context);
    final quanti = await stato.studio.ripristinaCanali();
    stato.ridisegna();
    messaggi.showSnackBar(
      SnackBar(content: Text('Canali ripristinati: $quanti')),
    );
  }

  Future<void> _togli(BuildContext context, ListaTv lista) async {
    final stato = Ambito.di(context);
    final conferma = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Togliere ${lista.nome}?'),
        content: Text(
          'Spariscono i suoi ${lista.canali} canali e i preferiti che '
          'contiene.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Annulla'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Togli'),
          ),
        ],
      ),
    );
    if (conferma != true) return;
    await stato.studio.rimuoviListaTv(id: lista.id);
    stato.ridisegna();
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Carica<List<ListaTv>>(
        compatto: true,
        leggi: (s) => s.studio.listeTv(),
        costruisci: (context, liste) => Column(
          children: [
            for (final l in liste)
              ListTile(
                leading: const Icon(Icons.live_tv),
                title: Text(l.nome),
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('${l.canali} canali, ${l.conGuida} con guida TV'),
                    if (l.errore != null)
                      Text(
                        l.errore!,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                  ],
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextButton(
                      onPressed: () => _guida(context, l),
                      child: const Text('Guida TV'),
                    ),
                    IconButton(
                      tooltip: 'Togli',
                      onPressed: () => _togli(context, l),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
      const Padding(padding: EdgeInsets.all(16), child: PulsantiTv()),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: TextButton.icon(
          onPressed: () => _ripristina(context),
          icon: const Icon(Icons.restore),
          label: const Text('Ripristina canali rimossi'),
        ),
      ),
    ],
  );
}
