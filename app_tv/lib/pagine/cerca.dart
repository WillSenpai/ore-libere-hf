import 'package:material_ui/material_ui.dart';
import 'package:studio_comune/core.dart';

import '../elementi.dart';
import '../stato.dart';
import 'griglia.dart';
import 'scheda.dart';

class PaginaCerca extends StatefulWidget {
  const PaginaCerca({super.key});

  @override
  State<PaginaCerca> createState() => _PaginaCercaState();
}

class _PaginaCercaState extends State<PaginaCerca> {
  String _testo = '';
  List<Titolo> _titoli = const [];
  bool _inCorso = false;
  String? _errore;

  Future<void> _cerca() async {
    final stato = Ambito.di(context);
    final testo = (await stato.ponte.scrivi(
      'Cerca un film o una serie',
      _testo,
    ))?.trim();
    if (testo == null || testo.isEmpty || !mounted) return;
    final studio = stato.studio;
    setState(() {
      _testo = testo;
      _inCorso = true;
      _errore = null;
      _titoli = const [];
    });
    List<Titolo> trovati;
    try {
      trovati = await studio.cerca(testoCercato: testo);
    } catch (e) {
      _errore = 'Solo titoli già salvati: $e';
      trovati = await studio
          .cercaLocale(testoCercato: testo)
          .onError((_, _) => const []);
    }
    if (!mounted) return;
    setState(() {
      _titoli = trovati;
      _inCorso = false;
    });
  }

  @override
  Widget build(BuildContext context) => CustomScrollView(
    slivers: [
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 28, margine, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 12,
            children: [
              Pulsante(
                _testo.isEmpty ? 'Cerca un film o una serie' : _testo,
                icona: Icons.search,
                onTap: _cerca,
              ),
              if (_inCorso) const LinearProgressIndicator(),
              if (_errore != null) Text(_errore!),
              if (_testo.isNotEmpty && !_inCorso && _titoli.isEmpty)
                const Text('Nessun risultato.'),
            ],
          ),
        ),
      ),
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(24, 0, margine, 28),
        sliver: SliverGrid.builder(
          gridDelegate: delegatoGriglia,
          itemCount: _titoli.length,
          itemBuilder: (context, i) => locandinaTitolo(context, _titoli[i]),
        ),
      ),
    ],
  );
}
