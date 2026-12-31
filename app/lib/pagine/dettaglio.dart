import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../attivita.dart';
import '../elementi.dart';
import '../fonti.dart';
import '../src/rust/api.dart';
import '../src/rust/modelli.dart';
import '../src/rust/stremio.dart';
import '../stato.dart';
import 'addon.dart';
import 'libreria.dart';
import 'player.dart';

void apriDettaglio(BuildContext context, Titolo titolo) => Navigator.push(
  context,
  MaterialPageRoute<void>(builder: (_) => PaginaDettaglio(titolo)),
);

class PaginaDettaglio extends StatelessWidget {
  const PaginaDettaglio(this.titolo, {super.key});

  final Titolo titolo;

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: {
      const SingleActivator(LogicalKeyboardKey.escape): () =>
          Navigator.maybePop(context),
    },
    child: Scaffold(
      body: Stack(
        children: [
          Carica<(Dettaglio, List<Video>, bool, List<Visione>)>(
            leggi: (s) async => (
              await s.studio.dettaglio(tipo: titolo.tipo, id: titolo.tmdbId),
              await s.studio.videoDi(tipo: titolo.tipo, id: titolo.tmdbId),
              await s.studio.inLista(tipo: titolo.tipo, id: titolo.tmdbId),
              await s.studio.visioniDi(
                tipo: titolo.tipo,
                tmdbId: titolo.tmdbId,
              ),
            ),
            costruisci: (context, d) => _Scheda(d.$1, d.$2, d.$3, d.$4),
          ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: IconButton.filledTonal(
              tooltip: 'Indietro',
              onPressed: () => Navigator.maybePop(context),
              icon: const Icon(Icons.arrow_back),
            ),
          ),
        ],
      ),
    ),
  );
}

class _Scheda extends StatefulWidget {
  const _Scheda(this.d, this.video, this.inLista, this.visioni);

  final Dettaglio d;
  final List<Video> video;
  final bool inLista;
  final List<Visione> visioni;

  @override
  State<_Scheda> createState() => _SchedaState();
}

class _SchedaState extends State<_Scheda> {
  Dettaglio get d => widget.d;
  List<Video> get video => widget.video;
  bool get inLista => widget.inLista;

  /// Il film, o la serie intera quando serve solo a indicare il titolo.
  RifOpera get _titolo => RifOpera(
    tipo: d.titolo.tipo,
    tmdbId: d.titolo.tmdbId,
    addonId: d.imdbId,
    episodioId: d.imdbId,
    stagione: 0,
    episodio: 0,
    titolo: d.titolo.titolo,
  );

  /// Lo stream interrotto più di recente, se non c'è un file da cui riprendere.
  Visione? get _interrotto {
    if (video.any((v) => v.posizioneMs > 0)) return null;
    final interrotti = [
      for (final v in widget.visioni)
        if (v.posizioneMs > 0 && v.opera.episodioId != null) v,
    ]..sort((a, b) => (b.guardatoIl ?? 0).compareTo(a.guardatoIl ?? 0));
    return interrotti.firstOrNull;
  }

  Future<void> _dimentica(BuildContext context) async {
    final stato = Ambito.di(context);
    final conferma = await confermaCancellazione(
      context,
      'Cancellare l\'attività?',
      'Studio dimentica che cosa hai visto di «${d.titolo.titolo}» e dove eri '
          'arrivato. Ciò che è su Trakt o Simkl resta lì, e può tornare con '
          'la sincronizzazione.',
    );
    if (!conferma) return;
    try {
      await stato.studio.cancellaAttivita(titolo: _titolo);
    } catch (e) {
      if (context.mounted) avvisa(context, 'Attività non cancellata: $e');
    }
    await stato.attivitaCambiata();
  }

  /// Riproduce un episodio tramite gli addon. L'id di un episodio Stremio
  /// è `imdbId:stagione:episodio` e va bene così per tutte le fonti, quindi
  /// si salta la finestra di scelta degli episodi e si chiedono subito gli
  /// stream per quello toccato.
  void _guardaEpisodioAddon(int stagione, int numero, String nome) async {
    final id = d.imdbId;
    if (id == null || id.isEmpty) return;
    // Usa l'id autentico dell'episodio com'è restituito dagli addon, se
    // disponibile; l'id convenzionale è solo il ripiego.
    EpisodioAddon? trovato;
    try {
      final ambito = Ambito.di(context);
      final addons = [...await addonsStremio(), ...ambito.preferenze.addon];
      // Timeout breve: se gli addon sono lenti o restituiscono liste vuote,
      // si ripiega subito sull'id convenzionale invece di far attendere il tap.
      final episodi = await episodiDaTutti(
        addons,
        id: id,
      ).timeout(const Duration(seconds: 8));
      for (final e in episodi) {
        if (e.stagione == stagione && e.numero == numero) {
          trovato = e;
          break;
        }
      }
    } catch (_) {
      // Errore di rete o addon irraggiungibile: si ripiega sull'id
      // convenzionale più sotto.
    }
    if (!mounted) return;
    // Se non trovato, usa un ID di fallback
    final episodioDaUsare =
        trovato ??
        EpisodioAddon(
          id: '$id:$stagione:$numero',
          titolo: nome,
          stagione: stagione,
          numero: numero,
        );
    apriVoceAddon(
      context,
      tipo: 'series',
      tmdbId: d.titolo.tmdbId,
      voce: VoceCanale(id: id, nome: d.titolo.titolo, generi: const []),
      episodio: episodioDaUsare,
    );
  }

  /// Gli addon possono servire gli episodi? Basta un id IMDb: il check
  /// preventivo dà falsi negativi (molti addon non elencano mai gli episodi
  /// ma li trasmettono con l'id convenzionale tt...:S:E) e per questo
  /// disattivava il pulsante e bloccava la scelta degli episodi. La verifica
  /// utile la fa il tap, che mostra "Nessuno stream disponibile" se non c'è.
  bool get _addonPerEpisodi => d.imdbId != null && d.imdbId!.isNotEmpty;

  /// Cosa parte con "Riproduci": l'interrotto, il primo non visto o il primo.
  Video? get _prossimo {
    for (final prova in <bool Function(Video)>[
      (v) => v.posizioneMs > 0,
      (v) => !v.visto,
      (_) => true,
    ]) {
      final trovati = video.where(prova);
      if (trovati.isNotEmpty) return trovati.first;
    }
    return null;
  }

  Future<void> _lista(BuildContext context) async {
    final stato = Ambito.di(context);
    await stato.studio.impostaLista(
      tipo: d.titolo.tipo,
      id: d.titolo.tmdbId,
      dentro: !inLista,
    );
    stato.cambiato();
  }

  @override
  Widget build(BuildContext context) {
    final t = d.titolo;
    final tema = Theme.of(context);
    final fondo = tema.colorScheme.surface;
    final prossimo = _prossimo;
    final serie = t.tipo == Tipo.serie;
    final interrotto = _interrotto;
    final visto = widget.visioni.any((v) => v.visto);
    return ListView(
      padding: EdgeInsets.zero,
      children: [
        Stack(
          children: [
            Positioned.fill(child: ImmagineTmdb(t.sfondo, Immagine.sfondo)),
            Positioned.fill(
              child: ColoredBox(color: fondo.withValues(alpha: 0.65)),
            ),
            // Sfumatura solo in basso: su tutta l'altezza alcuni driver
            // grafici la disegnano spezzata.
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: 100,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [fondo.withValues(alpha: 0), fondo],
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(margine, 88, margine, 32),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                spacing: 32,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: SizedBox(
                      width: 220,
                      height: 330,
                      child: ImmagineTmdb(
                        t.poster,
                        Immagine.posterGrande,
                        icona: Icons.movie_outlined,
                      ),
                    ),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 12,
                      children: [
                        Text(t.titolo, style: tema.textTheme.displaySmall),
                        Text(
                          [
                            if (t.anno != null) '${t.anno}',
                            if (d.durataMinuti != null)
                              _durata(d.durataMinuti!),
                            if (serie)
                              d.stagioni.where((s) => s.numero > 0).length == 1
                                  ? '1 stagione'
                                  : '${d.stagioni.where((s) => s.numero > 0).length} stagioni',
                            ...d.generi,
                            if (t.voto > 0)
                              'TMDB ${t.voto.toStringAsFixed(1).replaceAll('.', ',')}',
                          ].join(' · '),
                          style: TextStyle(color: tema.hintColor),
                        ),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 720),
                          child: Text(
                            t.trama.isEmpty
                                ? 'Trama non disponibile in questa lingua.'
                                : t.trama,
                            style: tema.textTheme.bodyLarge,
                          ),
                        ),
                        if (d.autori.isNotEmpty)
                          Text(
                            '${serie ? 'Creata da' : 'Regia di'} '
                            '${d.autori.join(', ')}',
                          ),
                        const SizedBox(height: 4),
                        Wrap(
                          spacing: 12,
                          runSpacing: 12,
                          children: [
                            if (interrotto != null)
                              FilledButton.icon(
                                autofocus: true,
                                onPressed: () =>
                                    apriOpera(context, interrotto.opera),
                                icon: const Icon(Icons.play_arrow),
                                label: Text(
                                  [
                                    'Riprendi',
                                    ?siglaOpera(interrotto.opera),
                                    'in streaming',
                                  ].join(' '),
                                ),
                              ),
                            if (prossimo != null)
                              FilledButton.icon(
                                autofocus: interrotto == null,
                                onPressed: () =>
                                    riproduci(context, prossimo, t),
                                icon: const Icon(Icons.play_arrow),
                                label: Text(
                                  [
                                    prossimo.posizioneMs > 0
                                        ? 'Riprendi'
                                        : 'Riproduci',
                                    if (prossimo.episodio != null)
                                      siglaEpisodio(prossimo),
                                  ].join(' '),
                                ),
                              ),
                            OutlinedButton.icon(
                              autofocus: prossimo == null && interrotto == null,
                              onPressed: () => _lista(context),
                              icon: Icon(inLista ? Icons.check : Icons.add),
                              label: const Text('Da vedere'),
                            ),
                            if (!serie)
                              OutlinedButton.icon(
                                onPressed: () =>
                                    Ambito.di(context).segna([_titolo], !visto),
                                icon: Icon(
                                  visto
                                      ? Icons.check_circle
                                      : Icons.check_circle_outline,
                                ),
                                label: Text(visto ? 'Visto' : 'Segna visto'),
                              ),
                            if (d.imdbId != null && d.imdbId!.isNotEmpty)
                              OutlinedButton.icon(
                                key: const Key('addon'),
                                onPressed: () => apriVoceAddon(
                                  context,
                                  tipo: t.tipo == Tipo.film
                                      ? 'movie'
                                      : 'series',
                                  tmdbId: t.tmdbId,
                                  voce: VoceCanale(
                                    id: d.imdbId!,
                                    nome: t.titolo,
                                    generi: const [],
                                  ),
                                ),
                                icon: const Icon(Icons.smart_display_outlined),
                                label: const Text('Guarda'),
                              ),
                            if (d.trailer != null)
                              OutlinedButton.icon(
                                onPressed: () => launchUrl(
                                  Uri.https('www.youtube.com', '/watch', {
                                    'v': d.trailer!,
                                  }),
                                ),
                                icon: const Icon(Icons.ondemand_video),
                                label: const Text('Trailer'),
                              ),
                            if (d.doveGuardarlo != null)
                              OutlinedButton.icon(
                                onPressed: () =>
                                    launchUrl(Uri.parse(d.doveGuardarlo!)),
                                icon: const Icon(Icons.open_in_new),
                                label: const Text('Dove guardarlo'),
                              ),
                            if (widget.visioni.isNotEmpty)
                              IconButton(
                                tooltip: 'Cancella l\'attività',
                                onPressed: () => _dimentica(context),
                                icon: const Icon(Icons.delete_outline),
                              ),
                          ],
                        ),
                        if (d.streaming.isNotEmpty)
                          Text(
                            'In streaming su ${d.streaming.join(', ')} '
                            '(dati JustWatch)',
                            style: TextStyle(color: tema.hintColor),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        if (serie && d.stagioni.isNotEmpty)
          _Episodi(
            d,
            video,
            widget.visioni,
            suAddon: _addonPerEpisodi ? _guardaEpisodioAddon : null,
          )
        else if (video.isNotEmpty)
          _File(video, t),
        if (d.cast.isNotEmpty)
          RigaScorrevole(
            nome: 'Interpreti',
            numero: d.cast.length,
            larghezza: 120,
            altezza: 224,
            elemento: (i) => _Volto(d.cast[i]),
          ),
      ],
    );
  }
}

String _durata(int minuti) =>
    minuti < 60 ? '$minuti min' : '${minuti ~/ 60} h ${minuti % 60} min';

class _Volto extends StatelessWidget {
  const _Volto(this.persona);

  final Interprete persona;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Expanded(
        child: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: ImmagineTmdb(
            persona.foto,
            Immagine.volto,
            icona: Icons.person_outline,
          ),
        ),
      ),
      const SizedBox(height: 8),
      Text(persona.nome, maxLines: 1, overflow: TextOverflow.ellipsis),
      Text(
        persona.personaggio,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(color: Theme.of(context).hintColor, fontSize: 12),
      ),
    ],
  );
}

class _File extends StatelessWidget {
  const _File(this.video, this.titolo);

  final List<Video> video;
  final Titolo titolo;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(margine - 16, 0, margine - 16, 24),
    child: Column(
      children: [
        for (final v in video)
          ListTile(
            leading: const Icon(Icons.insert_drive_file_outlined),
            title: Text(v.percorso.split(Platform.pathSeparator).last),
            onTap: () => riproduci(context, v, titolo),
            trailing: AzioniVideo(v),
          ),
      ],
    ),
  );
}

/// "Visto" e correzione dell'abbinamento per un singolo file.
class AzioniVideo extends StatelessWidget {
  const AzioniVideo(this.video, {super.key});

  final Video video;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      IconButton(
        tooltip: video.visto ? 'Segna come non visto' : 'Segna come visto',
        icon: Icon(
          video.visto ? Icons.check_circle : Icons.check_circle_outline,
        ),
        onPressed: () async {
          final stato = Ambito.di(context);
          await stato.studio.segnaVisto(video: video.id, visto: !video.visto);
          stato.cambiato();
        },
      ),
      IconButton(
        tooltip: 'Non è questo titolo',
        icon: const Icon(Icons.edit_outlined),
        onPressed: () => abbina(context, video),
      ),
    ],
  );
}

class _Episodi extends StatefulWidget {
  const _Episodi(this.d, this.video, this.visioni, {this.suAddon});

  final Dettaglio d;
  final List<Video> video;
  final List<Visione> visioni;

  /// Se non null, toccare un episodio senza file locale lo fa partire
  /// tramite gli addon.
  final void Function(int stagione, int numero, String nome)? suAddon;

  @override
  State<_Episodi> createState() => _EpisodiState();
}

class _EpisodiState extends State<_Episodi> {
  late int _stagione = _iniziale();

  /// La stagione che si sta guardando, altrimenti la prima vera.
  int _iniziale() {
    final numeri = widget.d.stagioni.map((s) => s.numero).toList();
    final guardate = [
      for (final v in widget.visioni)
        if (v.guardatoIl != null && numeri.contains(v.opera.stagione)) v,
    ]..sort((a, b) => b.guardatoIl!.compareTo(a.guardatoIl!));
    if (guardate.firstOrNull case final ultima?) {
      final n = ultima.opera.stagione;
      final totale = widget.d.stagioni.firstWhere((s) => s.numero == n).episodi;
      final viste = [
        for (final v in widget.visioni)
          if (v.opera.stagione == n && v.visto) v.opera.episodio,
      ];
      // Tutta vista, o appena finito l'ultimo episodio.
      final finita =
          viste.length >= totale ||
          (ultima.visto && ultima.opera.episodio >= totale);
      return finita && numeri.contains(n + 1) ? n + 1 : n;
    }
    for (final v in widget.video) {
      if (!v.visto && numeri.contains(v.stagione)) return v.stagione!;
    }
    return numeri.firstWhere((n) => n > 0, orElse: () => numeri.first);
  }

  Video? _file(Episodio e) {
    for (final v in widget.video) {
      final primo = v.episodio;
      if (v.stagione == _stagione &&
          primo != null &&
          e.numero >= primo &&
          e.numero <= (v.episodioFine ?? primo)) {
        return v;
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 24),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(margine, 0, margine, 8),
          child: DropdownButton(
            value: _stagione,
            items: [
              for (final s in widget.d.stagioni)
                DropdownMenuItem(
                  value: s.numero,
                  child: Text('${s.nome} (${s.episodi} episodi)'),
                ),
            ],
            onChanged: (n) => setState(() => _stagione = n ?? _stagione),
          ),
        ),
        Carica<List<Episodio>>(
          key: ValueKey(_stagione),
          leggi: (s) => s.studio.episodi(
            serie: widget.d.titolo.tmdbId,
            stagione: _stagione,
          ),
          costruisci: (context, episodi) => Padding(
            padding: const EdgeInsets.symmetric(horizontal: margine - 16),
            child: Column(
              children: [
                if (_usciti(episodi) case final usciti when usciti.isNotEmpty)
                  _tutta(context, usciti),
                for (final e in episodi) _episodio(context, e),
              ],
            ),
          ),
        ),
      ],
    ),
  );

  Visione? _visione(Episodio e) {
    for (final v in widget.visioni) {
      if (v.opera.stagione == _stagione && v.opera.episodio == e.numero) {
        return v;
      }
    }
    return null;
  }

  RifOpera _opera(Episodio e) {
    final imdb = widget.d.imdbId;
    return RifOpera(
      tipo: Tipo.serie,
      tmdbId: widget.d.titolo.tmdbId,
      addonId: imdb,
      episodioId: imdb == null ? null : '$imdb:$_stagione:${e.numero}',
      stagione: _stagione,
      episodio: e.numero,
      titolo: widget.d.titolo.titolo,
    );
  }

  /// Quelli che si possono già aver visto.
  List<Episodio> _usciti(List<Episodio> episodi) {
    final oggi = DateTime.now().toIso8601String().substring(0, 10);
    return [
      for (final e in episodi)
        if (_file(e) != null ||
            (e.data != null && e.data!.compareTo(oggi) <= 0))
          e,
    ];
  }

  Widget _tutta(BuildContext context, List<Episodio> usciti) {
    final vista = usciti.every((e) => _visione(e)?.visto ?? false);
    return Align(
      alignment: Alignment.centerLeft,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: TextButton.icon(
          onPressed: () =>
              Ambito.di(context)
                  .segna([for (final e in usciti) _opera(e)], !vista),
          icon: Icon(vista ? Icons.remove_done : Icons.done_all),
          label: Text(
            vista
                ? 'Segna la stagione come non vista'
                : 'Segna la stagione come vista',
          ),
        ),
      ),
    );
  }

  Widget _episodio(BuildContext context, Episodio e) {
    final file = _file(e);
    final visione = _visione(e);
    final visto = visione?.visto ?? false;
    final viaAddon = file == null && widget.suAddon != null;
    return ListTile(
      enabled: file != null || viaAddon,
      leading: SizedBox(
        width: 100,
        height: 56,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: Stack(
            fit: StackFit.expand,
            children: [
              ImmagineTmdb(e.immagine, Immagine.fotogramma),
              if (visione != null &&
                  visione.posizioneMs > 0 &&
                  visione.durataMs > 0)
                Align(
                  alignment: Alignment.bottomCenter,
                  child: LinearProgressIndicator(
                    value: visione.posizioneMs / visione.durataMs,
                    minHeight: 4,
                  ),
                ),
            ],
          ),
        ),
      ),
      title: Text('${e.numero}. ${e.nome}'),
      subtitle: Text(e.trama, maxLines: 2, overflow: TextOverflow.ellipsis),
      onTap: file != null
          ? () => riproduci(context, file, widget.d.titolo)
          : viaAddon
          ? () => widget.suAddon!(_stagione, e.numero, e.nome)
          : null,
      trailing: file == null
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: visto ? 'Segna come non visto' : 'Segna come visto',
                  icon: Icon(
                    visto ? Icons.check_circle : Icons.check_circle_outline,
                  ),
                  onPressed: () =>
                      Ambito.di(context).segna([_opera(e)], !visto),
                ),
                if (viaAddon)
                  IconButton(
                    tooltip: 'Guarda con un addon',
                    icon: const Icon(Icons.smart_display_outlined),
                    onPressed: () =>
                        widget.suAddon!(_stagione, e.numero, e.nome),
                  ),
              ],
            )
          : AzioniVideo(file),
    );
  }
}
