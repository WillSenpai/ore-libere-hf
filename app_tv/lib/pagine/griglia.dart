import 'package:material_ui/material_ui.dart';
import 'package:studio_comune/cataloghi.dart';

import '../elementi.dart';
import '../stato.dart';
import 'scheda.dart';

const colonneGriglia = 6;
const delegatoGriglia = SliverGridDelegateWithFixedCrossAxisCount(
  crossAxisCount: colonneGriglia,
  mainAxisExtent: 226,
  crossAxisSpacing: 14,
);

/// Tutti i titoli dei cataloghi degli addon per "movie" o "series".
class PaginaGriglia extends StatefulWidget {
  const PaginaGriglia(this.tipo, {super.key});

  final String tipo;

  @override
  State<PaginaGriglia> createState() => _PaginaGrigliaState();
}

class _PaginaGrigliaState extends State<PaginaGriglia> {
  String _genere = '';
  final _scorri = ScrollController();

  @override
  void dispose() {
    _scorri.dispose();
    super.dispose();
  }

  Future<void> _scegliGenere(CaricatoreVoci c) async {
    final g = await scegli(context, 'Genere', [
      ('', 'Tutti'),
      for (final g in c.generi) (g, g),
    ], scelta: _genere);
    if (g == null || g == _genere || !mounted) return;
    setState(() => _genere = g);
    if (_scorri.hasClients) _scorri.jumpTo(0);
    c.carica(FiltriVoci(genere: g));
  }

  @override
  Widget build(BuildContext context) {
    final c = Ambito.osserva(context).voci(widget.tipo);
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        if (c.voci.isEmpty) {
          return c.inCorso
              ? const Center(child: CircularProgressIndicator())
              : Messaggio(
                  c.errore == null
                      ? 'Nessun titolo. Aggiungi un addon dalle Impostazioni.'
                      : 'Impossibile leggere i cataloghi.\n${c.errore}',
                  azione: Pulsante(
                    'Riprova',
                    onTap: () => c.carica(FiltriVoci(genere: _genere)),
                  ),
                );
        }
        final voci = filtraVoci(c.voci, FiltriVoci(genere: _genere));
        return CustomScrollView(
          controller: _scorri,
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 28, margine, 16),
                child: Row(
                  spacing: 16,
                  children: [
                    Pulsante(
                      _genere.isEmpty ? 'Genere: tutti' : 'Genere: $_genere',
                      icona: Icons.filter_list,
                      onTap: () => _scegliGenere(c),
                    ),
                    Expanded(
                      child: Text(
                        [
                          if (_genere.isNotEmpty || !c.inCorso)
                            '${voci.length} titoli',
                          if (c.inCorso) 'cerco ancora…',
                          if (!c.inCorso && c.errore != null)
                            'alcuni cataloghi non hanno risposto',
                        ].join(' · '),
                        style: const TextStyle(color: Colors.white60),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(24, 0, margine, 28),
              sliver: SliverGrid.builder(
                gridDelegate: delegatoGriglia,
                itemCount: voci.length,
                itemBuilder: (context, i) =>
                    locandinaVoce(context, widget.tipo, voci[i].voce),
              ),
            ),
          ],
        );
      },
    );
  }
}
