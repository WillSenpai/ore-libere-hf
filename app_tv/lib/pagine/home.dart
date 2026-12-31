import 'package:material_ui/material_ui.dart';
import 'package:studio_comune/attivita.dart';
import 'package:studio_comune/core.dart';

import '../elementi.dart';
import '../stato.dart';
import 'scheda.dart';

class PaginaHome extends StatelessWidget {
  const PaginaHome({super.key});

  @override
  Widget build(BuildContext context) =>
      Carica<(List<VoceContinua>, List<Titolo>, List<Riga>)>(
        leggi: (s) async => (
          await s.studio.continuaAGuardare(),
          await s.studio.lista(),
          await s.studio.home(),
        ),
        costruisci: (context, dati) {
          final stato = Ambito.osserva(context);
          final (continua, lista, righe) = dati;
          final sezioni = <Widget Function()>[
            if (stato.erroreRete != null)
              () => Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, margine, 16),
                child: Text(
                  'Alcuni dati non sono aggiornati: ${stato.erroreRete}',
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            if (continua.isNotEmpty)
              () => RigaTv(
                nome: 'Continua a guardare',
                numero: continua.length,
                altezza: 172,
                elemento: (i) => _continua(context, continua[i]),
              ),
            if (lista.isNotEmpty) () => _titoli(context, 'Da vedere', lista),
            () => const _Voci('movie', 'Film dai cataloghi'),
            () => const _Voci('series', 'Serie dai cataloghi'),
            for (final r in righe)
              if (r.titoli.isNotEmpty) () => _titoli(context, r.nome, r.titoli),
          ];
          return ListView.builder(
            padding: const EdgeInsets.symmetric(vertical: 28),
            itemCount: sezioni.length,
            itemBuilder: (_, i) => sezioni[i](),
          );
        },
      );

  Widget _titoli(BuildContext context, String nome, List<Titolo> titoli) =>
      RigaTv(
        nome: nome,
        numero: titoli.length,
        elemento: (i) => locandinaTitolo(context, titoli[i]),
      );

  Widget _continua(BuildContext context, VoceContinua voce) {
    final v = voce.visione;
    final sigla = siglaOpera(v.opera);
    return Locandina(
      titolo: voce.titolo.titolo,
      sottotitolo: [
        v.posizioneMs > 0 || sigla == null ? 'Riprendi' : 'Prossimo episodio',
        ?sigla,
      ].join(' · '),
      tmdb: voce.titolo.sfondo,
      web: v.opera.immagine,
      formato: Immagine.sfondo,
      larghezza: 214,
      altezza: 120,
      avanzamento: v.posizioneMs > 0 && v.durataMs > 0
          ? v.posizioneMs / v.durataMs
          : null,
      onTap: () => apriOpera(context, v.opera),
    );
  }
}

class _Voci extends StatelessWidget {
  const _Voci(this.tipo, this.nome);

  final String tipo;
  final String nome;

  @override
  Widget build(BuildContext context) {
    final c = Ambito.osserva(context).voci(tipo);
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) => c.voci.isEmpty
          ? const SizedBox.shrink()
          : RigaTv(
              nome: nome,
              numero: c.voci.length.clamp(0, 40),
              elemento: (i) => locandinaVoce(context, tipo, c.voci[i].voce),
            ),
    );
  }
}
