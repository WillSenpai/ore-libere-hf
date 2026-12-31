import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../attivita.dart';
import '../elementi.dart';
import '../estrattore.dart' show FlussoEstratto;
import '../flusso_rete.dart';
import '../fonti.dart';
import '../src/rust/api.dart';
import '../src/rust/modelli.dart';
import '../src/rust/stremio.dart';
import '../stato.dart';
import '../torrent.dart';
import 'dettaglio.dart';
import 'player.dart';
import 'scoperta.dart';

/// I cataloghi degli addon Stremio per un tipo di titolo.
class PaginaAddon extends StatelessWidget {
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
  Widget build(BuildContext context) => CustomScrollView(
    slivers: [
      GrigliaVoci(
        tipo: tipo,
        seVuota: (errore, riprova) => Messaggio(
          icona: errore != null ? Icons.cloud_off : icona,
          testo: errore != null
              ? 'Impossibile leggere i cataloghi.\n$errore'
              : 'Nessun contenuto per $plurale.\n'
                    'Aggiungi un addon dalle Impostazioni: il suo catalogo '
                    'comparirà qui.',
          azione: FilledButton.tonalIcon(
            onPressed: riprova,
            icon: const Icon(Icons.refresh),
            label: const Text('Riprova'),
          ),
        ),
      ),
    ],
  );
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

/// Apre una voce dei cataloghi degli addon dalle pagine Home, Cerca o
/// Scoperta: gli stream non dipendono dall'addon del catalogo, si chiedono
/// a tutte le fonti insieme, come fa la pagina degli addon.
Future<void> apriVoceAddon(
  BuildContext context, {
  required String tipo,
  required VoceCanale voce,
  int? tmdbId,
  EpisodioAddon? episodio,
}) async {
  final ambito = Ambito.di(context);
  final addons = [...await addonsStremio(), ...ambito.preferenze.addon];
  if (!context.mounted) return;
  final titolo = voce.nome ?? 'Senza titolo';
  if (tipo != 'series') {
    await _guardaVoce(
      context,
      addons,
      RifOpera(
        tipo: Tipo.film,
        tmdbId: tmdbId,
        addonId: voce.id,
        episodioId: voce.id,
        stagione: 0,
        episodio: 0,
        titolo: titolo,
        immagine: voce.immagine,
      ),
    );
    return;
  }
  // Se l'episodio è già stato scelto (es. toccato dalla pagina dettaglio)
  // si salta la finestra di scelta e si parte direttamente con lo stream.
  final scelto =
      episodio ??
      await showDialog<EpisodioAddon>(
        context: context,
        builder: (_) =>
            _SceltaEpisodio(addons: addons, serie: voce.id, titolo: titolo),
      );
  if (scelto == null || !context.mounted) return;
  await _guardaVoce(
    context,
    addons,
    RifOpera(
      tipo: Tipo.serie,
      tmdbId: tmdbId,
      addonId: voce.id,
      episodioId: scelto.id,
      stagione: scelto.stagione,
      episodio: scelto.numero,
      titolo: titolo,
      immagine: voce.immagine,
    ),
  );
}

/// Riprende un film o un episodio già iniziato: l'indirizzo di allora è
/// scaduto, quindi si sceglie di nuovo lo stream. Il player riparte dal punto
/// salvato.
Future<void> apriOpera(BuildContext context, RifOpera opera) async {
  final ambito = Ambito.di(context);
  final addons = [...await addonsStremio(), ...ambito.preferenze.addon];
  if (!context.mounted) return;
  if (opera.episodioId == null) {
    // Senza l'id degli addon si sceglie dalla scheda del titolo.
    final id = opera.tmdbId;
    if (id == null) {
      avvisa(context, 'Nessuna fonte per questo titolo.');
      return;
    }
    apriDettaglio(
      context,
      Titolo(
        tipo: opera.tipo,
        tmdbId: id,
        titolo: opera.titolo,
        titoloOriginale: '',
        trama: '',
        voto: 0,
        popolarita: 0,
      ),
    );
    return;
  }
  await _guardaVoce(context, addons, opera);
}

/// Toccando una voce dei cataloghi degli addon dalle pagine Home, Cerca o
/// Scoperta si apre la pagina di anteprima del titolo (trama, cast,
/// episodi, "Guarda") come per il catalogo principale: l'id su TMDB si
/// ricava dall'id IMDb oppure dal nome. Se la ricerca non riesce, per non
/// lasciare il tocco senza effetto si ripiega sulla scelta diretta dello
/// stream degli addon.
Future<void> apriVoceAddonDaLista(
  BuildContext context, {
  required String tipo,
  required VoceCanale voce,
}) async {
  final titolo = await _risolviTitolo(context, tipo: tipo, voce: voce);
  if (titolo != null) {
    if (context.mounted) apriDettaglio(context, titolo);
    return;
  }
  if (context.mounted) {
    await apriVoceAddon(context, tipo: tipo, voce: voce);
  }
}

/// Il titolo su TMDB che corrisponde alla voce di un addon, o `null`.
Future<Titolo?> _risolviTitolo(
  BuildContext context, {
  required String tipo,
  required VoceCanale voce,
}) async {
  final ambito = Ambito.di(context);
  final wanted = tipo == 'movie' ? Tipo.film : Tipo.serie;
  final nome = (voce.nome ?? '').trim();

  // 1) Con l'id IMDb, TMDB lo traduce col proprio endpoint di ricerca.
  if (RegExp(r'^tt\d+').hasMatch(voce.id)) {
    try {
      final token = (
        await tokenSalvato(cartellaDati: ambito.preferenze.cartella)
      )?.trim();
      if (token != null && token.isNotEmpty) {
        final id = await _trovaIdImdb(token, voce.id);
        if (id != null) {
          return Titolo(
            tipo: wanted,
            tmdbId: id,
            titolo: nome,
            titoloOriginale: nome,
            trama: '',
            voto: 0,
            popolarita: 0,
          );
        }
      }
    } catch (_) {
      // Chiave assente o rete che non risponde: si prova col nome.
    }
  }

  // 2) Col nome: la ricerca di TMDB, tenendo il primo risultato del tipo
  //    giusto. L'anteprima carica i dati veri dalla pagina di dettaglio.
  if (nome.isNotEmpty) {
    try {
      final risultati = await ambito.studio.cerca(testoCercato: nome).timeout(
        const Duration(seconds: 8),
      );
      for (final r in risultati) {
        if (r.tipo == wanted) return r;
      }
    } catch (_) {
      // Errore di rete: nessun anteprima, si ripiega sullo stream.
    }
  }
  return null;
}

/// L'id TMDB di un titolo noto per il suo id IMDb, o `null`.
Future<int?> _trovaIdImdb(String token, String externalId) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
  try {
    final richiesta = await client.getUrl(
      Uri.parse(
        'https://api.themoviedb.org/3/find/$externalId'
        '?external_source=imdb_id&language=it-IT',
      ),
    );
    richiesta.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
    richiesta.headers.set(HttpHeaders.acceptHeader, 'application/json');
    final risposta = await richiesta.close().timeout(
      const Duration(seconds: 8),
    );
    if (risposta.statusCode != 200) return null;
    final dati =
        jsonDecode(await risposta.transform(utf8.decoder).join())
        as Map<String, dynamic>;
    for (final chiave in const ['movie_results', 'tv_results']) {
      final elenco = dati[chiave] as List?;
      if (elenco == null || elenco.isEmpty || elenco.first is! Map) continue;
      final id = (elenco.first as Map<String, dynamic>)['id'];
      if (id is int) return id;
      return int.tryParse(id?.toString() ?? '');
    }
    return null;
  } finally {
    client.close(force: true);
  }
}

/// Come nella pagina degli addon, ma da funzione autonoma: mostra la
/// scelta dello stream e poi apre il video.
Future<void> _guardaVoce(
  BuildContext context,
  List<Addon> addons,
  RifOpera opera,
) async {
  final tipo = opera.tipo == Tipo.film ? 'movie' : 'series';
  final titolo = nomeOpera(opera);
  // La finestra di scelta restituisce sia lo stream toccato sia l'elenco
  // ordinato completo: serve al player per offrire alternative quando
  // quello scelto non parte.
  final esito = await showDialog<_EsitoScelta>(
    context: context,
    builder: (_) =>
        _SceltaStream(
          addons: addons,
          tipo: tipo,
          id: opera.episodioId!,
          titolo: titolo,
        ),
  );
  if (esito == null || !context.mounted) return;
  final scelto = esito.scelto;
  final alternative = esito.tutti
      .where((s) => !identico(s, scelto))
      .toList();
  // Le pagine estrattore si risolvono; gli stream diretti si aprono come sono,
  // con le intestazioni dichiarate dall'addon: senza, il server risponde 403.
  final stato = Ambito.di(context);
  if (eTorrent(scelto.url) && !await accettaTorrent(context)) return;
  final FlussoEstratto? flusso;
  try {
    flusso = await risolviSorgente(scelto, torrent: stato.torrent.apri);
  } on String catch (motivo) {
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(motivo)));
    }
    return;
  }
  if (!context.mounted) {
    unawaited(stato.torrent.ferma(flusso?.indirizzo));
    return;
  }
  if (flusso == null) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Questa sorgente non ha risposto: il file non può essere aperto '
          'perché l\'estrattore non ha restituito un link valido. '
          'Prova un\'altra sorgente dall\'elenco.',
        ),
      ),
    );
    return;
  }
  await guardaIndirizzo(
    context,
    flusso.indirizzo,
    titolo,
    intestazioni: flusso.intestazioni.isEmpty ? null : flusso.intestazioni,
    opera: opera,
    alternative: alternative,
  );
}

/// La prima volta spiega che cosa comporta un torrent. Falso se si rinuncia.
Future<bool> accettaTorrent(BuildContext context) async {
  final preferenze = Ambito.di(context).preferenze;
  if (preferenze.torrentAccettati) return true;
  final si = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Stai per aprire un torrent'),
      content: const SizedBox(
        width: 460,
        child: Text(
          'Il video arriva da altri utenti e, mentre lo guardi, ne invii dei '
          'pezzi ad altri.\n\n'
          'Studio lo fa solo attraverso la VPN: gli altri vedono il suo '
          'indirizzo, non il tuo, e se cade il torrent si ferma. Chi gestisce '
          'la VPN può comunque saperlo.\n\n'
          'Il file si cancella quando chiudi il video. Usalo solo per titoli '
          'che hai il diritto di vedere e condividere.',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Annulla'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Ho capito'),
        ),
      ],
    ),
  );
  if (si == true) preferenze.torrentAccettati = true;
  return si == true;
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

/// Un flusso fornito da ToastFlix: va mostrato in cima alla scelta.
bool _toastflix(SorgenteStream s) =>
    '${s.addon} ${s.nome ?? ''}'.toLowerCase().contains('toastflix');

/// Risultato della scelta dello stream: la voce toccata e l'elenco completo
/// (già ordinato), così il player può offrire alternative se quello scelto
/// non parte.
class _EsitoScelta {
  const _EsitoScelta({required this.scelto, required this.tutti});
  final SorgenteStream scelto;
  final List<SorgenteStream> tutti;
}

/// Due voci sono la stessa se puntano allo stesso indirizzo o allo stesso
/// file torrent.
bool identico(SorgenteStream a, SorgenteStream b) {
  if (a.infoHash != null || b.infoHash != null) {
    // Un pacchetto di episodi ha lo stesso hash per ogni file.
    return a.infoHash == b.infoHash && a.url == b.url;
  }
  return a.url == b.url && a.externalUrl == b.externalUrl;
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
      : eTorrent(s.url)
      ? 3
      : 4;

  @override
  Widget build(BuildContext context) => _Finestra<List<SorgenteStream>>(
    titolo: titolo,
    leggi: () => flussiDaTutti(addons, tipo: tipo, id: id),
    costruisci: (filtrati) {
      if (filtrati.isEmpty) {
        return const Messaggio(
          icona: Icons.videocam_off_outlined,
          testo: 'Nessuno stream disponibile.',
        );
      }
      final torrent = Ambito.osserva(context).torrent.pronto;
      // I flussi di ToastFlix stanno sempre in cima alla scelta, davanti a
      // ogni altro flusso; a parita, vale l'ordine di giocabilita. I torrent
      // vengono comunque dopo tutti gli stream web.
      final ordinati = filtrati
        ..sort((a, b) {
          final u = (eTorrent(a.url) ? 1 : 0) - (eTorrent(b.url) ? 1 : 0);
          if (u != 0) return u;
          final t = (_toastflix(b) ? 1 : 0) - (_toastflix(a) ? 1 : 0);
          if (t != 0) return t;
          return _ordine(a).compareTo(_ordine(b));
        });
      return ListView.builder(
        itemCount: ordinati.length,
        itemBuilder: (context, i) {
          final s = ordinati[i];
          final ordine = _ordine(s);
          return ListTile(
            autofocus: i == 0,
            enabled: ordine < 3 || ordine == 3 && torrent,
            leading: Icon(switch (ordine) {
              2 => Icons.open_in_new,
              3 when torrent => Icons.groups_outlined,
              3 || 4 => Icons.block,
              _ => Icons.play_arrow,
            }),
            title: Text(
              s.nome ?? 'Stream ${i + 1}',
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: switch (ordine) {
              3 => Text(
                torrent
                    ? 'Torrent'
                    : 'Torrent: collega la VPN nelle Impostazioni',
              ),
              4 => const Text('Formato non supportato'),
              _ => null,
            },
            onTap: () => Navigator.pop(
              context,
              _EsitoScelta(scelto: s, tutti: ordinati),
            ),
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
