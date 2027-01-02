import 'package:material_ui/material_ui.dart';

import '../attivita.dart';
import '../elementi.dart';
import '../src/rust/api.dart';
import 'addon.dart';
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
        final sezioni = [
          if (errore != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(margine, 0, margine, 16),
              child: Text(
                'Alcuni dati non sono aggiornati: $errore',
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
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
        ];
        return CustomScrollView(
          slivers: [
            const SliverPadding(padding: EdgeInsets.only(top: 24)),
            const SliverToBoxAdapter(child: RigaContinua()),
            const GrigliaVoci(
              tipo: 'movie',
              titolo: _TitoloSezione('Film dai cataloghi'),
              righeIniziali: 2,
            ),
            const GrigliaVoci(
              tipo: 'series',
              titolo: _TitoloSezione('Serie dai cataloghi'),
              righeIniziali: 2,
            ),
            SliverList.list(children: sezioni),
            const SliverPadding(padding: EdgeInsets.only(bottom: 24)),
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

class _TitoloSezione extends StatelessWidget {
  const _TitoloSezione(this.testo);

  final String testo;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(margine, 8, margine, 4),
    child: Text(testo, style: Theme.of(context).textTheme.titleLarge),
  );
}

/// "Continua a guardare", da file e da stream. Si rilegge da sola: la Home
/// intorno resta ferma per non perdere lo scorrimento.
class RigaContinua extends StatelessWidget {
  const RigaContinua({super.key});

  @override
  Widget build(BuildContext context) => Carica<List<VoceContinua>>(
    compatto: true,
    leggi: (s) => s.studio.continuaAGuardare(),
    costruisci: (context, voci) => voci.isEmpty
        ? const SizedBox.shrink()
        : RigaScorrevole(
            nome: 'Continua a guardare',
            numero: voci.length,
            larghezza: 280,
            altezza: 158,
            elemento: (i) => _Continua(voci[i]),
          ),
  );
}

class _Continua extends StatelessWidget {
  const _Continua(this.voce);

  final VoceContinua voce;

  Future<void> _togli(BuildContext context) async {
    final stato = Ambito.di(context);
    await stato.studio.nascondi(opera: voce.visione.opera);
    stato.ridisegna();
  }

  @override
  Widget build(BuildContext context) {
    final v = voce.visione;
    final o = v.opera;
    final video = voce.video;
    final ripresa = v.posizioneMs > 0;
    final sigla = video?.episodio != null
        ? siglaEpisodio(video!)
        : siglaOpera(o);
    const icona = Icons.play_circle_outline;
    final riserva = ImmagineTmdb(
      voce.titolo.sfondo,
      Immagine.sfondo,
      icona: icona,
    );
    final web = voce.titolo.sfondo == null
        ? Uri.tryParse(o.immagine ?? '')
        : null;
    return Riquadro(
      immagine: Stack(
        fit: StackFit.expand,
        children: [
          web != null && (web.isScheme('http') || web.isScheme('https'))
              ? Image.network(
                  '$web',
                  fit: BoxFit.cover,
                  cacheWidth: 560,
                  errorBuilder: (_, _, _) => riserva,
                )
              : riserva,
          Align(
            alignment: Alignment.topRight,
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: IconButton.filledTonal(
                tooltip: 'Togli da qui',
                iconSize: 16,
                constraints: const BoxConstraints.tightFor(
                  width: 32,
                  height: 32,
                ),
                padding: EdgeInsets.zero,
                onPressed: () => _togli(context),
                icon: const Icon(Icons.close),
              ),
            ),
          ),
        ],
      ),
      titolo: voce.titolo.titolo,
      sopra: true,
      sottotitolo: [
        ripresa || sigla == null ? 'Riprendi' : 'Prossimo episodio',
        ?sigla,
        if (video == null) 'streaming',
      ].join(' · '),
      avanzamento: ripresa && v.durataMs > 0
          ? (v.posizioneMs / v.durataMs).clamp(0.0, 1.0)
          : null,
      onTap: () => video != null
          ? riproduci(context, video, voce.titolo)
          : apriOpera(context, o),
    );
  }
}
