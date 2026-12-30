import 'package:material_ui/material_ui.dart';

import '../cronologia.dart';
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
    return Carica<
      (
        List<VoceContinua>,
        List<Canale>,
        List<Titolo>,
        List<Riga>,
        List<Punto>,
      )
    >(
      leggi: (s) async => (
        await s.studio.continuaAGuardare(),
        [
          for (final c in await s.studio.canali())
            if (c.preferito) c,
        ],
        await s.studio.lista(),
        await s.studio.home(),
        s.cronologia.inCorso(),
      ),
      ricaricaAutomatica: false,
      costruisci: (context, dati) {
        final (continua, canali, lista, righe, inCorso) = dati;
        final piene = righe.where((r) => r.titoli.isNotEmpty).toList();
        if (continua.isEmpty &&
            canali.isEmpty &&
            lista.isEmpty &&
            piene.isEmpty &&
            inCorso.isEmpty) {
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
            if (continua.isNotEmpty)
              RigaScorrevole(
                nome: 'Continua a guardare',
                numero: continua.length,
                larghezza: 280,
                altezza: 206,
                elemento: (i) => _Continua(continua[i]),
              ),
            if (inCorso.isNotEmpty)
              RigaScorrevole(
                nome: 'In corso (dai cataloghi)',
                numero: inCorso.length,
                larghezza: 280,
                altezza: 206,
                elemento: (i) => _InCorsoAddon(inCorso[i]),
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

/// `ms` in hh:mm:ss, per i sottotitoli delle voci in corso.
String _hhmmss(int ms) {
  final d = Duration(milliseconds: ms);
  final h = d.inHours;
  final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
  final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
  return h > 0 ? '$h:$m:$s' : '$m:$s';
}

/// Una voce della sezione "in corso": i titoli degli addon a cui si è
/// arrivati ma non finiti. Toccandola si riapre la scelta dello stream:
/// l'URL salvato è scaduto, ma la posizione viene ripresa dal player.
class _InCorsoAddon extends StatelessWidget {
  const _InCorsoAddon(this.punto);

  final Punto punto;

  @override
  Widget build(BuildContext context) {
    // La chiave è "addon:<id>": l'id Stremio di un film è "tt1375666",
    // quello di un episodio "tt1375666:2:5" (due due punti dopo l'id).
    final id = punto.chiave.startsWith('addon:')
        ? punto.chiave.substring('addon:'.length)
        : punto.chiave;
    final serie = ':'.allMatches(id).length >= 2;
    return Riquadro(
      immagine: ImmagineTmdb(
        id,
        Immagine.sfondo,
        icona: Icons.play_circle_outline,
      ),
      titolo: punto.titolo,
      sottotitolo: punto.posizioneMs > 0 && punto.durataMs > 0
          ? 'Riprendi · ${_hhmmss(punto.posizioneMs)} su ${_hhmmss(punto.durataMs)}'
          : 'Iniziato a guardare',
      avanzamento: punto.posizioneMs > 0 && punto.durataMs > 0
          ? punto.posizioneMs / punto.durataMs
          : null,
      onTap: () => apriTitoloAddon(
        context,
        tipo: serie ? 'series' : 'movie',
        id: id,
        titolo: punto.titolo,
      ),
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
