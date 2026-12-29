// Scoperta: voci dei cataloghi degli addon, con filtri e ordinamento.
//
// Le pagine Home e Cerca usano queste funzioni per mostrare i film e le
// serie che si possono aprire con gli addon (tipo ToastFlix) senza dover
// passare dalla pagina degli addon.

import 'package:material_ui/material_ui.dart';

import '../elementi.dart';
import '../fonti.dart';
import '../src/rust/api.dart';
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

/// Una voce del catalogo insieme all'addon che l'ha fornita, cosi i filtri
/// (per piattaforma) e le etichette hanno qualcosa in piu del titolo.
class VoceFonte {
  const VoceFonte(this.voce, this.fonte, [this.altreFonti = const []]);

  final VoceCanale voce;

  /// L'addon che ha fornito la voce: il suo nome o, se assente, il suo id.
  final String fonte;

  /// Gli altri cataloghi con lo stesso titolo: spesso è su più piattaforme.
  final List<String> altreFonti;

  Iterable<String> get fonti => [fonte, ...altreFonti];
}

/// Le voci del catalogo della prima fonte che ne ha uno per [tipo].
Future<List<VoceFonte>> vociAddon(BuildContext context, String tipo) async {
  try {
    final addons = await addonsPerTipo(context, tipo);
    final (addon, cataloghi) = await catalogoPrimaFonte(addons, tipo: tipo);
    if (addon == null || cataloghi.isEmpty) return const [];
    final voci = await canaliStremio(
      addon: addon,
      tipo: tipo,
      catalogo: cataloghi.first.id,
    );
    final etichetta = addon.nome;
    return [for (final v in voci) VoceFonte(v, etichetta)];
  } catch (_) {
    return const [];
  }
}

/// Le "chiave=valore" di base da appendere all'URL del catalogo come extra
/// Stremio: `genre=` e `search=` per il filtraggio lato server (l'addon decide
/// quali titoli risponde). Il `skip=` della paginazione NON va qui: ogni
/// pagina e una richiesta separata (vedi [vociDiOgniAddon]), perche un addon
/// che riceve piu skip in un colpo ne legge uno solo e ripete le prime voci.
/// Ritorna null se non c'e niente da passare.
List<String>? extraDaFiltri({
  String genere = '',
  String testo = '',
}) {
  final campi = <String>[];
  if (genere.trim().isNotEmpty) {
    campi.add('genre=${Uri.encodeComponent(genere.trim())}');
  }
  if (testo.trim().isNotEmpty) {
    campi.add('search=${Uri.encodeComponent(testo.trim())}');
  }
  return campi.isEmpty ? null : campi;
}

/// Le voci di tutti i cataloghi di ogni addon che ha un catalogo per [tipo],
/// etichettate con il servizio che rappresentano (Netflix, Prime Video, ecc.)
/// o, quando il catalogo non e di un servizio, con il nome del catalogo:
/// cosi il filtro per piattaforma elenca i servizi, non gli addon.
/// [genere] e [testo] viaggiano all'addon come extra (genre=, search=) e
/// [pagine] quante pagine da 100 voci scaricare: ogni pagina e una richiesta
/// separata con il suo `skip=`, cosi i filtri locali lavorano su un catalogo
/// completo e non solo sulle prime 100 voci. Con [testo] si interrogano solo i
/// cataloghi che dichiarano la ricerca: gli altri risponderebbero a caso.
Future<List<VoceFonte>> vociDiOgniAddon(
  BuildContext context,
  String tipo, {
  String genere = '',
  String testo = '',
  int pagine = 3,
}) async {
  final addons = await addonsPerTipo(context, tipo);
  final extraBase = extraDaFiltri(genere: genere, testo: testo);
  final uscite = <Future<List<VoceFonte>>>[];
  final errori = <Object>[];
  for (final addon in addons) {
    uscite.add(() async {
      try {
        final cataloghi = testo.trim().isEmpty
            ? await cataloghiStremio(addon: addon, tipo: tipo)
            : await cataloghiRicercaStremio(addon: addon, tipo: tipo);
        if (cataloghi.isEmpty) return const <VoceFonte>[];
        // Ogni catalogo e un servizio (Netflix, Prime Video, ecc.): si
        // caricano tutti in parallelo e ogni voce prende il nome del
        // catalogo come "piattaforma", cosi il filtro elenca i servizi.
        final perCatalogo = await Future.wait([
          for (final c in cataloghi)
            () async {
              // Ogni pagina e una richiesta separata con il suo URL (e quindi
              // la sua chiave di cache in Rust): mandare piu skip in un solo
              // colpo viene ignorato dagli addon, che ripetono le prime voci.
              final perPagina = await Future.wait([
                for (var p = 0; p < pagine; p++)
                  () async {
                    try {
                      final campi = [...?extraBase];
                      if (p > 0) campi.add('skip=${p * 100}');
                      return await canaliStremio(
                        addon: addon,
                        tipo: tipo,
                        catalogo: c.id,
                        extra: campi.isEmpty ? null : campi,
                      );
                    } catch (e) {
                      errori.add(e);
                      return const <VoceCanale>[];
                    }
                  }(),
              ]);
              // Il filtro per piattaforma mostra il servizio (Netflix,
              // Prime Video, ecc.), non il nome completo del catalogo.
              final servizio = servizioDiCatalogo(c.nome);
              final etichetta =
                  servizio ?? (c.nome.isEmpty ? addon.nome : c.nome);
              // Se un addon ignora lo skip, risponde con le stesse voci su
              // ogni pagina: ne tengo solo la prima occorrenza.
              final visti = <String>{};
              return <VoceFonte>[
                for (final pagina in perPagina)
                  for (final v in pagina)
                    if (visti.add(v.id.isNotEmpty ? v.id : 'nome:${v.nome}'))
                      VoceFonte(v, etichetta),
              ];
            }(),
        ]);
        return [for (final gruppo in perCatalogo) ...gruppo];
      } catch (e) {
        errori.add(e);
        return const <VoceFonte>[];
      }
    }());
  }
  final risultati = await Future.wait(uscite);
  // Se almeno un catalogo ha risposto, i fallimenti degli altri restano
  // silenziosi; se pero TUTTO ha fallito, l'errore si vede.
  if (errori.isNotEmpty && risultati.every((r) => r.isEmpty)) {
    throw errori.first;
  }
  // Lo stesso titolo può comparire in piu cataloghi (Netflix, HBO Max e
  // Disney+ elencano la stessa serie): si tiene solo la prima voce, che
  // ricorda anche gli altri cataloghi per il filtro della piattaforma.
  // La chiave e l'id canonico (tt…) quando l'addon lo dichiara, altrimenti
  // il titolo normalizzato con l'anno.
  final uniche = <String, VoceFonte>{};
  final altre = <String, Set<String>>{};
  for (final futura in risultati) {
    for (final v in futura) {
      final chiave = _chiaveDoppione(v);
      final prima = uniche.putIfAbsent(chiave, () => v);
      if (prima.fonte != v.fonte) (altre[chiave] ??= {}).add(v.fonte);
    }
  }
  return [
    for (final MapEntry(:key, :value) in uniche.entries)
      VoceFonte(value.voce, value.fonte, [...?altre[key]]),
  ];
}

/// Chiave per scartare i doppioni: l'id canonico (tt…) se l'addon lo usa,
/// altrimenti il titolo normalizzato con l'anno, cosi lo stesso opera
/// comparso in due cataloghi conta una sola volta.
String _chiaveDoppione(VoceFonte v) {
  final id = v.voce.id.toLowerCase();
  final imdb = RegExp(r'tt\d+').firstMatch(id);
  if (imdb != null) return 'id:${imdb[0]}';
  final nome = (v.voce.nome ?? '').toLowerCase();
  final pulito = nome.replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();
  if (pulito.isEmpty) return 'nome:$id';
  return 'titolo:$pulito|${v.voce.anno ?? ''}';
}

/// Applica testo, genere, anno, piattaforma e ordinamento alle voci.
List<VoceFonte> filtraVoci(
  List<VoceFonte> voci, {
  String testo = '',
  String genere = '',
  String anno = '',
  String piattaforma = '',
  String ordinamento = 'nessuno',
}) {
  final needle = testo.trim().toLowerCase();
  var uscite = <VoceFonte>[
    for (final v in voci)
      if (needle.isEmpty || (v.voce.nome ?? '').toLowerCase().contains(needle))
        if (genere.isEmpty ||
            v.voce.generi.any(
              (g) => g.toLowerCase().contains(genere.toLowerCase()),
            ))
          if (anno.isEmpty || v.voce.anno?.toString() == anno)
            if (piattaforma.isEmpty || v.fonti.contains(piattaforma)) v,
  ];
  switch (ordinamento) {
    case 'titolo':
      uscite = [...uscite]
        ..sort((a, b) => (a.voce.nome ?? '').compareTo(b.voce.nome ?? ''));
    case 'anno':
    case 'anno-desc':
      uscite = [...uscite]
        ..sort((a, b) => (b.voce.anno ?? 0).compareTo(a.voce.anno ?? 0));
    case 'anno-asc':
      uscite = [
        ...uscite,
      ]..sort((a, b) => (a.voce.anno ?? 99999).compareTo(b.voce.anno ?? 99999));
    case 'valutazione':
      uscite = [...uscite]
        ..sort((a, b) => (b.voce.nota ?? 0).compareTo(a.voce.nota ?? 0));
  }
  return uscite;
}

/// I generi presenti, in ordine alfabetico: per il menu a tendina dei filtri.
List<String> generiDi(List<VoceFonte> voci) {
  final seen = <String>{};
  for (final v in voci) {
    for (final g in v.voce.generi) {
      if (g.isNotEmpty) seen.add(g);
    }
  }
  final lista = seen.toList()..sort();
  return lista;
}

/// Gli anni presenti, dal piu recente al piu vecchio.
List<String> anniDi(List<VoceFonte> voci) {
  final seen = <String>{};
  for (final v in voci) {
    final a = v.voce.anno;
    if (a != null) seen.add('$a');
  }
  final lista = seen.toList()..sort((a, b) => b.compareTo(a));
  return lista;
}

/// I servizi streaming riconosciuti nei nomi dei cataloghi, dal piu breve
/// al piu lungo cosi i nomi composti ("Prime Video") non vengono troncati
/// da uno piu corto ("Prime").
const _serviziNoti = [
  'Amazon Prime Video',
  'Prime Video',
  'Paramount+',
  'Crunchyroll',
  'Apple TV+',
  'Netflix',
  'Disney+',
  'HBO Max',
  'Now',
  'Prime',
];

/// Il servizio di streaming che un catalogo rappresenta, o null se non ne
/// rappresenta uno: dal nome del catalogo (es. "Netflix • Movies") si prende
/// il servizio noto che contiene, cosi il filtro per piattaforma elenca i
/// servizi (Netflix, Prime Video, ecc.) e non i singoli cataloghi.
String? servizioDiCatalogo(String nomeCatalogo) {
  final basso = nomeCatalogo.toLowerCase();
  for (final s in _serviziNoti) {
    if (basso.contains(s.toLowerCase())) return s;
  }
  return null;
}

/// Le piattaforme presenti, in ordine alfabetico: i cataloghi di un servizio
/// (es. "Netflix • Movies" e "Netflix • Series") confluiscono sotto il
/// servizio unico, cosi il filtro mostra Netflix, Prime Video, ecc.
List<String> piattaformeDi(List<VoceFonte> voci) {
  final seen = <String>{};
  for (final v in voci) {
    for (final fonte in v.fonti) {
      if (fonte.isNotEmpty) seen.add(servizioDiCatalogo(fonte) ?? fonte);
    }
  }
  final lista = seen.toList()..sort();
  return lista;
}

/// Applica i filtri alle voci e le mostra in una griglia scorrevole.
///
/// [leggi] restituisce le voci grezze; i filtri e l'ordinamento si applicano
/// qui, cosi tutte le pagine che la usano condividono lo stesso comportamento.
class GrigliaVoci extends StatefulWidget {
  const GrigliaVoci({
    super.key,
    required this.voci,
    required this.tipo,
    this.testo = '',
    this.altezza = 0,
    this.righeIniziali,
    this.alCambiarGenere,
  });

  final List<VoceFonte> voci;
  final String tipo;
  final String testo;

  /// Spazio riservato in piu sopra la griglia, per i filtri della pagina.
  final double altezza;

  /// Se valorizzato, la griglia mostra al massimo questo numero di righe e
  /// sotto compare il pulsante "Vedi altri", che ne aggiunge altre due alla
  /// volta: cosi la home resta leggera e scorre senza lag.
  final int? righeIniziali;

  /// Se valorizzato, scegliere un genere dal menu non filtra solo la lista
  /// gia caricata: la pagina viene avvisata e puo caricarla di nuovo dagli
  /// addon con l'extra `genre=`, cosi il filtro lavora sul catalogo vero
  /// (che puo avere migliaia di titoli) e non solo sulle voci in memoria.
  final void Function(String genere)? alCambiarGenere;

  @override
  State<GrigliaVoci> createState() => _GrigliaVociState();
}

/// Valore sentinella del menu “Tutti”: azzera il filtro singolo.
const _tutti = '__tutti__';

class _GrigliaVociState extends State<GrigliaVoci> {
  String genere = '';
  String anno = '';
  String piattaforma = '';
  String ordinamento = 'nessuno';

  /// Righe aggiuntive mostrate dopo ogni tap su "Vedi altri".
  int _extraRighe = 0;

  @override
  Widget build(BuildContext context) {
    final uscite = filtraVoci(
      widget.voci,
      testo: widget.testo,
      genere: genere,
      anno: anno,
      piattaforma: piattaforma,
      ordinamento: ordinamento,
    );
    if (uscite.isEmpty && widget.voci.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (widget.voci.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 8, 24, 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  alignment: WrapAlignment.end,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    _menu(
                      'Genere',
                      generiDi(widget.voci),
                      genere,
                      (v) {
                        final nuovo = v == _tutti ? '' : v;
                        setState(() => genere = nuovo);
                        widget.alCambiarGenere?.call(nuovo);
                      },
                    ),
                    _menu('Anno', anniDi(widget.voci), anno, (v) {
                      setState(() => anno = v == _tutti ? '' : v);
                    }),
                    _menu(
                      'Piattaforma',
                      piattaformeDi(widget.voci),
                      piattaforma,
                      (v) => setState(
                        () => piattaforma = v == _tutti ? '' : v,
                      ),
                    ),
                    _menu(
                      'Ordina',
                      const [
                        'titolo',
                        'anno-desc',
                        'anno-asc',
                        'valutazione',
                      ],
                      ordinamento,
                      (v) => setState(
                        () => ordinamento = v == _tutti ? 'nessuno' : v,
                      ),
                      etichette: {
                        'titolo': 'Titolo (A-Z)',
                        'anno-desc': 'Più recente',
                        'anno-asc': 'Meno recente',
                        'valutazione': 'Valutazione',
                      },
                    ),
                  ],
                ),
                if (_alcunFiltroAttivo())
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: TextButton.icon(
                        onPressed: () {
                          final genereAttivo = genere.isNotEmpty;
                          setState(() {
                            genere = '';
                            anno = '';
                            piattaforma = '';
                            ordinamento = 'nessuno';
                          });
                          // Il genere viaggia all'addon come extra (genre=):
                          // azzerarlo solo qui lascerebbe in memoria la lista
                          // gia filtrata, quindi va chiesto alla pagina di
                          // ricaricare il catalogo senza quel filtro.
                          if (genereAttivo) widget.alCambiarGenere?.call('');
                        },
                        icon: const Icon(Icons.filter_alt_off, size: 18),
                        label: const Text('Cancella tutti'),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        if (uscite.isEmpty)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Text('Nessun titolo con questi filtri.'),
          )
        else
          LayoutBuilder(
            builder: (context, constraints) {
              // Le tessere restano strette (al piu 150 logici di larghezza)
              // cosi in una riga entrano piu copertine e non riempiono lo schermo.
              final colonne = (constraints.maxWidth / 150).ceil().clamp(2, 12);
              // Con la soglia attiva si costruiscono solo le prime
              // colonne * righeMostrate tessere: il resto arriva con "Vedi altri".
              final soglia = widget.righeIniziali == null
                  ? uscite.length
                  : (widget.righeIniziali! + _extraRighe) * colonne;
              final visibili = soglia >= uscite.length
                  ? uscite
                  : uscite.sublist(0, soglia);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  GridView.count(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
                    crossAxisCount: colonne,
                    childAspectRatio: 0.66,
                    mainAxisSpacing: 20,
                    crossAxisSpacing: 16,
                    children: [
                      for (final v in visibili) VoceAddonCard(v, tipo: widget.tipo),
                    ],
                  ),
                  if (uscite.length > visibili.length)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
                      child: Container(
                        width: double.infinity,
                        alignment: Alignment.center,
                        child: FilledButton.tonalIcon(
                          onPressed: () =>
                              setState(() => _extraRighe += 2),
                          icon: const Icon(Icons.expand_more),
                          label: const Text('Vedi altri'),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
      ],
    );
  }

  /// C'e almeno un filtro attivo? Serve per mostrare “Cancella tutti”.
  bool _alcunFiltroAttivo() =>
      genere.isNotEmpty ||
      anno.isNotEmpty ||
      piattaforma.isNotEmpty ||
      ordinamento != 'nessuno';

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
              onChanged: (v) => alCambio(v ?? _tutti),
            ),
          ),
          if (attivo)
            IconButton(
              icon: const Icon(Icons.close, size: 18),
              tooltip: 'Cancella il filtro “$etichetta”',
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
              onPressed: () => alCambio(_tutti),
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
    return Riquadro(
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
                  child: Icon(
                    Icons.play_arrow,
                    color: Colors.white,
                    size: 48,
                  ),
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
