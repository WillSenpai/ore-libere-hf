import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../elementi.dart';
import '../src/rust/modelli.dart';
import '../src/rust/servizi.dart';
import '../stato.dart';

/// Nome, pagina dove si crea il Client ID e cosa scegliere lì.
extension on Servizio {
  String get nome => switch (this) {
    Servizio.trakt => 'Trakt',
    Servizio.simkl => 'Simkl',
  };

  String get registrazione => switch (this) {
    Servizio.trakt => 'https://app.trakt.tv/settings/apps',
    Servizio.simkl => 'https://simkl.com/settings/developer/',
  };

  String get istruzioni => switch (this) {
    Servizio.trakt =>
      'Crea un\'app con nome Studio e indirizzo di ritorno (redirect URI) '
          'http://localhost. Trakt chiede di collegare un account GitHub.',
    Servizio.simkl =>
      'Crea un\'app con nome Studio e tipo "TV, devices & command line".',
  };
}

String _quando(int secondi) {
  final d = DateTime.fromMillisecondsSinceEpoch(secondi * 1000);
  String due(int n) => '$n'.padLeft(2, '0');
  return '${due(d.day)}/${due(d.month)} alle ${due(d.hour)}:${due(d.minute)}';
}

class SezioneServizi extends StatelessWidget {
  const SezioneServizi({super.key});

  Future<void> _scollega(BuildContext context, Servizio s) async {
    final stato = Ambito.di(context);
    final conferma = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Scollegare ${s.nome}?'),
        content: const Text(
          'Quello che hai già in Studio e sul sito resta com\'è. Le modifiche '
          'non ancora inviate vanno perse.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Annulla'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Scollega'),
          ),
        ],
      ),
    );
    if (conferma != true) return;
    await stato.studio.scollega(servizio: s);
    stato.cambiato();
  }

  Future<void> _collega(BuildContext context, StatoServizio s) async {
    final stato = Ambito.di(context);
    final collegato = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _Collega(stato, s),
    );
    stato.cambiato();
    if (collegato ?? false) await stato.aggiorna();
  }

  String _descrizione(StatoServizio s) {
    final attesa = s.inCoda.toInt();
    return [
      if (!s.collegato)
        'Tiene allineati visti, punti di visione e lista con altri dispositivi.'
      else if (s.sincronizzatoIl == null)
        'Collegato'
      else
        'Collegato · sincronizzato il ${_quando(s.sincronizzatoIl!.toInt())}',
      if (attesa > 0)
        attesa == 1 ? '1 modifica da inviare' : '$attesa modifiche da inviare',
    ].join(' · ');
  }

  @override
  Widget build(BuildContext context) => Carica<List<StatoServizio>>(
    compatto: true,
    leggi: (s) => s.studio.statoServizi(),
    costruisci: (context, servizi) => Column(
      children: [
        for (final s in servizi)
          ListTile(
            title: Text(s.servizio.nome),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_descrizione(s)),
                if (s.collegato && s.errore != null)
                  Text(
                    s.errore!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
              ],
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (s.collegato)
                  TextButton(
                    onPressed: () => _scollega(context, s.servizio),
                    child: const Text('Scollega'),
                  ),
                if (!s.collegato || s.errore != null)
                  TextButton(
                    onPressed: () => _collega(context, s),
                    child: Text(s.collegato ? 'Ricollega' : 'Collega'),
                  ),
              ],
            ),
          ),
      ],
    ),
  );
}

/// Prima il Client ID, poi il codice da confermare sul sito, anche dal telefono.
class _Collega extends StatefulWidget {
  const _Collega(this.stato, this.servizio);

  final Stato stato;
  final StatoServizio servizio;

  @override
  State<_Collega> createState() => _CollegaState();
}

class _CollegaState extends State<_Collega> {
  late final _id = TextEditingController(text: widget.servizio.clientId);
  late final Servizio _servizio = widget.servizio.servizio;
  CodiceAccesso? _codice;
  String? _errore;
  bool _attesa = false;

  @override
  void dispose() {
    _id.dispose();
    // Ferma l'attesa anche se la finestra si chiude in altro modo.
    unawaited(widget.stato.studio.annullaAccesso(servizio: _servizio));
    super.dispose();
  }

  Future<void> _avvia() async {
    if (_attesa || _id.text.trim().isEmpty) return;
    setState(() {
      _attesa = true;
      _errore = null;
    });
    final studio = widget.stato.studio;
    try {
      final codice = await studio.collega(
        servizio: _servizio,
        clientId: _id.text,
      );
      if (!mounted) return;
      setState(() => _codice = codice);
      final riuscito = await studio.attendiAccesso(servizio: _servizio);
      if (mounted) Navigator.pop(context, riuscito);
    } catch (e) {
      if (mounted) {
        setState(() {
          _codice = null;
          _errore = '$e';
          _attesa = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final codice = _codice;
    final testi = Theme.of(context).textTheme;
    return AlertDialog(
      title: Text('Collega ${_servizio.nome}'),
      content: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 16,
          children: codice == null
              ? [
                  Text(_servizio.istruzioni),
                  TextButton(
                    onPressed: () =>
                        launchUrl(Uri.parse(_servizio.registrazione)),
                    child: const Text('Apri la pagina'),
                  ),
                  TextField(
                    controller: _id,
                    autofocus: true,
                    onSubmitted: (_) => _avvia(),
                    decoration: InputDecoration(
                      border: const OutlineInputBorder(),
                      labelText: 'Client ID',
                      errorText: _errore,
                      errorMaxLines: 3,
                    ),
                  ),
                  const Text(
                    'Visti e lista dei due lati vengono uniti: ciò che hai già '
                    'segnato in Studio viene inviato al tuo account.',
                  ),
                ]
              : [
                  const Text(
                    'Apri questo indirizzo, anche dal telefono, e conferma il '
                    'codice:',
                  ),
                  SelectableText(codice.indirizzo),
                  SelectableText(codice.codice, style: testi.displaySmall),
                  const Row(
                    spacing: 12,
                    children: [
                      SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      Text('In attesa della conferma…'),
                    ],
                  ),
                ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Annulla'),
        ),
        if (codice == null)
          FilledButton(
            onPressed: _attesa ? null : _avvia,
            child: Text(_attesa ? 'Richiesta in corso…' : 'Continua'),
          )
        else
          FilledButton(
            autofocus: true,
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: codice.codice));
              await launchUrl(Uri.parse(codice.indirizzo));
            },
            child: const Text('Copia il codice e apri'),
          ),
      ],
    );
  }
}
