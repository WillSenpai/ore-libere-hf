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
  FiltriVoci _filtri = const FiltriVoci();
  final _ordina = FocusNode(debugLabel: 'Ordina');
  final _scorri = ScrollController();

  @override
  void dispose() {
    _scorri.dispose();
    _ordina.dispose();
    super.dispose();
  }

  void _filtra(CaricatoreVoci c, FiltriVoci filtri) {
    setState(() => _filtri = filtri);
    if (_scorri.hasClients) _scorri.jumpTo(0);
    c.carica(filtri);
  }

  /// Un filtro: mostra il valore scelto e apre l'elenco da cui cambiarlo.
  Widget _filtro(
    CaricatoreVoci c,
    String nome,
    String attuale,
    Map<String, String> valori,
    FiltriVoci Function(String) con, {
    String nessuno = 'Tutti',
    IconData? icona,
    FocusNode? nodo,
  }) => Pulsante(
    '$nome: ${attuale.isEmpty ? nessuno.toLowerCase() : valori[attuale] ?? attuale}',
    icona: icona,
    nodo: nodo,
    onTap: () async {
      final v = await scegli(context, nome, [
        ('', nessuno),
        for (final MapEntry(:key, :value) in valori.entries) (key, value),
      ], scelta: attuale);
      if (v != null && v != attuale && mounted) _filtra(c, con(v));
    },
  );

  Widget _barra(CaricatoreVoci c) {
    final FiltriVoci(:genere, :anno, :piattaforma, :ordinamento) = _filtri;
    FiltriVoci con({String? g, String? a, String? p, String? o}) => FiltriVoci(
      genere: g ?? genere,
      anno: a ?? anno,
      piattaforma: p ?? piattaforma,
      ordinamento: o ?? ordinamento,
    );
    Map<String, String> uguali(List<String> l) => {for (final v in l) v: v};
    return Wrap(
      spacing: 12,
      runSpacing: 10,
      children: [
        _filtro(
          c,
          'Genere',
          genere,
          uguali(c.generi),
          (v) => con(g: v),
          icona: Icons.filter_list,
        ),
        _filtro(c, 'Anno', anno, uguali(anniDi(c.voci)), (v) => con(a: v)),
        _filtro(
          c,
          'Piattaforma',
          piattaforma,
          uguali(c.piattaforme),
          (v) => con(p: v),
          nessuno: 'Tutte',
        ),
        _filtro(
          c,
          'Ordina',
          ordinamento,
          const {
            'titolo': 'Titolo (A-Z)',
            'anno-desc': 'Più recente',
            'anno-asc': 'Meno recente',
            'valutazione': 'Valutazione',
          },
          (v) => con(o: v),
          nessuno: 'Predefinito',
          nodo: _ordina,
        ),
        if (_filtri.attivi)
          Pulsante(
            'Cancella filtri',
            icona: Icons.filter_alt_off,
            onTap: () {
              // Questo pulsante sparisce: la selezione passa a quello accanto.
              _ordina.requestFocus();
              _filtra(c, const FiltriVoci());
            },
          ),
      ],
    );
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
                  azione: Pulsante('Riprova', onTap: () => c.carica(_filtri)),
                );
        }
        final voci = filtraVoci(c.voci, _filtri);
        return CustomScrollView(
          controller: _scorri,
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 28, margine, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 12,
                  children: [
                    _barra(c),
                    Text(
                      [
                        if (_filtri.attivi || !c.inCorso)
                          voci.length == 1
                              ? '1 titolo'
                              : '${voci.length} titoli',
                        if (c.inCorso) 'cerco ancora…',
                        if (!c.inCorso && c.errore != null)
                          'alcuni cataloghi non hanno risposto',
                      ].join(' · '),
                      style: const TextStyle(color: Colors.white60),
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
