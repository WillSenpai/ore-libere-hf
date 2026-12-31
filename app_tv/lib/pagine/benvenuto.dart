import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../elementi.dart';
import '../ponte.dart';
import '../stato.dart';
import '../telefono.dart';

/// La prima configurazione: chiave TMDB e addon, dal telefono.
class PaginaBenvenuto extends StatelessWidget {
  const PaginaBenvenuto({super.key, this.errore});

  final String? errore;

  @override
  Widget build(BuildContext context) {
    final stato = Ambito.osserva(context);
    return Scaffold(
      body: DalTelefono(
        titolo: 'Benvenuto in Studio',
        errore: errore,
        azioni: [
          Pulsante(
            'Continua',
            key: ValueKey(stato.pronto),
            icona: Icons.arrow_forward,
            pieno: true,
            autofocus: stato.pronto,
            onTap: stato.pronto ? stato.configura : null,
          ),
        ],
      ),
    );
  }
}

class PaginaTelefono extends StatelessWidget {
  const PaginaTelefono({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    body: DalTelefono(
      titolo: 'Configura dal telefono',
      azioni: [
        Pulsante('Fatto', autofocus: true, onTap: () => Navigator.pop(context)),
      ],
    ),
  );
}

/// Il codice QR. Il server esiste solo finché questa schermata è aperta.
class DalTelefono extends StatefulWidget {
  const DalTelefono({
    super.key,
    required this.titolo,
    required this.azioni,
    this.errore,
  });

  final String titolo;
  final List<Widget> azioni;
  final String? errore;

  @override
  State<DalTelefono> createState() => _DalTelefonoState();
}

class _DalTelefonoState extends State<DalTelefono> {
  late final Ponte _ponte;
  late final AppLifecycleListener _vista;
  bool _nascosta = false;
  ServerTelefono? _server;
  String? _indirizzo;
  late String? _errore = widget.errore;

  @override
  void initState() {
    super.initState();
    _ponte = Ambito.di(context).ponte;
    // Col tasto Home la pagina resta in memoria: il server no.
    _vista = AppLifecycleListener(
      onHide: () {
        _nascosta = true;
        _chiudi();
      },
      onShow: () {
        _nascosta = false;
        _apri();
      },
    );
    _apri();
  }

  void _chiudi() {
    _server?.chiudi();
    _server = null;
    _indirizzo = null;
    _ponte.sveglia(false);
  }

  Future<void> _apri() async {
    final stato = Ambito.di(context);
    try {
      final server = await ServerTelefono.apri(
        usaChiave: stato.usaChiave,
        aggiungiAddon: stato.aggiungiAddon,
        addon: () => [for (final a in stato.preferenze.addon) (a.nome, a.base)],
        importaVpn: stato.importaVpn,
        cambiato: () {
          if (!mounted) return;
          setState(() {});
          if (!(_server?.aperto ?? true)) _ponte.sveglia(false);
        },
      );
      final indirizzo = await server.indirizzo();
      if (!mounted || _nascosta) return await server.chiudi();
      setState(() {
        _server = server;
        _indirizzo = indirizzo;
      });
      await _ponte.sveglia(true);
    } catch (e) {
      if (mounted) setState(() => _errore = '$e');
    }
  }

  @override
  void dispose() {
    _vista.dispose();
    _chiudi();
    super.dispose();
  }

  Future<void> _scrivi() async {
    final stato = Ambito.di(context);
    final v = (await stato.ponte.scrivi('Chiave TMDB', ''))?.trim();
    if (v == null || v.isEmpty) return;
    try {
      await stato.usaChiave(v);
      if (mounted) setState(() => _errore = null);
    } catch (e) {
      if (mounted) setState(() => _errore = '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final stato = Ambito.osserva(context);
    final server = _server;
    final aperto = server?.aperto ?? false;
    final indirizzo = _indirizzo;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: margine, vertical: 28),
      child: Row(
        spacing: 48,
        children: [
          SizedBox.square(
            dimension: 280,
            child: aperto && indirizzo != null
                ? ColoredBox(
                    color: Colors.white,
                    child: QrImageView(
                      data: indirizzo,
                      padding: const EdgeInsets.all(16),
                    ),
                  )
                : Center(
                    child: server == null
                        ? const CircularProgressIndicator()
                        : Text(
                            aperto
                                ? 'La TV non è in rete.'
                                : 'Il codice è scaduto.',
                          ),
                  ),
          ),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 14,
              children: [
                Text(widget.titolo, style: const TextStyle(fontSize: 28)),
                const Text(
                  'Inquadra il codice con il telefono, collegato alla stessa '
                  'rete Wi-Fi. Nella pagina che si apre incolla la chiave TMDB '
                  'e gli indirizzi dei tuoi addon. La VPN serve solo per i '
                  'torrent.',
                ),
                if (aperto && indirizzo != null)
                  Text(
                    indirizzo,
                    style: const TextStyle(color: oro, fontSize: 18),
                  ),
                Text(
                  [
                    stato.pronto
                        ? '✓ Chiave TMDB salvata'
                        : 'Chiave TMDB: manca',
                    'Addon tuoi: ${stato.preferenze.addon.length}',
                    if (stato.vpnPronta) '✓ VPN salvata',
                  ].join('   ·   '),
                ),
                if (_errore != null)
                  Text(
                    _errore!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    ...widget.azioni,
                    if (server != null && !(aperto && indirizzo != null))
                      Pulsante(
                        'Nuovo codice',
                        autofocus: true,
                        onTap: () {
                          _chiudi();
                          _apri();
                        },
                      ),
                    if (!stato.pronto)
                      Pulsante(
                        'Scrivi col telecomando',
                        autofocus: true,
                        onTap: _scrivi,
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
