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
  int _richiestaAddon = 0;
  List<Titolo> _titoli = const [];

  /// I film e le serie degli addon per il testo cercato.
  List<VoceFonte> _film = const [];
  List<VoceFonte> _serie = const [];

  /// Il genere scelto dal menu: passa all'addon come extra `genre=`, cosi
  /// il catalogo risponde con i titoli di quel genere e non solo i primi 100.
  String _genere = '';
  bool _inCorso = false;
  String? _errore;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _focus.requestFocus();
      _cerca('');
    });
    _caricaVociAddon();
  }

  @override
  void dispose() {
    _attesa?.cancel();
    _testo.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// Il testo cercato viaggia agli addon come extra `search=`: rispondono
  /// dal loro catalogo intero, non solo dalle voci già caricate.
  Future<void> _caricaVociAddon() async {
    final richiesta = ++_richiestaAddon;
    final testo = _testo.text;
    try {
      final risultati = await Future.wait([
        vociDiOgniAddon(context, 'movie', genere: _genere, testo: testo),
        vociDiOgniAddon(context, 'series', genere: _genere, testo: testo),
      ]);
      if (!mounted || richiesta != _richiestaAddon) return;
      setState(() {
        _film = risultati[0];
        _serie = risultati[1];
        // Senza voci sparisce anche il menu del genere: un filtro che non si
        // vede non deve restringere le ricerche seguenti.
        if (_film.isEmpty && _serie.isEmpty) _genere = '';
      });
    } catch (_) {
      // Senza cataloghi degli addon la ricerca locale resta funzionante.
      if (mounted && richiesta == _richiestaAddon) {
        setState(() => _film = _serie = const []);
      }
    }
  }

  /// Il menu del genere e dentro [GrigliaVoci]: quando cambia, la pagina
  /// ricarica i cataloghi dagli addon con il nuovo genere.
  void _cambiaGenere(String genere) {
    setState(() => _genere = genere);
    _caricaVociAddon();
  }

  /// Ogni lettera premiata riavvia la ricerca con un quarto di secondo
  /// di pausa: chi scrive in fretta fa una sola ricerca, non quattro.
  void _cambia(String testo) {
    _attesa?.cancel();
    _attesa = Timer(const Duration(milliseconds: 250), () {
      _cerca(testo);
      _caricaVociAddon();
    });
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
    final tuttoVuoto =
        testoVuoto &&
        !_inCorso &&
        _titoli.isEmpty &&
        _film.isEmpty &&
        _serie.isEmpty;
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
          child: tuttoVuoto
              ? const Messaggio(
                  icona: Icons.search_off,
                  testo: 'Nessun risultato.',
                )
              : CustomScrollView(
                  slivers: [
                    if (_titoli.isNotEmpty)
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(
                          margine,
                          8,
                          margine,
                          8,
                        ),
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
                    SliverToBoxAdapter(child: _sezioneAddon()),
                  ],
                ),
        ),
      ],
    );
  }

  /// Le voci che non sono già tra i risultati di TMDB mostrati sopra.
  List<VoceFonte> _inPiu(List<VoceFonte> voci, Tipo tipo) {
    final sopra = {
      for (final t in _titoli)
        if (t.tipo == tipo) 'tmdb:${t.tmdbId}',
    };
    return [
      for (final v in voci)
        if (!sopra.contains(v.voce.id)) v,
    ];
  }

  Widget _sezioneAddon() {
    final film = _inPiu(_film, Tipo.film);
    final serie = _inPiu(_serie, Tipo.serie);
    if (film.isEmpty && serie.isEmpty) return const SizedBox.shrink();
    final vuota = _titoli.isEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (film.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(margine, 16, margine, 4),
            child: Text(
              vuota ? 'Film dagli addon' : 'In più film dagli addon',
              style: Theme.of(context).textTheme.titleLarge,
            ),
          ),
          GrigliaVoci(
            voci: film,
            tipo: 'movie',
            righeIniziali: 2,
            alCambiarGenere: _cambiaGenere,
          ),
        ],
        if (serie.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(margine, 16, margine, 4),
            child: Text(
              vuota ? 'Serie dagli addon' : 'In più serie dagli addon',
              style: Theme.of(context).textTheme.titleLarge,
            ),
          ),
          GrigliaVoci(
            voci: serie,
            tipo: 'series',
            righeIniziali: 2,
            alCambiarGenere: _cambiaGenere,
          ),
        ],
      ],
    );
  }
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
