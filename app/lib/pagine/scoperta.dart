// Scoperta: voci dei cataloghi degli addon, con filtri e ordinamento.
//
// Le pagine Film, Serie TV, Home e Cerca usano questa griglia per mostrare i
// titoli che si possono aprire con gli addon.

import 'package:material_ui/material_ui.dart';

import '../cataloghi.dart';
import '../elementi.dart';
import '../fonti.dart';
import '../genre.dart';
import '../src/rust/api.dart';
import '../src/rust/modelli.dart';
import '../src/rust/stremio.dart';
import '../stato.dart';
import 'addon.dart';

/// Gli addon da usare per [tipo]: quelli integrati, quelli salvati dal
/// codice e quelli salvati nelle preferenze dell'utente.
Future<List<Addon>> addonsPerTipo(BuildContext context, String tipo) async {
  final ambito = Ambito.di(context);
  final integrati = await addonsStremio();
  return [
    for (final a in [...integrati, ...ambito.preferenze.addon, cinemeta])
      if (a.tipi.contains(tipo)) a,
  ];
}

/// Applica i filtri e l'ordinamento alle voci. [FiltriVoci.genere] è un nome
/// di [generiCanonici]: vale per ogni modo in cui gli addon lo scrivono.
List<VoceFonte> filtraVoci(List<VoceFonte> voci, FiltriVoci filtri) {
  final FiltriVoci(:genere, :anno, :piattaforma, :ordinamento) = filtri;
  final uscite = [
    for (final v in voci)
      if (genere.isEmpty ||
          v.voce.generi.any((g) => generiCanonici(g).contains(genere)))
        if (anno.isEmpty || v.voce.anno?.toString() == anno)
          if (piattaforma.isEmpty || v.fonti.contains(piattaforma)) v,
  ];
  int titolo(VoceFonte a, VoceFonte b) =>
      (a.voce.nome ?? '').compareTo(b.voce.nome ?? '');
  final int Function(VoceFonte, VoceFonte)? confronto = switch (ordinamento) {
    'titolo' => titolo,
    'anno-desc' => (a, b) => (b.voce.anno ?? 0).compareTo(a.voce.anno ?? 0),
    'anno-asc' => (a, b) => (a.voce.anno ?? 99999).compareTo(
      b.voce.anno ?? 99999,
    ),
    'valutazione' => (a, b) => (b.voce.nota ?? 0).compareTo(a.voce.nota ?? 0),
    _ => null,
  };
  if (confronto != null) {
    // A pari merito decide il titolo: l'ordine non balla mentre arrivano
    // altre voci.
    uscite.sort((a, b) {
      final esito = confronto(a, b);
      return esito != 0 ? esito : titolo(a, b);
    });
  }
  return uscite;
}

/// Gli anni da proporre, dal più recente: tutti, non solo quelli delle voci
/// già scaricate, perché scegliendone uno si cerca nel catalogo intero.
List<String> anniDi(List<VoceFonte> voci) {
  final anni = {
    for (var a = DateTime.now().year; a >= 1920; a--) a,
    for (final v in voci) ?v.voce.anno,
  }.toList()..sort((a, b) => b.compareTo(a));
  return [for (final a in anni) '$a'];
}

/// I titoli dei cataloghi degli addon, con i filtri: uno sliver, cosi si
/// costruiscono solo le copertine vicine allo schermo anche quando i titoli
/// sono migliaia.
class GrigliaVoci extends StatefulWidget {
  const GrigliaVoci({
    super.key,
    required this.tipo,
    this.titolo,
    this.righeIniziali,
    this.seVuota,
  });

  /// Nome del protocollo: "movie" o "series".
  final String tipo;

  /// L'intestazione sopra i filtri.
  final Widget? titolo;

  /// Se valorizzato, la griglia mostra al massimo questo numero di righe e
  /// sotto compaiono i pulsanti per vederne altre: serve dove dopo la griglia
  /// c'è altro.
  final int? righeIniziali;

  /// Cosa mostrare quando i cataloghi non danno nulla, con l'eventuale errore
  /// e il modo di riprovare. Se manca, la griglia resta nascosta finché non
  /// ha qualcosa da mostrare.
  final Widget Function(Object? errore, VoidCallback riprova)? seVuota;

  @override
  State<GrigliaVoci> createState() => _GrigliaVociState();
}

class _GrigliaVociState extends State<GrigliaVoci> {
  late final CaricatoreVoci _caricatore;
  FiltriVoci _filtri = const FiltriVoci();

  /// Righe mostrate oltre a quelle iniziali; null per tutte.
  int? _extraRighe = 0;

  @override
  void initState() {
    super.initState();
    _caricatore = CaricatoreVoci(
      tipo: widget.tipo,
      addons: () => addonsPerTipo(context, widget.tipo),
    );
    _caricatore.carica(_filtri);
    _caricatore.addListener(_aggiorna);
  }

  @override
  void dispose() {
    _caricatore.dispose();
    super.dispose();
  }

  void _aggiorna() => setState(() {});

  void _filtra(FiltriVoci filtri) {
    _filtri = filtri;
    _extraRighe = 0;
    _caricatore.carica(filtri);
  }

  void _riprova() => _caricatore.carica(_filtri);

  @override
  Widget build(BuildContext context) {
    final c = _caricatore;
    if (c.voci.isEmpty && !_filtri.attivi) {
      final seVuota = widget.seVuota;
      if (seVuota == null) return const SliverToBoxAdapter();
      return SliverFillRemaining(
        hasScrollBody: false,
        child: c.inCorso
            ? const Center(child: CircularProgressIndicator())
            : seVuota(c.errore, _riprova),
      );
    }
    final uscite = filtraVoci(c.voci, _filtri);
    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ?widget.titolo,
              _barra(),
              if (_filtri.attivi) _stato(uscite.length),
            ],
          ),
        ),
        SliverLayoutBuilder(
          builder: (context, vincoli) => _griglia(
            uscite,
            // Le tessere restano strette (al più 150 logici di larghezza)
            // cosi in una riga entrano più copertine.
            (vincoli.crossAxisExtent / 150).ceil().clamp(2, 12),
          ),
        ),
      ],
    );
  }

  Widget _griglia(List<VoceFonte> uscite, int colonne) {
    final righe = widget.righeIniziali;
    final extra = _extraRighe;
    final soglia = righe == null || extra == null
        ? uscite.length
        : (righe + extra) * colonne;
    final visibili = soglia < uscite.length ? soglia : uscite.length;
    return SliverMainAxisGroup(
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
          sliver: SliverGrid.builder(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: colonne,
              childAspectRatio: 0.66,
              mainAxisSpacing: 20,
              crossAxisSpacing: 16,
            ),
            itemCount: visibili,
            itemBuilder: (_, i) => VoceAddonCard(uscite[i], tipo: widget.tipo),
          ),
        ),
        if (visibili < uscite.length)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
              child: Wrap(
                alignment: WrapAlignment.center,
                spacing: 12,
                runSpacing: 8,
                children: [
                  FilledButton.tonalIcon(
                    onPressed: () =>
                        setState(() => _extraRighe = (extra ?? 0) + 2),
                    icon: const Icon(Icons.expand_more),
                    label: const Text('Vedi altri'),
                  ),
                  TextButton(
                    onPressed: () => setState(() => _extraRighe = null),
                    child: Text('Mostra tutti (${uscite.length})'),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  /// Quanti titoli corrispondono, e se se ne stanno ancora cercando.
  Widget _stato(int trovati) {
    final c = _caricatore;
    final titoli = trovati == 1 ? '1 titolo' : '$trovati titoli';
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 4, 24, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            c.inCorso
                ? '$titoli finora, sto cercando in tutto il catalogo…'
                : trovati == 0
                ? 'Nessun titolo con questi filtri.'
                : titoli,
          ),
          if (c.inCorso)
            const Padding(
              padding: EdgeInsets.only(top: 4),
              child: LinearProgressIndicator(),
            )
          else if (c.errore != null)
            Row(
              children: [
                Flexible(
                  child: Text(
                    'Alcuni cataloghi non hanno risposto: '
                    "l'elenco può essere incompleto.",
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
                TextButton(onPressed: _riprova, child: const Text('Riprova')),
              ],
            ),
        ],
      ),
    );
  }

  Widget _barra() {
    final f = _filtri;
    void cambia({
      String? genere,
      String? anno,
      String? piattaforma,
      String? ordinamento,
    }) => _filtra(
      FiltriVoci(
        genere: genere ?? f.genere,
        anno: anno ?? f.anno,
        piattaforma: piattaforma ?? f.piattaforma,
        ordinamento: ordinamento ?? f.ordinamento,
      ),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 4),
      child: Wrap(
        spacing: 12,
        runSpacing: 8,
        alignment: WrapAlignment.end,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          _menu(
            'Genere',
            _caricatore.generi,
            f.genere,
            (v) => cambia(genere: v),
          ),
          _menu(
            'Anno',
            anniDi(_caricatore.voci),
            f.anno,
            (v) => cambia(anno: v),
          ),
          _menu(
            'Piattaforma',
            _caricatore.piattaforme,
            f.piattaforma,
            (v) => cambia(piattaforma: v),
          ),
          _menu(
            'Ordina',
            const ['titolo', 'anno-desc', 'anno-asc', 'valutazione'],
            f.ordinamento,
            (v) => cambia(ordinamento: v),
            etichette: const {
              'titolo': 'Titolo (A-Z)',
              'anno-desc': 'Più recente',
              'anno-asc': 'Meno recente',
              'valutazione': 'Valutazione',
            },
          ),
          if (f.attivi)
            TextButton.icon(
              onPressed: () => _filtra(const FiltriVoci()),
              icon: const Icon(Icons.filter_alt_off, size: 18),
              label: const Text('Cancella tutti'),
            ),
        ],
      ),
    );
  }

  /// Un menu dentro un riquadro con il bordo: quando un filtro e attivo, la
  /// X per cancellarlo sta dentro lo stesso riquadro della selezione, in coda
  /// (come l'icona di cancellazione dei campi di ricerca).
  Widget _menu(
    String etichetta,
    List<String> valori,
    String scelto,
    ValueChanged<String> alCambio, {
    Map<String, String> etichette = const {},
  }) {
    if (valori.isEmpty) return const SizedBox.shrink();
    final attivo = valori.contains(scelto);
    final tema = Theme.of(context);
    return Container(
      decoration: BoxDecoration(
        border: Border.all(color: tema.colorScheme.outlineVariant),
        borderRadius: BorderRadius.circular(8),
      ),
      padding: const EdgeInsets.only(left: 8),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          DropdownButtonHideUnderline(
            child: DropdownButton<String>(
              hint: Text(etichetta),
              value: attivo ? scelto : null,
              isDense: true,
              items: [
                for (final v in valori)
                  DropdownMenuItem(value: v, child: Text(etichette[v] ?? v)),
              ],
              onChanged: (v) => alCambio(v ?? ''),
            ),
          ),
          if (attivo)
            IconButton(
              icon: const Icon(Icons.close, size: 18),
              tooltip: 'Cancella il filtro “$etichetta”',
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
              onPressed: () => alCambio(''),
            ),
        ],
      ),
    );
  }
}

/// La scheda di una voce del catalogo: la locandina con il titolo, che si
/// apre sul player come ogni altro titolo.
class VoceAddonCard extends StatefulWidget {
  const VoceAddonCard(this.voce, {super.key, required this.tipo});

  final VoceFonte voce;
  final String tipo;

  @override
  State<VoceAddonCard> createState() => _VoceAddonCardState();
}

class _VoceAddonCardState extends State<VoceAddonCard> {
  bool _attivo = false;

  @override
  Widget build(BuildContext context) {
    final indirizzo = widget.voce.voce.immagine;
    final segnaposto = ColoredBox(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: Center(
        child: Icon(
          widget.tipo == 'series' ? Icons.tv_outlined : Icons.movie_outlined,
          size: 48,
        ),
      ),
    );
    final segno = Ambito.osserva(context).segni.diAddon(
      widget.tipo == 'movie' ? Tipo.film : Tipo.serie,
      widget.voce.voce.id,
    );
    return Riquadro(
      avanzamento: segno?.avanzamento,
      visto: segno?.visto ?? false,
      rimasti: segno?.rimasti,
      titolo: widget.voce.voce.nome ?? 'Senza titolo',
      immagine: Stack(
        fit: StackFit.expand,
        children: [
          indirizzo == null || indirizzo.isEmpty
              ? segnaposto
              : Image.network(
                  indirizzo,
                  fit: BoxFit.cover,
                  cacheWidth: 400,
                  errorBuilder: (_, _, _) => segnaposto,
                ),
          if (_attivo)
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.3),
                ),
                child: const Center(
                  child: Icon(Icons.play_arrow, color: Colors.white, size: 48),
                ),
              ),
            ),
        ],
      ),
      onTap: () => apriVoceAddonDaLista(
        context,
        tipo: widget.tipo,
        voce: widget.voce.voce,
      ),
      suPresenza: (presente) => setState(() => _attivo = presente),
    );
  }
}
