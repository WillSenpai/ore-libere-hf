import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../elementi.dart';
import '../src/rust/modelli.dart';
import 'scoperta.dart';
import '../stato.dart';

class PaginaCerca extends StatefulWidget {
  const PaginaCerca({super.key});

  @override
  State<PaginaCerca> createState() => _PaginaCercaState();
}

/// La ricerca: il testo filtra subito il catalogo già sul computer,
/// poi cerca anche su TMDB e sui cataloghi degli addon.
class _PaginaCercaState extends State<PaginaCerca> {
  final _testo = TextEditingController();
  final _focus = FocusNode();
  Timer? _attesa;
  int _richiesta = 0;
  List<Titolo> _titoli = const [];

  bool _inCorso = false;
  String? _errore;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _focus.requestFocus();
      _cerca('');
    });
  }

  @override
  void dispose() {
    _attesa?.cancel();
    _testo.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// Ogni lettera premiata riavvia la ricerca con un quarto di secondo
  /// di pausa: chi scrive in fretta fa una sola ricerca, non quattro.
  void _cambia(String testo) {
    _attesa?.cancel();
    _attesa = Timer(const Duration(milliseconds: 250), () => _cerca(testo));
  }

  Future<void> _cerca(String testo) async {
    final richiesta = ++_richiesta;
    bool superata() => !mounted || richiesta != _richiesta;
    final studio = Ambito.di(context).studio;
    setState(() {
      _inCorso = testo.trim().isNotEmpty;
      _errore = null;
    });
    try {
      final locali = await studio.cercaLocale(testoCercato: testo);
      if (superata()) return;
      setState(() => _titoli = locali);
      if (testo.trim().isEmpty) {
        if (!superata()) setState(() => _inCorso = false);
        return;
      }
      final tutti = await studio.cerca(testoCercato: testo);
      if (superata()) return;
      setState(() => _titoli = tutti);
    } catch (e) {
      if (!superata()) setState(() => _errore = '$e');
    } finally {
      if (!superata()) setState(() => _inCorso = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final testoVuoto = _testo.text.trim().isNotEmpty;
    final tuttoVuoto = testoVuoto && !_inCorso && _titoli.isEmpty;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(margine, 8, margine, 8),
          child: TextField(
            controller: _testo,
            focusNode: _focus,
            autofocus: true,
            onChanged: _cambia,
            textInputAction: TextInputAction.search,
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search),
              hintText: 'Cerca un film o una serie',
              border: OutlineInputBorder(),
            ),
          ),
        ),
        SizedBox(
          height: 4,
          child: _inCorso ? const LinearProgressIndicator() : null,
        ),
        if (_errore != null && !tuttoVuoto)
          Padding(
            padding: const EdgeInsets.fromLTRB(margine, 0, margine, 8),
            child: Text(
              'Solo risultati salvati: $_errore',
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        Expanded(
          child: CustomScrollView(
            slivers: [
              if (tuttoVuoto)
                const SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.all(margine),
                    child: Messaggio(
                      icona: Icons.search_off,
                      testo: 'Nessun risultato.',
                    ),
                  ),
                ),
              if (_titoli.isNotEmpty)
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(margine, 8, margine, 8),
                  sliver: SliverGrid(
                    gridDelegate:
                        const SliverGridDelegateWithMaxCrossAxisExtent(
                          maxCrossAxisExtent: Locandina.larghezza + 20,
                          mainAxisExtent: Locandina.altezza,
                          crossAxisSpacing: 16,
                          mainAxisSpacing: 20,
                        ),
                    delegate: SliverChildBuilderDelegate(
                      (context, i) => Locandina(_titoli[i]),
                      childCount: _titoli.length,
                    ),
                  ),
                ),
              _addon('movie', 'Film'),
              _addon('series', 'Serie'),
            ],
          ),
        ),
      ],
    );
  }

  /// La chiave tiene ferma la griglia, con i suoi filtri, quando sopra
  /// compaiono o spariscono i risultati della ricerca.
  Widget _addon(String tipo, String nome) => GrigliaVoci(
    key: ValueKey(tipo),
    tipo: tipo,
    righeIniziali: 2,
    titolo: Padding(
      padding: const EdgeInsets.fromLTRB(margine, 16, margine, 4),
      child: Text(
        _titoli.isEmpty
            ? '$nome dagli addon'
            : 'In più ${nome.toLowerCase()} dagli addon',
        style: Theme.of(context).textTheme.titleLarge,
      ),
    ),
  );
}

/// Campo di ricerca: prima i risultati già su disco, poi quelli di TMDB.
class Ricerca extends StatefulWidget {
  const Ricerca({super.key, required this.risultati, this.iniziale = ''});

  final Widget Function(List<Titolo> titoli) risultati;
  final String iniziale;

  @override
  State<Ricerca> createState() => _RicercaState();
}

class _RicercaState extends State<Ricerca> {
  late final _testo = TextEditingController(text: widget.iniziale);
  final _focus = FocusNode();
  Timer? _attesa;
  int _richiesta = 0;
  List<Titolo> _titoli = const [];
  bool _inCorso = false;
  String? _errore;

  @override
  void initState() {
    super.initState();
    // autofocus non basta: il focus è già sulla voce di menu appena premuta.
    WidgetsBinding.instance.addPostFrameCallback((_) => _focus.requestFocus());
    if (widget.iniziale.isNotEmpty) unawaited(_cerca(widget.iniziale));
  }

  @override
  void dispose() {
    _attesa?.cancel();
    _testo.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _cambia(String testo) {
    _attesa?.cancel();
    _attesa = Timer(
      const Duration(milliseconds: 350),
      () => unawaited(_cerca(testo)),
    );
  }

  Future<void> _cerca(String testo) async {
    final richiesta = ++_richiesta;
    bool superata() => !mounted || richiesta != _richiesta;
    final studio = Ambito.di(context).studio;
    setState(() {
      _inCorso = testo.trim().isNotEmpty;
      _errore = null;
    });
    try {
      final locali = await studio.cercaLocale(testoCercato: testo);
      if (superata()) return;
      setState(() => _titoli = locali);
      final tutti = await studio.cerca(testoCercato: testo);
      if (superata()) return;
      setState(() => _titoli = tutti);
    } catch (e) {
      if (!superata()) setState(() => _errore = '$e');
    } finally {
      if (!superata()) setState(() => _inCorso = false);
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(margine, 24, margine, 8),
        child: TextField(
          controller: _testo,
          focusNode: _focus,
          onChanged: _cambia,
          onSubmitted: (t) {
            _attesa?.cancel();
            unawaited(_cerca(t));
          },
          decoration: const InputDecoration(
            prefixIcon: Icon(Icons.search),
            hintText: 'Cerca un film o una serie',
            border: OutlineInputBorder(),
          ),
        ),
      ),
      SizedBox(
        height: 4,
        child: _inCorso ? const LinearProgressIndicator() : null,
      ),
      if (_errore != null && _titoli.isNotEmpty)
        Text('Solo risultati salvati: $_errore'),
      Expanded(
        child: _titoli.isNotEmpty
            ? widget.risultati(_titoli)
            : _errore != null
            ? Messaggio(icona: Icons.cloud_off, testo: _errore!)
            : _inCorso || _testo.text.trim().isEmpty
            ? const SizedBox.shrink()
            : const Messaggio(
                icona: Icons.search_off,
                testo: 'Nessun risultato.',
              ),
      ),
    ],
  );
}
