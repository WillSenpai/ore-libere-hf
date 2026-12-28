import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../elementi.dart';
import '../src/rust/modelli.dart';
import '../stato.dart';
import 'cerca.dart';
import 'player.dart';

enum _Vista { film, serie, daVedere, daAbbinare }

class PaginaLibreria extends StatefulWidget {
  const PaginaLibreria({super.key, required this.apriImpostazioni});

  final VoidCallback apriImpostazioni;

  @override
  State<PaginaLibreria> createState() => _PaginaLibreriaState();
}

class _PaginaLibreriaState extends State<PaginaLibreria> {
  _Vista _vista = _Vista.film;

  @override
  Widget build(BuildContext context) =>
      Carica<(List<String>, List<Titolo>, List<Titolo>, List<Video>)>(
        leggi: (s) async => (
          await s.studio.cartelle(),
          await s.studio.libreria(),
          await s.studio.lista(),
          await s.studio.nonAbbinati(),
        ),
        costruisci: (context, dati) {
          final (cartelle, titoli, daVedere, daAbbinare) = dati;
          if (cartelle.isEmpty && _vista != _Vista.daVedere) {
            return Messaggio(
              icona: Icons.create_new_folder_outlined,
              testo:
                  'Scegli le cartelle dove tieni film e serie: Studio li '
                  'riconosce dal nome del file.',
              azione: FilledButton(
                onPressed: widget.apriImpostazioni,
                child: const Text('Aggiungi una cartella'),
              ),
            );
          }
          final film = titoli.where((t) => t.tipo == Tipo.film).toList();
          final serie = titoli.where((t) => t.tipo == Tipo.serie).toList();
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(margine, 24, margine, 16),
                child: SegmentedButton(
                  showSelectedIcon: false,
                  segments: [
                    ButtonSegment(
                      value: _Vista.film,
                      label: Text('Film (${film.length})'),
                    ),
                    ButtonSegment(
                      value: _Vista.serie,
                      label: Text('Serie (${serie.length})'),
                    ),
                    ButtonSegment(
                      value: _Vista.daVedere,
                      label: Text('Da vedere (${daVedere.length})'),
                    ),
                    ButtonSegment(
                      value: _Vista.daAbbinare,
                      label: Text('Da abbinare (${daAbbinare.length})'),
                    ),
                  ],
                  selected: {_vista},
                  onSelectionChanged: (v) => setState(() => _vista = v.single),
                ),
              ),
              Expanded(
                child: switch (_vista) {
                  _Vista.film => _griglia(film, 'Nessun film trovato.'),
                  _Vista.serie => _griglia(serie, 'Nessuna serie trovata.'),
                  _Vista.daVedere =>
                      _griglia(daVedere, 'Nessun titolo da vedere.'),
                  _Vista.daAbbinare => _daAbbinare(daAbbinare),
                },
              ),
            ],
          );
        },
      );

  Widget _griglia(List<Titolo> titoli, String vuoto) => titoli.isEmpty
      ? Messaggio(icona: Icons.video_library_outlined, testo: vuoto)
      : GrigliaTitoli(titoli);

  Widget _daAbbinare(List<Video> video) {
    if (video.isEmpty) {
      return const Messaggio(
        icona: Icons.check_circle_outline,
        testo: 'Tutti i file hanno un titolo.',
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.symmetric(horizontal: margine - 16),
      itemCount: video.length,
      itemBuilder: (context, i) {
        final v = video[i];
        return ListTile(
          title: Text(v.percorso.split(Platform.pathSeparator).last),
          subtitle: Text(v.percorso, maxLines: 1),
          onTap: () => riproduci(context, v, null),
          trailing: TextButton(
            onPressed: () => abbina(context, v),
            child: const Text('Abbina'),
          ),
        );
      },
    );
  }
}

/// Sceglie a mano il titolo di un file.
Future<void> abbina(BuildContext context, Video video) async {
  final stato = Ambito.di(context);
  final scelto = await showDialog<Titolo>(
    context: context,
    builder: (context) => Dialog(
      child: SizedBox(
        width: 640,
        height: 560,
        child: Ricerca(
          iniziale: video.nome,
          risultati: (titoli) => ListView.builder(
            padding: const EdgeInsets.all(16),
            itemCount: titoli.length,
            itemBuilder: (context, i) => ListTile(
              leading: SizedBox(
                width: 36,
                child: ImmagineTmdb(titoli[i].poster, Immagine.poster),
              ),
              title: Text(titoli[i].titolo),
              subtitle: Text(descrizioneBreve(titoli[i])),
              onTap: () => Navigator.pop(context, titoli[i]),
            ),
          ),
        ),
      ),
    ),
  );
  if (scelto == null) return;
  try {
    await stato.studio.abbina(
      video: video.id,
      tipo: scelto.tipo,
      id: scelto.tmdbId,
    );
    stato.cambiato();
  } catch (e) {
    if (context.mounted) avvisa(context, '$e');
  }
}
