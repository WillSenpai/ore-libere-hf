import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../elementi.dart';
import '../src/rust/modelli.dart';
import '../stato.dart';

class PaginaCerca extends StatelessWidget {
  const PaginaCerca({super.key});

  @override
  Widget build(BuildContext context) =>
      Ricerca(risultati: (titoli) => GrigliaTitoli(titoli));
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
