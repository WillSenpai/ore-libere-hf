import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';

import '../stato.dart';
import '../vpn.dart';

/// Impostazioni della VPN dei canali TV.
class SezioneVpn extends StatelessWidget {
  const SezioneVpn({super.key});

  Future<void> _importa(BuildContext context) async {
    final stato = Ambito.di(context);
    final messaggi = ScaffoldMessenger.of(context);
    final file = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(label: 'WireGuard', extensions: ['conf']),
      ],
    );
    if (file == null) return;
    try {
      await stato.importaVpn(await File(file.path).readAsString());
    } catch (e) {
      messaggi.showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final stato = Ambito.osserva(context);
    final vpn = stato.vpn;
    final preferenze = stato.preferenze;
    final errore = Theme.of(context).colorScheme.error;
    if (!vpn.disponibile) {
      return const ListTile(
        leading: Icon(Icons.vpn_lock),
        title: Text('Non disponibile in questa copia di Studio.'),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!stato.vpnPronta)
          const ListTile(
            leading: Icon(Icons.vpn_lock),
            title: Text('Nessuna VPN'),
            subtitle: Text(
              'Scarica dal tuo fornitore un file di configurazione WireGuard '
              '(.conf) e importalo qui. Vale solo per i canali TV.',
            ),
          )
        else ...[
          SwitchListTile(
            secondary: const Icon(Icons.vpn_lock),
            title: const Text('Usa la VPN per i canali TV'),
            subtitle: Text(
              switch (vpn.fase) {
                FaseVpn.spenta => 'Spenta',
                FaseVpn.collegamento => 'Collegamento in corso…',
                FaseVpn.collegata =>
                  vpn.paese == null
                      ? 'Collegata'
                      : 'Collegata · esci da: ${vpn.paese}',
                FaseVpn.errore => vpn.errore ?? 'Non collegata',
              },
              style: vpn.fase == FaseVpn.errore
                  ? TextStyle(color: errore)
                  : null,
            ),
            value: preferenze.vpn,
            onChanged: stato.usaVpn,
          ),
          SwitchListTile(
            title: const Text('Anche per i canali che funzionano senza'),
            subtitle: const Text(
              'Di solito è meglio di no: con un server estero i canali '
              'riservati all’Italia smettono di funzionare.',
            ),
            value: preferenze.vpnOvunque,
            onChanged: preferenze.vpn ? stato.usaVpnOvunque : null,
          ),
        ],
        Padding(
          padding: const EdgeInsets.all(16),
          child: Wrap(
            spacing: 12,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: () => _importa(context),
                icon: const Icon(Icons.file_open),
                label: Text(
                  stato.vpnPronta ? 'Cambia file' : 'Importa file WireGuard',
                ),
              ),
              if (stato.vpnPronta)
                TextButton(
                  onPressed: stato.togliVpn,
                  child: const Text('Elimina'),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
