import 'dart:async';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../anteprima.dart';
import '../elementi.dart';
import '../src/rust/tv.dart';
import '../stato.dart';
import 'player.dart';
import 'tv_categoria.dart';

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

/// Le categorie più cercate vanno prima, quelle affollate o di nicchia dopo;
/// in mezzo le altre, in ordine alfabetico.
const _prime = [
  'Generalisti',
  'Notizie',
  'Sport',
  'Film',
  'Serie',
  'Intrattenimento',
  'Bambini',
  'Documentari',
];
const _ultime = ['Locali', 'Radio', 'Religione', 'Televendite', 'Altro'];

int _confronta(String a, String b) {
  int posto(String nome) {
    final i = _prime.indexOf(nome);
    return i >= 0 ? i - _prime.length : _ultime.indexOf(nome) + 1;
  }

  final differenza = posto(a) - posto(b);
  return differenza != 0
      ? differenza
      : a.toLowerCase().compareTo(b.toLowerCase());
}

String _categoria(String gruppo) => _categorie[gruppo.toLowerCase()] ?? gruppo;

/// Le categorie mostrate di un canale, con le rinomine dell'utente.
List<String> _categorieDi(Canale canale, Map<String, String> rinomine) {
  final nomi = {for (final g in canale.gruppi.map(_categoria)) rinomine[g] ?? g}
    ..remove('');
  return nomi.isEmpty ? const ['Altro'] : nomi.toList();
}

/// Un nome scritto di nuovo dall'utente torna a valere com'è.
void _riusa(Preferenze preferenze, String testo) {
  final rinomine = preferenze.categorie;
  for (final nome in testo.split(';')) {
    rinomine.remove(nome.trim());
  }
  preferenze.categorie = rinomine;
}

/// Sposta i canali della categoria [da] in [a]; con [a] vuoto la elimina.
Future<void> _sostituisci(Stato stato, String da, String a) async {
  final rinomine = stato.preferenze.categorie;
  for (final c in await stato.studio.canali()) {
    final nomi = _categorieDi(c, rinomine);
    if (!nomi.contains(da)) continue;
    final nuovi = {for (final n in nomi) n == da ? a : n}..remove('');
    await stato.studio.impostaGruppiCanale(
      id: c.id,
      // Vuoto vorrebbe dire "quella della lista".
      gruppi: nuovi.isEmpty ? 'Altro' : nuovi.join(';'),
    );
  }
  // Vale anche per i canali che arriveranno con la lista.
  rinomine.updateAll((_, nuovo) => nuovo == da ? a : nuovo);
  rinomine[da] = a;
  rinomine
    ..remove(a)
    ..removeWhere((prima, dopo) => prima == dopo);
  stato.preferenze.categorie = rinomine;
  stato.ridisegna();
}

String orario(int secondi) {
  final d = DateTime.fromMillisecondsSinceEpoch(secondi * 1000);
  String due(int n) => '$n'.padLeft(2, '0');
  return '${due(d.hour)}:${due(d.minute)}';
}

double avanzamentoDi(Programma p) {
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
  static const _spenti = '\u0000spenti';
  static const _preferiti = '\u0000preferiti';
  static const _recenti = '\u0000recenti';

  String _gruppo = _tutti;
  String _testo = '';
  late final Timer _minuto;

  /// Canali selezionati; nullo quando non si sta selezionando.
  Set<int>? _scelti;

  /// Categoria appena creata, in attesa dei suoi canali.
  String? _destinazione;

  void _fineSelezione() => setState(() {
    _scelti = null;
    _destinazione = null;
  });

  Future<void> _mettiIn(String categoria, List<Canale> canali) async {
    final stato = Ambito.di(context);
    _riusa(stato.preferenze, categoria);
    for (final c in canali) {
      await stato.studio.impostaGruppiCanale(id: c.id, gruppi: categoria);
    }
    if (mounted) _fineSelezione();
    stato.ridisegna();
  }

  Future<void> _gestisci(Map<String, int> categorie) async {
    final stato = Ambito.di(context);
    final scelta = await showDialog<(_Azione, String)>(
      context: context,
      builder: (_) => _Gestione(categorie),
    );
    if (scelta == null || !mounted) return;
    final (azione, nome) = scelta;
    switch (azione) {
      case _Azione.nuova:
        final nuovo = await _chiediNome('Nuova categoria', 'Scegli i canali');
        if (nuovo == null || !mounted) return;
        setState(() {
          _gruppo = _tutti;
          _destinazione = nuovo;
          _scelti = {};
        });
      case _Azione.rinomina:
        final nuovo = await _chiediNome('Rinomina $nome', 'Salva', nome);
        if (nuovo == null || nuovo == nome) return;
        if (_gruppo == nome) _gruppo = nuovo;
        await _sostituisci(stato, nome, nuovo);
      case _Azione.elimina:
        final conferma = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text('Eliminare la categoria $nome?'),
            content: const Text(
              'I canali restano: senza altre categorie finiscono in Altro.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Annulla'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Elimina'),
              ),
            ],
          ),
        );
        if (conferma == true) await _sostituisci(stato, nome, '');
    }
  }

  Future<String?> _chiediNome(
    String titolo,
    String conferma, [
    String iniziale = '',
  ]) async {
    final testo = TextEditingController(text: iniziale);
    String? nome;
    await showDialog<void>(
      context: context,
      builder: (_) => _Finestra(
        titolo: titolo,
        conferma: conferma,
        esegui: () async {
          // Il punto e virgola separa le categorie.
          final scritto = testo.text.replaceAll(';', ' ').trim();
          if (scritto.isEmpty) throw 'Scrivi un nome.';
          nome = scritto;
          return null;
        },
        campi: [
          TextField(
            controller: testo,
            autofocus: true,
            decoration: const InputDecoration(
              labelText: 'Nome',
              border: OutlineInputBorder(),
            ),
          ),
        ],
      ),
    );
    return nome;
  }

  Future<void> _sulla(
    Future<bool> Function(BuildContext, List<Canale>) azione,
    List<Canale> canali,
  ) async {
    if (await azione(context, canali) && mounted) {
      _fineSelezione();
    }
  }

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
              'Nelle impostazioni puoi importare una lista M3U o aggiungere '
              'un canale.',
        );
      }
      final rinomine = Ambito.di(context).preferenze.categorie;
      final controllo = Ambito.di(context).controllo;
      final spenti = canali.where(controllo.spento).toList();
      final idSpenti = {for (final c in spenti) c.id};
      // Quelli che non rispondono si vedono solo nel loro filtro.
      final attivi = [
        for (final c in canali)
          if (!idSpenti.contains(c.id)) c,
      ];
      Map<String, List<Canale>> perCategoria(List<Canale> canali) {
        final gruppi = <String, List<Canale>>{};
        for (final c in canali) {
          for (final g in _categorieDi(c, rinomine)) {
            (gruppi[g] ??= []).add(c);
          }
        }
        return {
          for (final g in gruppi.keys.toList()..sort(_confronta)) g: gruppi[g]!,
        };
      }

      final perId = {for (final c in attivi) c.id: c};
      final gruppi = {
        _preferiti: [
          for (final c in attivi)
            if (c.preferito) c,
        ],
        _recenti: [
          for (final id in Ambito.di(context).preferenze.recenti) ?perId[id],
        ],
        ...perCategoria(attivi),
      }..removeWhere((_, canali) => canali.isEmpty);
      String nomeDi(String gruppo) => switch (gruppo) {
        _preferiti => 'Preferiti',
        _recenti => 'Visti di recente',
        _ => gruppo,
      };
      // Il gruppo scelto può sparire quando la lista viene riletta.
      final gruppo =
          gruppi.containsKey(_gruppo) ||
              (_gruppo == _spenti && spenti.isNotEmpty)
          ? _gruppo
          : _tutti;
      final cercato = _testo.trim().toLowerCase();
      final delGruppo = gruppo == _spenti ? spenti : gruppi[gruppo] ?? attivi;
      final visibili = delGruppo
          .where(
            (c) =>
                cercato.isEmpty ||
                c.nome.toLowerCase().contains(cercato) ||
                (c.ora?.titolo.toLowerCase().contains(cercato) ?? false),
          )
          .toList();
      final scelti = _scelti;
      // La scelta resta anche cambiando ricerca o categoria.
      final selezione = [
        if (scelti != null)
          for (final c in canali)
            if (scelti.contains(c.id)) c,
      ];
      final tutti =
          scelti != null && visibili.every((c) => scelti.contains(c.id));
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
            child: LayoutBuilder(
              builder: (context, spazio) {
                final ricerca = TextField(
                  onChanged: (t) => setState(() => _testo = t),
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search),
                    hintText: 'Cerca un canale o un programma',
                    border: OutlineInputBorder(),
                  ),
                );
                final pulsanti = [
                  if (scelti == null)
                    OutlinedButton.icon(
                      onPressed: () => setState(() => _scelti = {}),
                      icon: const Icon(Icons.checklist),
                      label: const Text('Seleziona'),
                    ),
                  if (scelti == null)
                    OutlinedButton.icon(
                      onPressed: () => _gestisci(
                        perCategoria(canali)
                            .map((g, c) => MapEntry(g, c.length)),
                      ),
                      icon: const Icon(Icons.category_outlined),
                      label: const Text('Categorie'),
                    ),
                ];
                // In una finestra stretta i pulsanti vanno sotto.
                return spazio.maxWidth < 620
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: 12,
                        children: [
                          ricerca,
                          Wrap(spacing: 12, runSpacing: 8, children: pulsanti),
                        ],
                      )
                    : Row(
                        spacing: 16,
                        children: [
                          Expanded(child: ricerca),
                          ...pulsanti,
                        ],
                      );
              },
            ),
          ),
          _Scorrevole([
            for (final w in [
              scelta(_tutti, 'Tutti', attivi.length),
              for (final MapEntry(key: g, value: c) in gruppi.entries)
                scelta(g, nomeDi(g), c.length),
              if (spenti.isNotEmpty)
                scelta(_spenti, 'Non rispondono', spenti.length),
            ])
              Padding(padding: const EdgeInsets.only(right: 8), child: w),
          ]),
          if (scelti != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(margine, 12, margine, 0),
              child: Wrap(
                spacing: 12,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text('${selezione.length} selezionati'),
                  OutlinedButton(
                    onPressed: visibili.isEmpty
                        ? null
                        : () => setState(() {
                            final mostrati = visibili.map((c) => c.id);
                            tutti
                                ? scelti.removeAll(mostrati)
                                : scelti.addAll(mostrati);
                          }),
                    child: Text(
                      tutti && visibili.isNotEmpty
                          ? 'Deseleziona tutti'
                          : 'Seleziona tutti',
                    ),
                  ),
                  if (_destinazione case final destinazione?)
                    FilledButton(
                      onPressed: selezione.isEmpty
                          ? null
                          : () => _mettiIn(destinazione, selezione),
                      child: Text('Metti in $destinazione'),
                    )
                  else
                    FilledButton.tonal(
                      onPressed: selezione.isEmpty
                          ? null
                          : () => _sulla(_cambiaCategoria, selezione),
                      child: const Text('Cambia categoria'),
                    ),
                  FilledButton.tonal(
                    onPressed: selezione.isEmpty
                        ? null
                        : () => _sulla(_rimuoviCanali, selezione),
                    child: const Text('Rimuovi'),
                  ),
                  TextButton(
                    onPressed: _fineSelezione,
                    child: const Text('Annulla'),
                  ),
                ],
              ),
            ),
          Expanded(
            child: visibili.isEmpty
                ? const Messaggio(
                    icona: Icons.search_off,
                    testo: 'Nessun canale trovato.',
                  )
                : LayoutBuilder(
                    builder: (context, spazio) {
                      // Chi cerca o seleziona vuole vedere tutto insieme.
                      final sfoglia = cercato.isEmpty && scelti == null;
                      if (sfoglia && gruppo == _tutti) {
                        return _righe(gruppi, nomeDi);
                      }
                      if (sfoglia &&
                          gruppo != _spenti &&
                          spazio.maxWidth >= ElencoCanali.larghezzaMinima) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Padding(
                              padding: const EdgeInsets.fromLTRB(
                                margine - 8,
                                12,
                                margine,
                                0,
                              ),
                              child: Row(
                                spacing: 8,
                                children: [
                                  IconButton(
                                    tooltip: 'Tutti i canali',
                                    onPressed: () =>
                                        setState(() => _gruppo = _tutti),
                                    icon: const Icon(Icons.arrow_back),
                                  ),
                                  Text(
                                    nomeDi(gruppo),
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleLarge,
                                  ),
                                ],
                              ),
                            ),
                            Expanded(
                              child: ElencoCanali(
                                visibili,
                                key: ValueKey(gruppo),
                              ),
                            ),
                          ],
                        );
                      }
                      return _griglia(visibili);
                    },
                  ),
          ),
        ],
      );
    },
  );

  Widget _righe(
    Map<String, List<Canale>> gruppi,
    String Function(String) nomeDi,
  ) {
    final voci = gruppi.entries.toList();
    return ListView.builder(
      padding: const EdgeInsets.symmetric(vertical: 16),
      itemCount: voci.length,
      itemBuilder: (_, i) {
        final MapEntry(key: gruppo, value: canali) = voci[i];
        return RigaScorrevole(
          key: ValueKey(gruppo),
          nome: nomeDi(gruppo),
          numero: canali.length,
          larghezza: RiquadroCanale.larghezza,
          altezza: RiquadroCanale.altezza,
          vediTutti: () => setState(() => _gruppo = gruppo),
          elemento: (i) => RiquadroCanale(
            canali[i],
            key: ValueKey(canali[i].id),
            canali: canali,
          ),
        );
      },
    );
  }

  Widget _griglia(List<Canale> canali) {
    final scelti = _scelti;
    return GridView.builder(
      padding: const EdgeInsets.fromLTRB(margine, 16, margine, margine),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 216,
        mainAxisExtent: RiquadroCanale.altezza,
        crossAxisSpacing: 16,
        mainAxisSpacing: 16,
      ),
      itemCount: canali.length,
      itemBuilder: (_, i) => RiquadroCanale(
        canali[i],
        key: ValueKey(canali[i].id),
        canali: canali,
        scelto: scelti?.contains(canali[i].id),
        suScelta: scelti == null
            ? null
            : () => setState(() {
                final id = canali[i].id;
                if (!scelti.remove(id)) scelti.add(id);
              }),
      ),
    );
  }
}

Future<bool> _cambiaCategoria(BuildContext context, List<Canale> canali) async {
  final stato = Ambito.di(context);
  // Si suggeriscono le categorie note e quelle già usate dai canali.
  final rinomine = stato.preferenze.categorie;
  final suggerite =
      ({
          for (final nome in _categorie.values) rinomine[nome] ?? nome,
          for (final c in await stato.studio.canali())
            ..._categorieDi(c, rinomine),
        }..remove('')).toList()
        ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  if (!context.mounted) return false;
  var salvata = false;
  await showDialog<void>(
    context: context,
    builder: (_) => _Categoria(stato, canali, suggerite, () => salvata = true),
  );
  return salvata;
}

Future<bool> _rimuoviCanali(BuildContext context, List<Canale> canali) async {
  final stato = Ambito.di(context);
  final uno = canali.length == 1 ? canali.single : null;
  final conferma = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text('Rimuovere ${uno?.nome ?? '${canali.length} canali'}?'),
      content: Text(
        canali.every((c) => c.manuale)
            ? 'I canali aggiunti a mano vengono eliminati.'
            : 'Quelli di una lista non tornano quando viene riletta: si '
                  'possono ripristinare dalle impostazioni. Quelli aggiunti a '
                  'mano vengono eliminati.',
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
  if (conferma != true) return false;
  for (final c in canali) {
    await stato.studio.rimuoviCanale(id: c.id);
  }
  stato.ridisegna();
  return true;
}

/// Riga che scorre con frecce, rotella e trascinamento.
class _Scorrevole extends StatefulWidget {
  const _Scorrevole(this.figli);

  final List<Widget> figli;

  @override
  State<_Scorrevole> createState() => _ScorrevoleState();
}

class _ScorrevoleState extends State<_Scorrevole> {
  final _scorrimento = ScrollController();

  @override
  void dispose() {
    _scorrimento.dispose();
    super.dispose();
  }

  double _entro(double punto) =>
      punto.clamp(0, _scorrimento.position.maxScrollExtent);

  void _scorri(int verso) => _scorrimento.animateTo(
    _entro(
      _scorrimento.offset +
          verso * _scorrimento.position.viewportDimension * 0.8,
    ),
    duration: const Duration(milliseconds: 250),
    curve: Curves.easeOut,
  );

  void _rotella(PointerSignalEvent e) {
    if (e is! PointerScrollEvent) return;
    GestureBinding.instance.pointerSignalResolver.register(e, (_) {
      final passo = e.scrollDelta.dx + e.scrollDelta.dy;
      _scorrimento.jumpTo(_entro(_scorrimento.offset + passo));
    });
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: margine - 8),
    child: Row(
      children: [
        IconButton(
          tooltip: 'Categorie precedenti',
          onPressed: () => _scorri(-1),
          icon: const Icon(Icons.chevron_left),
        ),
        Expanded(
          child: SizedBox(
            height: 48,
            child: Listener(
              onPointerSignal: _rotella,
              child: ScrollConfiguration(
                behavior: ScrollConfiguration.of(context)
                    .copyWith(dragDevices: PointerDeviceKind.values.toSet()),
                child: ListView(
                  controller: _scorrimento,
                  scrollDirection: Axis.horizontal,
                  children: widget.figli,
                ),
              ),
            ),
          ),
        ),
        IconButton(
          tooltip: 'Categorie successive',
          onPressed: () => _scorri(1),
          icon: const Icon(Icons.chevron_right),
        ),
      ],
    ),
  );
}

enum _Azione { nuova, rinomina, elimina }

/// Elenco delle categorie: restituisce cosa fare.
class _Gestione extends StatelessWidget {
  const _Gestione(this.categorie);

  final Map<String, int> categorie;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Categorie'),
    content: SizedBox(
      width: 420,
      height: 480,
      child: ListView(
        children: [
          for (final MapEntry(key: nome, value: quanti) in categorie.entries)
            ListTile(
              title: Text(nome),
              subtitle: Text('$quanti canali'),
              // "Altro" raccoglie ciò che non ha categoria.
              trailing: nome == 'Altro'
                  ? null
                  : Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: 'Rinomina $nome',
                          onPressed: () =>
                              Navigator.pop(context, (_Azione.rinomina, nome)),
                          icon: const Icon(Icons.edit_outlined),
                        ),
                        IconButton(
                          tooltip: 'Elimina $nome',
                          onPressed: () =>
                              Navigator.pop(context, (_Azione.elimina, nome)),
                          icon: const Icon(Icons.delete_outline),
                        ),
                      ],
                    ),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Chiudi'),
      ),
      FilledButton.icon(
        onPressed: () => Navigator.pop(context, (_Azione.nuova, '')),
        icon: const Icon(Icons.add),
        label: const Text('Nuova categoria'),
      ),
    ],
  );
}

class RiquadroCanale extends StatefulWidget {
  const RiquadroCanale(
    this.canale, {
    super.key,
    required this.canali,
    this.scelto,
    this.suScelta,
  });

  /// Non nullo mentre si selezionano i canali.
  final bool? scelto;
  final VoidCallback? suScelta;

  static const larghezza = 200.0;
  static const altezza = 164.0;

  final Canale canale;

  /// Elenco in cui muoversi dal player.
  final List<Canale> canali;

  @override
  State<RiquadroCanale> createState() => _RiquadroCanaleState();
}

class _RiquadroCanaleState extends State<RiquadroCanale> {
  late final Anteprima _anteprima;

  @override
  void initState() {
    super.initState();
    _anteprima = Ambito.di(context).anteprima;
  }

  @override
  void dispose() {
    _anteprima.lascia(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final RiquadroCanale(:canale, :canali, :scelto, :suScelta) = widget;
    final ora = canale.ora;
    return Riquadro(
      titolo: canale.nome,
      sottotitolo: Ambito.di(context).controllo.spento(canale)
          ? 'Non risponde'
          : ora?.titolo ?? canale.nota,
      avanzamento: ora == null ? null : avanzamentoDi(ora),
      onTap: suScelta ?? () => guardaCanale(context, canale, canali),
      suPresenza: suScelta != null
          ? null
          : (presente) => presente
                ? _anteprima.mostra(this, canale)
                : _anteprima.lascia(this),
      immagine: Stack(
        fit: StackFit.expand,
        children: [
          VistaAnteprima(
            anteprima: _anteprima,
            posto: this,
            sotto: LogoCanale(canale),
            velo: true,
          ),
          if (scelto case final scelto?)
            Align(
              alignment: Alignment.topRight,
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Icon(
                  scelto ? Icons.check_box : Icons.check_box_outline_blank,
                  color: scelto
                      ? Theme.of(context).colorScheme.primary
                      : Theme.of(context).hintColor,
                ),
              ),
            )
          else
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
                    PopupMenuButton<Future<bool> Function(BuildContext)>(
                      tooltip: 'Modifica o rimuovi',
                      iconSize: 20,
                      onSelected: (azione) => azione(context),
                      itemBuilder: (_) => [
                        PopupMenuItem(
                          value: (context) =>
                              _cambiaCategoria(context, [canale]),
                          child: const Text('Cambia categoria'),
                        ),
                        PopupMenuItem(
                          value: (context) => _rimuoviCanali(context, [canale]),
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
  const LogoCanale(this.canale, {super.key, this.piccolo = false});

  final Canale canale;
  final bool piccolo;

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    final nome = Center(
      child: Text(
        canale.nome,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        textAlign: TextAlign.center,
        style:
            (piccolo ? tema.textTheme.labelSmall : tema.textTheme.titleMedium)
                ?.copyWith(color: tema.hintColor),
      ),
    );
    return ColoredBox(
      color: tema.colorScheme.surfaceContainerHighest,
      child: Padding(
        padding: piccolo
            ? const EdgeInsets.all(6)
            : const EdgeInsets.fromLTRB(28, 24, 28, 16),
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
    _riusa(widget.stato.preferenze, _gruppo.text);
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
  const _Categoria(this.stato, this.canali, this.suggerite, this.salvata);

  final Stato stato;
  final List<Canale> canali;
  final List<String> suggerite;
  final VoidCallback salvata;

  @override
  State<_Categoria> createState() => _CategoriaState();
}

class _CategoriaState extends State<_Categoria> {
  late final _testo = TextEditingController(
    text: widget.canali.length == 1
        ? _categorieDi(
            widget.canali.single,
            widget.stato.preferenze.categorie,
          ).join('; ')
        : '',
  );

  @override
  void dispose() {
    _testo.dispose();
    super.dispose();
  }

  Future<String?> _salva() async {
    _riusa(widget.stato.preferenze, _testo.text);
    for (final c in widget.canali) {
      await widget.stato.studio.impostaGruppiCanale(
        id: c.id,
        gruppi: _testo.text,
      );
    }
    widget.salvata();
    widget.stato.ridisegna();
    return null;
  }

  @override
  Widget build(BuildContext context) => _Finestra(
    titolo: widget.canali.length == 1
        ? 'Categoria di ${widget.canali.single.nome}'
        : 'Categoria di ${widget.canali.length} canali',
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
class _RigaControllo extends StatelessWidget {
  const _RigaControllo();

  Future<void> _controlla(BuildContext context) async {
    final messaggi = ScaffoldMessenger.of(context);
    final errore = await Ambito.di(context).controllaCanali();
    if (errore != null) {
      messaggi.showSnackBar(SnackBar(content: Text(errore)));
    }
  }

  @override
  Widget build(BuildContext context) => Carica<List<Canale>>(
    compatto: true,
    leggi: (s) => s.studio.canali(),
    costruisci: (context, canali) {
      final controllo = Ambito.di(context).controllo;
      final quando = controllo.quando;
      return ValueListenableBuilder(
        valueListenable: controllo.avanzamento,
        builder: (context, avanzamento, _) => ListTile(
          leading: const Icon(Icons.network_check),
          title: const Text('Controllo dei canali'),
          subtitle: Text(switch (avanzamento) {
            (final fatti, final totale) when fatti < totale =>
              'Provati $fatti canali su $totale…',
            (_, _) => 'Riprovo quelli che non hanno risposto…',
            null when quando == null || quando.year < 2000 =>
              'Mai eseguito. Si ripete da solo una volta al giorno.',
            null =>
              'Ultimo il ${quando.day}/${quando.month} alle '
                  '${orario(quando.millisecondsSinceEpoch ~/ 1000)}: '
                  '${canali.where(controllo.spento).length} non rispondono, '
                  '${canali.where(controllo.viaVpn).length} con la VPN. '
                  'Si ripete da solo una volta al giorno.',
          }),
          trailing: OutlinedButton(
            onPressed: avanzamento != null || canali.isEmpty
                ? null
                : () => _controlla(context),
            child: const Text('Controlla ora'),
          ),
        ),
      );
    },
  );
}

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
      const _RigaControllo(),
      SwitchListTile(
        secondary: const Icon(Icons.smart_display_outlined),
        title: const Text('Anteprima dal vivo dei canali'),
        subtitle: const Text(
          'Mostra il video, senza audio, quando ti fermi su un canale. '
          'Spegnila se hai un limite di traffico.',
        ),
        value: Ambito.osserva(context).preferenze.anteprima,
        onChanged: Ambito.di(context).usaAnteprima,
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
