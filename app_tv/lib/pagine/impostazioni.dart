import 'package:material_ui/material_ui.dart';
import 'package:studio_comune/vpn.dart';

import '../elementi.dart';
import '../stato.dart';
import 'benvenuto.dart';

const _lingue = [('it-IT', 'Italiano'), ('en-US', 'English')];

class PaginaImpostazioni extends StatelessWidget {
  const PaginaImpostazioni({super.key});

  Future<void> _lingua(BuildContext context) async {
    final stato = Ambito.di(context);
    final l = await scegli(
      context,
      'Lingua di titoli e audio',
      _lingue,
      scelta: stato.preferenze.lingua,
    );
    if (l != null && l != stato.preferenze.lingua) await stato.cambiaLingua(l);
  }

  Future<void> _cancella(BuildContext context) async {
    final stato = Ambito.di(context);
    final si = await scegli(
      context,
      'Studio dimentica che cosa hai visto su questa TV e dove eri arrivato.',
      [(false, 'Annulla'), (true, "Cancella l'attività")],
    );
    if (si != true) return;
    try {
      await stato.studio.cancellaAttivita();
    } catch (e) {
      if (context.mounted) avvisa(context, 'Attività non cancellata: $e');
    }
    await stato.attivitaCambiata();
  }

  Future<void> _togli(BuildContext context, int i) async {
    final stato = Ambito.di(context);
    final a = stato.preferenze.addon[i];
    final si = await scegli(context, 'Togliere ${a.nome}?', [
      (false, 'Annulla'),
      (true, 'Togli'),
    ]);
    if (si == true) stato.togliAddon(a);
  }

  Future<void> _togliVpn(BuildContext context) async {
    final stato = Ambito.di(context);
    final si = await scegli(context, 'Togliere la VPN da questa TV?', [
      (false, 'Annulla'),
      (true, 'Togli'),
    ]);
    if (si == true) await stato.togliVpn();
  }

  static String _comeVa(StatoTv stato) => switch (stato.vpn.fase) {
    FaseVpn.collegamento => 'Mi collego…',
    FaseVpn.collegata => ['Collegata', ?stato.vpn.paese].join(' · '),
    FaseVpn.errore => stato.vpn.errore ?? 'Non funziona.',
    FaseVpn.spenta =>
      stato.preferenze.vpn
          ? 'Si collega quando apri un torrent.'
          : 'Scollegata.',
  };

  @override
  Widget build(BuildContext context) {
    final stato = Ambito.osserva(context);
    final addon = stato.preferenze.addon;
    Widget sezione(String nome) => Padding(
      padding: const EdgeInsets.only(top: 20, bottom: 10),
      child: Text(nome, style: const TextStyle(fontSize: 18)),
    );
    return ListView(
      padding: const EdgeInsets.fromLTRB(24, 20, margine, 28),
      children: [
        sezione('Configurazione'),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            Pulsante(
              'Configura dal telefono',
              icona: Icons.qr_code,
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute<void>(builder: (_) => const PaginaTelefono()),
              ),
            ),
            Pulsante(
              'Lingua: ${{for (final (c, n) in _lingue) c: n}[stato.preferenze.lingua]}',
              onTap: () => _lingua(context),
            ),
            Pulsante(
              'Aggiorna i cataloghi',
              icona: Icons.refresh,
              onTap: () => stato.aggiorna(forza: true),
            ),
          ],
        ),
        sezione('I tuoi addon'),
        if (addon.isEmpty)
          const Text('Nessuno: aggiungili dal telefono.')
        else
          for (final (i, a) in addon.indexed)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Selezionabile(
                colore: rialzo,
                onTap: () => _togli(context, i),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  // Il resto dell'indirizzo può contenere chiavi personali.
                  child: Text(
                    '${a.nome} · ${Uri.tryParse(a.base)?.host ?? ''}',
                  ),
                ),
              ),
            ),
        sezione('VPN'),
        if (!stato.vpnPronta)
          const Text('Serve solo per i torrent: mandala dal telefono.')
        else ...[
          Text(_comeVa(stato)),
          const SizedBox(height: 10),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              Pulsante(
                stato.vpn.socks == null ? 'Collega' : 'Scollega',
                icona: Icons.vpn_key_outlined,
                onTap: () => stato.usaVpn(stato.vpn.socks == null),
              ),
              Pulsante(
                'Togli la VPN',
                icona: Icons.delete_outline,
                onTap: () => _togliVpn(context),
              ),
            ],
          ),
        ],
        sezione('Attività'),
        Align(
          alignment: Alignment.centerLeft,
          child: Pulsante(
            "Cancella l'attività",
            icona: Icons.delete_outline,
            onTap: () => _cancella(context),
          ),
        ),
        sezione('Informazioni'),
        const Text(
          'Studio per la TV. Questo prodotto usa le API di TMDB ma non è '
          'approvato né certificato da TMDB. Disponibilità in streaming fornita '
          'da JustWatch.',
          style: TextStyle(color: Colors.white60),
        ),
      ],
    );
  }
}
