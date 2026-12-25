import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../elementi.dart';
import '../fonti.dart';
import '../src/rust/api.dart';
import '../src/rust/stremio.dart';
import '../stato.dart';
import 'player.dart';

/// I cataloghi degli addon Stremio per un tipo di titolo.
class PaginaAddon extends StatefulWidget {
  const PaginaAddon({
    super.key,
    required this.tipo,
    required this.icona,
    required this.plurale,
  });

  /// Nome del protocollo: "movie" o "series".
  final String tipo;
  final IconData icona;
  final String plurale;

  @override
  State<PaginaAddon> createState() => _PaginaAddonState();
}

class _PaginaAddonState extends State<PaginaAddon> {
  List<Addon> _addons = const [];
  List<CatalogoAddon> _cataloghi = const [];
  List<VoceCanale> _voci = const [];
  Addon? _addon;
  CatalogoAddon? _catalogo;
  Object? _errore;
  bool _attesa = true;

  /// Chi arriva dopo aver cambiato scelta non deve coprire quella nuova.
  int _turno = 0;

  @override
  void initState() {
    super.initState();
    _carica();
  }

  /// Legge ciò che manca: gli addon, i cataloghi, le voci.
  Future<void> _carica() async {
    final turno = ++_turno;
    final suoi = Ambito.di(context).preferenze.addon;
    setState(() {
      _attesa = true;
      _errore = null;
      _voci = const [];
    });
    try {
      var addons = _addons;
      if (addons.isEmpty) {
        addons = [
          for (final a in [...await addonsStremio(), ...suoi])
            if (a.tipi.contains(widget.tipo)) a,
          // Catalogo integrato: senza di esso una pagina che dipende solo da
          // addon di stream rimarrebbe vuota.
          cinemeta,
        ];
      }
      // Il catalogo viene dalla prima fonte che ne ha uno: un addon che
      //只提供 stream non lascia la pagina muta.
      Addon? addon = _addon;
      var cataloghi = _cataloghi;
      if (addon == null || !addons.any((a) => a.id == addon!.id)) {
        (addon, cataloghi) = await catalogoPrimaFonte(
          addons,
          tipo: widget.tipo,
        );
      } else if (cataloghi.isEmpty) {
        try {
          cataloghi = await cataloghiStremio(addon: addon, tipo: widget.tipo);
        } catch (_) {
          cataloghi = const [];
        }
      }
      if (!mounted || turno != _turno) return;
      final catalogo = _catalogo ?? cataloghi.firstOrNull;
      setState(() {
        _addons = addons;
        _addon = addon;
        _cataloghi = cataloghi;
        _catalogo = catalogo;
      });
      final voci = addon == null || catalogo == null
          ? const <VoceCanale>[]
          : await canaliStremio(
              addon: addon,
              tipo: widget.tipo,
              catalogo: catalogo.id,
            );
      if (!mounted || turno != _turno) return;
      setState(() {
        _voci = voci;
        _attesa = false;
      });
    } catch (e) {
      if (!mounted || turno != _turno) return;
      setState(() {
        _errore = e;
        _attesa = false;
      });
    }
  }

  void _scegliAddon(Addon? addon) {
    if (addon == null || addon.id == _addon?.id) return;
    _addon = addon;
    _cataloghi = const [];
    _catalogo = null;
    _carica();
  }

  void _scegliCatalogo(CatalogoAddon catalogo) {
    if (catalogo.id == _catalogo?.id) return;
    _catalogo = catalogo;
    _carica();
  }

  Future<void> _apri(VoceCanale voce) async {
    final titolo = voce.nome ?? 'Senza titolo';
    if (widget.tipo != 'series') return _guarda(voce.id, titolo);
    final scelto = await showDialog<EpisodioAddon>(
      context: context,
      builder: (_) =>
          _SceltaEpisodio(addons: _addons, serie: voce.id, titolo: titolo),
    );
    if (scelto == null || !mounted) return;
    await _guarda(
      scelto.id,
      '$titolo · S${scelto.stagione} E${scelto.numero}',
    );
  }

  /// Gli stream non dipendono dall'addon del catalogo: si chiedono a tutte
  /// le fonti insieme, così nessuna pubblicazione resta senza sorgenti.
  Future<void> _guarda(String id, String titolo) async {
    final scelto = await showDialog<SorgenteStream>(
      context: context,
      builder: (_) => _SceltaStream(
        addons: _addons,
        tipo: widget.tipo,
        id: id,
        titolo: titolo,
      ),
    );
    if (scelto == null || !mounted) return;
    if (_web(scelto.url)) {
      await guardaIndirizzo(context, scelto.url!, titolo);
    } else {
      await launchUrl(Uri.parse(scelto.externalUrl!));
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (_addons.length > 1 || _cataloghi.length > 1)
        Padding(
          padding: const EdgeInsets.fromLTRB(margine, 16, margine, 0),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (_addons.length > 1)
                DropdownButton<Addon>(
                  value: _addon,
                  onChanged: _scegliAddon,
                  items: [
                    for (final a in _addons)
                      DropdownMenuItem(value: a, child: Text(a.nome)),
                  ],
                ),
              if (_cataloghi.length > 1)
                for (final c in _cataloghi)
                  ChoiceChip(
                    label: Text(c.nome),
                    selected: c.id == _catalogo?.id,
                    onSelected: (_) => _scegliCatalogo(c),
                  ),
            ],
          ),
        ),
      Expanded(child: _contenuto()),
    ],
  );

  Widget _contenuto() {
    if (_attesa) return const Center(child: CircularProgressIndicator());
    if (_errore == null && _addons.isEmpty) {
      return Messaggio(
        icona: widget.icona,
        testo:
            'Nessun addon disponibile per ${widget.plurale}.\n'
            'Puoi aggiungerne uno dalle Impostazioni.',
      );
    }
    if (_errore != null || _voci.isEmpty) {
      return Messaggio(
        icona: _errore == null ? widget.icona : Icons.cloud_off,
        testo: _errore == null
            ? 'Nessun contenuto da ${_addon!.nome}.'
            : '$_errore',
        azione: FilledButton(onPressed: _carica, child: const Text('Riprova')),
      );
    }
    return GridView.builder(
      padding: const EdgeInsets.fromLTRB(margine, 16, margine, margine),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: Locandina.larghezza + 20,
        mainAxisExtent: Locandina.altezza,
        crossAxisSpacing: 16,
        mainAxisSpacing: 20,
      ),
      itemCount: _voci.length,
      itemBuilder: (_, i) => Riquadro(
        titolo: _voci[i].nome ?? 'Senza titolo',
        immagine: _immagine(_voci[i].immagine),
        onTap: () => _apri(_voci[i]),
      ),
    );
  }

  Widget _immagine(String? indirizzo) {
    final segnaposto = ColoredBox(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: Center(child: Icon(widget.icona, size: 48)),
    );
    return _web(indirizzo)
        ? Image.network(
            indirizzo!,
            fit: BoxFit.cover,
            cacheWidth: 400,
            errorBuilder: (_, _, _) => segnaposto,
          )
        : segnaposto;
  }
}

/// Gli addon dell'utente, nelle impostazioni.
class SezioneAddon extends StatefulWidget {
  const SezioneAddon({super.key});

  @override
  State<SezioneAddon> createState() => _SezioneAddonState();
}

class _SezioneAddonState extends State<SezioneAddon> {
  final _indirizzo = TextEditingController();
  bool _attesa = false;
  String? _errore;

  @override
  void dispose() {
    _indirizzo.dispose();
    super.dispose();
  }

  Future<void> _aggiungi() async {
    if (_attesa) return;
    final stato = Ambito.di(context);
    setState(() {
      _attesa = true;
      _errore = null;
    });
    try {
      final addon = await stato.aggiungiAddon(_indirizzo.text);
      if (!mounted) return;
      _indirizzo.clear();
      avvisa(context, '${addon.nome} aggiunto.');
    } catch (e) {
      _errore = '$e';
    }
    if (mounted) setState(() => _attesa = false);
  }

  @override
  Widget build(BuildContext context) {
    final stato = Ambito.osserva(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final a in stato.preferenze.addon)
          ListTile(
            leading: const Icon(Icons.extension_outlined),
            title: Text(a.nome),
            // Il resto dell'indirizzo può contenere chiavi personali.
            subtitle: Text(
              [
                Uri.parse(a.base).host,
                if (a.tipi.contains('movie')) 'film',
                if (a.tipi.contains('series')) 'serie TV',
              ].join(' · '),
            ),
            trailing: IconButton(
              tooltip: 'Togli',
              onPressed: () => stato.togliAddon(a),
              icon: const Icon(Icons.close),
            ),
          ),
        Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 12,
            children: [
              Expanded(
                child: TextField(
                  controller: _indirizzo,
                  enabled: !_attesa,
                  onSubmitted: (_) => _aggiungi(),
                  decoration: InputDecoration(
                    border: const OutlineInputBorder(),
                    labelText: "Indirizzo dell'addon",
                    hintText: 'https://…/manifest.json',
                    helperText:
                        'Studio non verifica i contenuti: usa addon con titoli '
                        'che hai il diritto di vedere.',
                    helperMaxLines: 2,
                    errorText: _errore,
                    errorMaxLines: 3,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: FilledButton.icon(
                  onPressed: _attesa ? null : _aggiungi,
                  icon: const Icon(Icons.add),
                  label: Text(_attesa ? 'Controllo…' : 'Aggiungi'),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Gli indirizzi li decide l'addon: mai file locali o altri programmi.
bool _web(String? indirizzo) {
  final uri = indirizzo == null ? null : Uri.tryParse(indirizzo);
  return uri != null &&
      (uri.scheme == 'http' || uri.scheme == 'https') &&
      uri.host.isNotEmpty;
}

/// Finestra che carica un elenco, con errore e nuovo tentativo.
class _Finestra<T> extends StatefulWidget {
  const _Finestra({
    required this.titolo,
    required this.leggi,
    required this.costruisci,
  });

  final String titolo;
  final Future<T> Function() leggi;
  final Widget Function(T dati) costruisci;

  @override
  State<_Finestra<T>> createState() => _FinestraState<T>();
}

class _FinestraState<T> extends State<_Finestra<T>> {
  late Future<T> _dati = widget.leggi();

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.titolo),
    content: SizedBox(
      width: 520,
      height: 420,
      child: FutureBuilder<T>(
        future: _dati,
        builder: (context, s) {
          if (s.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (s.hasError) {
            return Messaggio(
              icona: Icons.cloud_off,
              testo: '${s.error}',
              azione: FilledButton(
                onPressed: () => setState(() {
                  _dati = widget.leggi();
                }),
                child: const Text('Riprova'),
              ),
            );
          }
          return widget.costruisci(s.data as T);
        },
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Chiudi'),
      ),
    ],
  );
}

class _SceltaStream extends StatelessWidget {
  const _SceltaStream({
    required this.addons,
    required this.tipo,
    required this.id,
    required this.titolo,
  });

  final List<Addon> addons;
  final String tipo;
  final String id;
  final String titolo;

  static int _ordine(SorgenteStream s) => _web(s.url)
      ? (s.notWebReady ? 1 : 0)
      : _web(s.externalUrl)
      ? 2
      : 3;

  @override
  Widget build(BuildContext context) => _Finestra<List<SorgenteStream>>(
    titolo: titolo,
    leggi: () => flussiDaTutti(addons, tipo: tipo, id: id),
    costruisci: (flussi) {
      if (flussi.isEmpty) {
        return const Messaggio(
          icona: Icons.videocam_off_outlined,
          testo: 'Nessuno stream disponibile.',
        );
      }
      final ordinati = [
        for (var o = 0; o < 4; o++) ...flussi.where((s) => _ordine(s) == o),
      ];
      return ListView.builder(
        itemCount: ordinati.length,
        itemBuilder: (context, i) {
          final s = ordinati[i];
          final ordine = _ordine(s);
          return ListTile(
            autofocus: i == 0,
            enabled: ordine < 3,
            leading: Icon(switch (ordine) {
              2 => Icons.open_in_new,
              3 => Icons.block,
              _ => Icons.play_arrow,
            }),
            title: Text(
              s.nome ?? 'Stream ${i + 1}',
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: switch (ordine) {
              2 => const Text('Si apre nel browser'),
              3 when s.infoHash != null => const Text(
                'Torrent: Studio non lo riproduce',
              ),
              3 => const Text('Formato non supportato'),
              _ => null,
            },
            onTap: () => Navigator.pop(context, s),
          );
        },
      );
    },
  );
}

class _SceltaEpisodio extends StatefulWidget {
  const _SceltaEpisodio({
    required this.addons,
    required this.serie,
    required this.titolo,
  });

  final List<Addon> addons;
  final String serie;
  final String titolo;

  @override
  State<_SceltaEpisodio> createState() => _SceltaEpisodioState();
}

class _SceltaEpisodioState extends State<_SceltaEpisodio> {
  int? _stagione;

  @override
  Widget build(BuildContext context) => _Finestra<List<EpisodioAddon>>(
    titolo: widget.titolo,
    leggi: () => episodiDaTutti(widget.addons, id: widget.serie),
    costruisci: (episodi) {
      if (episodi.isEmpty) {
        return const Messaggio(
          icona: Icons.tv_off_outlined,
          testo: 'Nessuna fonte elenca gli episodi di questa serie.',
        );
      }
      final stagioni = {for (final e in episodi) e.stagione};
      final stagione = _stagione ?? stagioni.first;
      final elenco = [
        for (final e in episodi)
          if (e.stagione == stagione) e,
      ];
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          DropdownButton<int>(
            value: stagione,
            onChanged: (v) => setState(() => _stagione = v),
            items: [
              for (final s in stagioni)
                DropdownMenuItem(
                  value: s,
                  child: Text(s == 0 ? 'Speciali' : 'Stagione $s'),
                ),
            ],
          ),
          Expanded(
            child: ListView.builder(
              itemCount: elenco.length,
              itemBuilder: (context, i) => ListTile(
                leading: Text('${elenco[i].numero}'),
                title: Text(elenco[i].titolo ?? 'Episodio ${elenco[i].numero}'),
                onTap: () => Navigator.pop(context, elenco[i]),
              ),
            ),
          ),
        ],
      );
    },
  );
}
