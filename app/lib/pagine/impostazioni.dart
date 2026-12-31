import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../elementi.dart';
import '../main.dart' show riavvia;
import '../opzioni.dart';
import '../stato.dart';
import 'addon.dart';
import 'benvenuto.dart';
import 'servizi.dart';
import 'tv.dart';
import 'vpn.dart';

const _lingue = {
  'it-IT': 'Italiano',
  'en-US': 'English',
  'es-ES': 'Español',
  'fr-FR': 'Français',
  'de-DE': 'Deutsch',
};

class PaginaImpostazioni extends StatelessWidget {
  const PaginaImpostazioni({super.key});

  Future<void> _aggiungi(BuildContext context) async {
    final stato = Ambito.di(context);
    final cartella = await getDirectoryPath(confirmButtonText: 'Aggiungi');
    if (cartella == null) return;
    await stato.studio.aggiungiCartella(percorso: cartella);
    stato.cambiato();
    await stato.aggiorna();
  }

  Future<void> _rimuovi(BuildContext context, String cartella) async {
    final stato = Ambito.di(context);
    final conferma = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Togliere la cartella?'),
        content: Text(
          '$cartella\n\nI file restano al loro posto. Si perdono i punti di '
          'visione e gli abbinamenti fatti a mano.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Annulla'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Togli'),
          ),
        ],
      ),
    );
    if (conferma != true) return;
    await stato.studio.rimuoviCartella(percorso: cartella);
    stato.cambiato();
  }

  @override
  Widget build(BuildContext context) {
    final stato = Ambito.osserva(context);
    final esito = stato.esitoLibreria;
    final testi = Theme.of(context).textTheme;
    Widget sezione(String nome) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 24, 16, 4),
      child: Text(nome, style: testi.titleMedium),
    );
    return ListView(
      padding: const EdgeInsets.fromLTRB(margine - 16, 8, margine - 16, 32),
      children: [
        sezione('Cartelle della libreria'),
        Carica<List<String>>(
          compatto: true,
          leggi: (s) => s.studio.cartelle(),
          costruisci: (context, cartelle) => Column(
            children: [
              for (final c in cartelle)
                ListTile(
                  leading: const Icon(Icons.folder_outlined),
                  title: Text(c),
                  subtitle: esito?.cartelleNonLette.contains(c) ?? false
                      ? const Text(
                          'Non leggibile: il disco è collegato? I file già '
                          'trovati restano in libreria.',
                        )
                      : null,
                  trailing: IconButton(
                    tooltip: 'Togli',
                    onPressed: () => _rimuovi(context, c),
                    icon: const Icon(Icons.close),
                  ),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            spacing: 12,
            children: [
              FilledButton.icon(
                onPressed: () => _aggiungi(context),
                icon: const Icon(Icons.add),
                label: const Text('Aggiungi cartella'),
              ),
              OutlinedButton(
                onPressed: stato.aggiornamento ? null : stato.aggiorna,
                child: Text(
                  stato.aggiornamento ? 'Lettura in corso…' : 'Rileggi ora',
                ),
              ),
              if (esito != null)
                Text('${esito.video} video, ${esito.daAbbinare} da abbinare'),
            ],
          ),
        ),
        sezione('Canali TV'),
        const SezioneTv(),
        sezione('VPN per i canali TV'),
        const SezioneVpn(),
        sezione('Addon per film e serie TV'),
        const SezioneAddon(),
        sezione('Riproduzione'),
        SwitchListTile(
          title: const Text('Video HDR nativo'),
          subtitle: const Text(
            'Per schermi HDR. Riavvia Studio; se il video non parte, usa da '
            'solo la modalità normale.',
          ),
          value: stato.motore == Motore.nativo,
          onChanged: (nativo) {
            final motore = nativo ? Motore.nativo : Motore.texture;
            stato.preferenze.motore = motore;
            riavvia(['--motore=${motore.name}']);
          },
        ),
        sezione('Attività'),
        const SezioneAttivita(),
        sezione('Catalogo'),
        ListTile(
          title: const Text('Lingua di titoli e trame'),
          trailing: DropdownButton(
            value: stato.preferenze.lingua,
            items: [
              for (final l in _lingue.entries)
                DropdownMenuItem(value: l.key, child: Text(l.value)),
            ],
            onChanged: (l) => l == null ? null : stato.cambiaLingua(l),
          ),
        ),
        ListTile(
          title: const Text('Token TMDB'),
          subtitle: Text(
            Platform.isWindows
                ? 'Conservato nel Gestore credenziali di Windows.'
                : 'Conservato in un file leggibile solo da te.',
          ),
          trailing: TextButton(
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute<void>(
                builder: (_) => const PaginaBenvenuto(annullabile: true),
              ),
            ),
            child: const Text('Cambia'),
          ),
        ),
        sezione('Trakt e Simkl'),
        const SezioneServizi(),
        sezione('Informazioni'),
        const _VoceVersione(),
        ListTile(
          title: const Text(
            'This product uses the TMDB API but is not endorsed or certified '
            'by TMDB.',
          ),
          subtitle: const Text(
            'Disponibilità in streaming fornita da JustWatch. Studio usa Trakt '
            'e Simkl ma non è approvato né certificato da loro.',
          ),
          onTap: () => launchUrl(Uri.parse('https://www.themoviedb.org')),
        ),
      ],
    );
  }
}

/// Registrazione di ciò che si guarda.
class SezioneAttivita extends StatelessWidget {
  const SezioneAttivita({super.key});

  Future<void> _cancella(BuildContext context) async {
    final stato = Ambito.di(context);
    final conferma = await confermaCancellazione(
      context,
      'Cancellare tutta l\'attività?',
      'Studio dimentica film ed episodi visti, punti di ripresa e storico. '
          'Non si può annullare. Ciò che è su Trakt o Simkl resta lì, e può '
          'tornare con la sincronizzazione.',
    );
    if (!conferma) return;
    String esito;
    try {
      await stato.studio.cancellaAttivita();
      esito = 'Attività cancellata.';
    } catch (e) {
      esito = 'Attività non cancellata: $e';
    }
    await stato.attivitaCambiata();
    if (context.mounted) avvisa(context, esito);
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Carica<bool>(
        compatto: true,
        leggi: (s) => s.studio.registraAttivita(),
        costruisci: (context, attiva) => SwitchListTile(
          title: const Text('Ricorda ciò che guardo'),
          subtitle: const Text(
            'Film ed episodi, da file e da stream: resta tutto su questo PC. '
            'In pausa non si salvano nemmeno i punti di ripresa, e Trakt e '
            'Simkl non ricevono ciò che si riproduce.',
          ),
          value: attiva,
          onChanged: (v) async {
            final stato = Ambito.di(context);
            await stato.studio.impostaRegistraAttivita(attiva: v);
            stato.ridisegna();
          },
        ),
      ),
      ListTile(
        title: const Text('Cancella tutta l\'attività'),
        trailing: TextButton(
          onPressed: () => _cancella(context),
          child: const Text('Cancella'),
        ),
      ),
    ],
  );
}

/// Mostra la versione instalata, leggibile dal pacchetto compilato.
class _VoceVersione extends StatelessWidget {
  const _VoceVersione();

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<PackageInfo>(
      future: PackageInfo.fromPlatform(),
      builder: (context, snapshot) {
        final info = snapshot.data;
        return ListTile(
          title: const Text('Versione'),
          subtitle: Text(info == null ? '…' : 'Studio ${info.version} (build ${info.buildNumber})'),
        );
      },
    );
  }
}
