import 'package:material_ui/material_ui.dart';

import '../elementi.dart';
import '../src/rust/api.dart';
import 'scoperta.dart';
import '../src/rust/modelli.dart';
import '../src/rust/tv.dart';
import '../stato.dart';
import 'player.dart';
import 'tv.dart';

class PaginaHome extends StatelessWidget {
  const PaginaHome({super.key});

  @override
  Widget build(BuildContext context) {
    final errore = Ambito.osserva(context).erroreRete;
    return Carica<(List<VoceContinua>, List<Canale>, List<Titolo>, List<Riga>)>(
      leggi: (s) async => (
        await s.studio.continuaAGuardare(),
        [
          for (final c in await s.studio.canali())
            if (c.preferito) c,
        ],
        await s.studio.lista(),
        await s.studio.home(),
      ),
      ricaricaAutomatica: false,
      costruisci: (context, dati) {
        final (continua, canali, lista, righe) = dati;
        final piene = righe.where((r) => r.titoli.isNotEmpty).toList();
        if (continua.isEmpty &&
            canali.isEmpty &&
            lista.isEmpty &&
            piene.isEmpty) {
          return errore == null
              ? const Center(child: CircularProgressIndicator())
              : Messaggio(
                  icona: Icons.cloud_off,
                  testo: errore,
                  azione: FilledButton(
                    onPressed: () => Ambito.di(context).aggiorna(),
                    child: const Text('Riprova'),
                  ),
                );
        }
        return ListView(
          padding: const EdgeInsets.only(top: 24, bottom: 24),
          children: [
            const _ListeAddon(),
            if (errore != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(margine, 0, margine, 16),
                child: Text(
                  'Alcuni dati non sono aggiornati: $errore',
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            if (continua.isNotEmpty)
              RigaScorrevole(
                nome: 'Continua a guardare',
                numero: continua.length,
                larghezza: 280,
                altezza: 206,
                elemento: (i) => _Continua(continua[i]),
              ),
            if (canali.isNotEmpty)
              RigaScorrevole(
                nome: 'Canali preferiti',
                numero: canali.length,
                larghezza: RiquadroCanale.larghezza,
                altezza: RiquadroCanale.altezza,
                elemento: (i) => RiquadroCanale(canali[i], canali: canali),
              ),
            if (lista.isNotEmpty) _riga('Da vedere', lista),
            for (final r in piene) _riga(r.nome, r.titoli),
          ],
        );
      },
    );
  }

  Widget _riga(String nome, List<Titolo> titoli) => RigaScorrevole(
    key: ValueKey(nome),
    nome: nome,
    numero: titoli.length,
    elemento: (i) => Locandina(titoli[i]),
  );
}

/// Le liste dei cataloghi degli addon (film e serie), con i filtri per
/// genere, anno e piattaforma e l'ordinamento: si caricano in silenzio e
/// spariscono se le fonti non rispondono.
class _ListeAddon extends StatefulWidget {
  const _ListeAddon();

  @override
  State<_ListeAddon> createState() => _ListeAddonState();
}

class _ListeAddonState extends State<_ListeAddon> {
  List<VoceFonte> _film = const [];
  List<VoceFonte> _serie = const [];

  /// Il genere scelto dal menu: passa all'addon come extra `genre=`, cosi
  /// il catalogo risponde con i titoli di quel genere e non solo i primi 100.
  String _genere = '';

  @override
  void initState() {
    super.initState();
    _carica();
  }

  Future<void> _carica() async {
    try {
      final risultati = await Future.wait([
        vociDiOgniAddon(context, 'movie', genere: _genere),
        vociDiOgniAddon(context, 'series', genere: _genere),
      ]);
      if (!mounted) return;
      setState(() {
        _film = risultati[0];
        _serie = risultati[1];
      });
    } catch (_) {
      // Le liste degli addon sono facoltative: in errore restano nascoste.
    }
  }

  /// Il menu del genere e dentro [GrigliaVoci]: quando cambia, la pagina
  /// ricarica i cataloghi dagli addon con il nuovo genere.
  void _cambiaGenere(String genere) {
    setState(() => _genere = genere);
    _carica();
  }

  @override
  Widget build(BuildContext context) {
    if (_film.isEmpty && _serie.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_film.isNotEmpty) ...[
          const _TitoloSezione('Film dai cataloghi'),
          GrigliaVoci(
            voci: _film,
            tipo: 'movie',
            righeIniziali: 2,
            alCambiarGenere: _cambiaGenere,
          ),
        ],
        if (_serie.isNotEmpty) ...[
          const _TitoloSezione('Serie dai cataloghi'),
          GrigliaVoci(
            voci: _serie,
            tipo: 'series',
            righeIniziali: 2,
            alCambiarGenere: _cambiaGenere,
          ),
        ],
      ],
    );
  }
}

class _TitoloSezione extends StatelessWidget {
  const _TitoloSezione(this.testo);

  final String testo;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(margine, 8, margine, 4),
    child: Text(testo, style: Theme.of(context).textTheme.titleLarge),
  );
}

class _Continua extends StatelessWidget {
  const _Continua(this.voce);

  final VoceContinua voce;

  @override
  Widget build(BuildContext context) {
    final v = voce.video;
    return Riquadro(
      immagine: ImmagineTmdb(
        voce.titolo.sfondo,
        Immagine.sfondo,
        icona: Icons.play_circle_outline,
      ),
      titolo: voce.titolo.titolo,
      sottotitolo: v.episodio == null
          ? 'Riprendi'
          : '${v.posizioneMs > 0 ? 'Riprendi' : 'Prossimo episodio'} · '
                '${siglaEpisodio(v)}',
      avanzamento: v.posizioneMs > 0 && v.durataMs > 0
          ? v.posizioneMs / v.durataMs
          : null,
      onTap: () => riproduci(context, v, voce.titolo),
    );
  }
}
