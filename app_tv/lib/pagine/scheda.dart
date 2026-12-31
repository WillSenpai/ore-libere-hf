import 'package:material_ui/material_ui.dart';
import 'package:studio_comune/attivita.dart';
import 'package:studio_comune/core.dart';
import 'package:studio_comune/fonti.dart';
import 'package:studio_comune/titolo_voce.dart';

import '../elementi.dart';
import '../stato.dart';
import 'stream.dart';

Widget locandinaTitolo(BuildContext context, Titolo t) {
  final segno = Ambito.osserva(context).segni.diTmdb(t.tipo, t.tmdbId);
  return Locandina(
    titolo: t.titolo,
    tmdb: t.poster,
    visto: segno?.visto ?? false,
    avanzamento: segno?.avanzamento,
    onTap: () => apriScheda(context, t),
  );
}

Widget locandinaVoce(BuildContext context, String tipo, VoceCanale v) {
  final segno = Ambito.osserva(context).segni
      .diAddon(tipo == 'movie' ? Tipo.film : Tipo.serie, v.id);
  return Locandina(
    titolo: v.nome ?? 'Senza titolo',
    web: v.immagine,
    visto: segno?.visto ?? false,
    avanzamento: segno?.avanzamento,
    onTap: () => apriVoce(context, tipo, v),
  );
}

void apriScheda(BuildContext context, Titolo t) => Navigator.push(
  context,
  MaterialPageRoute<void>(builder: (_) => PaginaScheda(t)),
);

/// Riprende un'opera già iniziata: l'indirizzo di allora è scaduto, quindi si
/// sceglie di nuovo lo stream.
void apriOpera(BuildContext context, RifOpera o) {
  if (o.episodioId != null) {
    apriStream(context, o);
  } else if (o.tmdbId != null) {
    apriScheda(
      context,
      Titolo(
        tipo: o.tipo,
        tmdbId: o.tmdbId!,
        titolo: o.titolo,
        titoloOriginale: '',
        trama: '',
        voto: 0,
        popolarita: 0,
      ),
    );
  }
}

/// Apre la scheda di una voce degli addon. Se TMDB non la conosce si passa
/// subito agli stream.
Future<void> apriVoce(
  BuildContext context,
  String tipo,
  VoceCanale voce,
) async {
  final stato = Ambito.di(context);
  final titolo = await _attendi(
    context,
    titoloDiVoce(
      (nome) => stato.studio.cerca(testoCercato: nome),
      cartella: stato.preferenze.cartella,
      tipo: tipo,
      voce: voce,
    ),
  );
  if (!context.mounted) return;
  if (titolo != null) return apriScheda(context, titolo);
  RifOpera opera(String id, int stagione, int numero) => RifOpera(
    tipo: tipo == 'movie' ? Tipo.film : Tipo.serie,
    addonId: voce.id,
    episodioId: id,
    stagione: stagione,
    episodio: numero,
    titolo: voce.nome ?? 'Senza titolo',
    immagine: voce.immagine,
  );
  if (tipo == 'movie') return apriStream(context, opera(voce.id, 0, 0));
  final episodi = await _attendi(
    context,
    addonsStremio().then(
      (a) => episodiDaTutti([...a, ...stato.preferenze.addon], id: voce.id),
    ),
  );
  if (!context.mounted) return;
  if (episodi == null || episodi.isEmpty) {
    return avvisa(context, 'Nessuna fonte elenca gli episodi di questa serie.');
  }
  final e = await scegli(context, voce.nome ?? 'Episodi', [
    for (final e in episodi)
      (e, 'S${e.stagione} E${e.numero} · ${e.titolo ?? ''}'),
  ]);
  if (e == null || !context.mounted) return;
  apriStream(context, opera(e.id, e.stagione, e.numero));
}

/// Mostra l'attesa mentre [lavoro] va avanti. Null se si torna indietro.
Future<T?> _attendi<T>(BuildContext context, Future<T> lavoro) {
  final pagine = Navigator.of(context);
  final attesa = MaterialPageRoute<T>(
    builder: (_) =>
        const Scaffold(body: Center(child: CircularProgressIndicator())),
  );
  final fine = pagine.push(attesa);
  lavoro.then<void>(
    (v) {
      if (attesa.isActive) pagine.pop(v);
    },
    onError: (Object _) {
      if (attesa.isActive) pagine.pop();
    },
  );
  return fine;
}

class PaginaScheda extends StatelessWidget {
  const PaginaScheda(this.titolo, {super.key});

  final Titolo titolo;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Carica<(Dettaglio, bool, List<Visione>, RifOpera?)>(
      leggi: (s) async {
        final d = await s.studio.dettaglio(
          tipo: titolo.tipo,
          id: titolo.tmdbId,
        );
        final continua = await s.studio.continuaAGuardare();
        return (
          d,
          await s.studio.inLista(tipo: titolo.tipo, id: titolo.tmdbId),
          await s.studio.visioniDi(tipo: titolo.tipo, tmdbId: titolo.tmdbId),
          [
            for (final v in continua)
              if (v.titolo.tipo == titolo.tipo &&
                  v.titolo.tmdbId == titolo.tmdbId)
                v.visione.opera,
          ].firstOrNull,
        );
      },
      costruisci: (_, d) => _Scheda(d.$1, d.$2, d.$3, d.$4),
    ),
  );
}

class _Scheda extends StatefulWidget {
  const _Scheda(this.d, this.inLista, this.visioni, this.prossima);

  final Dettaglio d;
  final bool inLista;
  final List<Visione> visioni;

  /// Quella che "Continua a guardare" propone per questo titolo.
  final RifOpera? prossima;

  @override
  State<_Scheda> createState() => _SchedaState();
}

class _SchedaState extends State<_Scheda> {
  Dettaglio get d => widget.d;
  bool get _serie => d.titolo.tipo == Tipo.serie;

  late int _stagione = _iniziale();
  Future<List<Episodio>>? _episodi;

  int _iniziale() {
    final numeri = [for (final s in d.stagioni) s.numero];
    final p = widget.prossima?.stagione;
    if (p != null && numeri.contains(p)) return p;
    return numeri.firstWhere(
      (n) => n > 0,
      orElse: () => numeri.firstOrNull ?? 1,
    );
  }

  @override
  void initState() {
    super.initState();
    _leggiEpisodi();
  }

  void _leggiEpisodi() {
    if (!_serie || d.stagioni.isEmpty) return;
    _episodi = Ambito.di(context).studio
        .episodi(serie: d.titolo.tmdbId, stagione: _stagione);
  }

  RifOpera _opera(int stagione, int numero) {
    final imdb = (d.imdbId ?? '').isEmpty ? null : d.imdbId;
    return RifOpera(
      tipo: d.titolo.tipo,
      tmdbId: d.titolo.tmdbId,
      addonId: imdb,
      episodioId: imdb == null || !_serie ? imdb : '$imdb:$stagione:$numero',
      stagione: stagione,
      episodio: numero,
      titolo: d.titolo.titolo,
    );
  }

  Visione? _visione(int stagione, int numero) {
    for (final v in widget.visioni) {
      if (v.opera.stagione == stagione && v.opera.episodio == numero) return v;
    }
    return null;
  }

  Future<void> _lista() async {
    final stato = Ambito.di(context);
    await stato.studio.impostaLista(
      tipo: d.titolo.tipo,
      id: d.titolo.tmdbId,
      dentro: !widget.inLista,
    );
    await stato.attivitaCambiata();
  }

  Future<void> _scegliStagione() async {
    final n = await scegli(context, 'Stagione', [
      for (final s in d.stagioni)
        (s.numero, '${s.nome} (${s.episodi} episodi)'),
    ], scelta: _stagione);
    if (n == null || !mounted) return;
    setState(() {
      _stagione = n;
      _leggiEpisodi();
    });
  }

  Future<void> _segnaStagione(List<Episodio> episodi) async {
    final oggi = DateTime.now().toIso8601String().substring(0, 10);
    final usciti = [
      for (final e in episodi)
        if (e.data != null && e.data!.compareTo(oggi) <= 0) e.numero,
    ];
    final vista = usciti.every((n) => _visione(_stagione, n)?.visto ?? false);
    await Ambito.di(context)
        .segna([for (final n in usciti) _opera(_stagione, n)], !vista);
  }

  @override
  Widget build(BuildContext context) {
    final t = d.titolo;
    final prossima = widget.prossima;
    final daGuardare = prossima?.episodioId != null
        ? prossima!
        : _opera(_serie ? _stagione : 0, _serie ? 1 : 0);
    final iniziata =
        (_visione(daGuardare.stagione, daGuardare.episodio)?.posizioneMs ?? 0) >
        0;
    final visto = !_serie && widget.visioni.any((v) => v.visto);
    final apribile = daGuardare.episodioId != null;
    return ListView(
      padding: EdgeInsets.zero,
      children: [
        SizedBox(
          height: 330,
          child: Stack(
            fit: StackFit.expand,
            children: [
              Figura(tmdb: t.sfondo, formato: Immagine.sfondo, larghezza: 640),
              const ColoredBox(color: Color(0xC812110F)),
              Padding(
                padding: const EdgeInsets.fromLTRB(margine, 32, margine, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      t.titolo,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 30,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      [
                        if (t.anno != null) '${t.anno}',
                        if (d.durataMinuti != null) '${d.durataMinuti} min',
                        ...d.generi,
                        if (t.voto > 0)
                          'TMDB ${t.voto.toStringAsFixed(1).replaceAll('.', ',')}',
                      ].join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white70),
                    ),
                    const SizedBox(height: 12),
                    Expanded(
                      child: SizedBox(
                        width: 640,
                        child: Text(
                          t.trama.isEmpty
                              ? 'Trama non disponibile in questa lingua.'
                              : t.trama,
                          maxLines: 6,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(height: 1.4),
                        ),
                      ),
                    ),
                    Row(
                      spacing: 12,
                      children: [
                        Pulsante(
                          !apribile
                              ? 'Nessuna fonte'
                              : [
                                  iniziata ? 'Riprendi' : 'Guarda',
                                  ?siglaOpera(daGuardare),
                                ].join(' '),
                          icona: Icons.play_arrow,
                          pieno: true,
                          autofocus: true,
                          onTap: apribile
                              ? () => apriStream(context, daGuardare)
                              : null,
                        ),
                        Pulsante(
                          'Da vedere',
                          icona: widget.inLista ? Icons.check : Icons.add,
                          autofocus: !apribile,
                          onTap: _lista,
                        ),
                        if (!_serie)
                          Pulsante(
                            visto ? 'Visto' : 'Segna come visto',
                            icona: visto
                                ? Icons.check_circle
                                : Icons.check_circle_outline,
                            onTap: () =>
                                Ambito.di(context)
                                    .segna([_opera(0, 0)], !visto),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (_episodi != null) _elenco(),
      ],
    );
  }

  Widget _elenco() => FutureBuilder<List<Episodio>>(
    key: ValueKey(_stagione),
    future: _episodi,
    builder: (context, s) {
      final episodi = s.data ?? const <Episodio>[];
      return Padding(
        padding: const EdgeInsets.fromLTRB(margine, 16, margine, 32),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              spacing: 12,
              children: [
                Pulsante(
                  d.stagioni.firstWhere((x) => x.numero == _stagione).nome,
                  icona: Icons.expand_more,
                  onTap: _scegliStagione,
                ),
                if (episodi.isNotEmpty)
                  Pulsante(
                    'Segna la stagione',
                    icona: Icons.done_all,
                    onTap: () => _segnaStagione(episodi),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            if (s.connectionState != ConnectionState.done)
              const LinearProgressIndicator()
            else if (s.hasError)
              Text('Episodi non disponibili: ${s.error}'),
            for (final e in episodi) _episodio(e),
          ],
        ),
      );
    },
  );

  Widget _episodio(Episodio e) {
    final v = _visione(_stagione, e.numero);
    final visto = v?.visto ?? false;
    final o = _opera(_stagione, e.numero);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        spacing: 8,
        children: [
          Expanded(
            child: Selezionabile(
              colore: rialzo,
              onTap: o.episodioId == null ? null : () => apriStream(context, o),
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Row(
                  spacing: 14,
                  children: [
                    SizedBox(
                      width: 112,
                      height: 63,
                      child: Figura(
                        tmdb: e.immagine,
                        formato: Immagine.fotogramma,
                        larghezza: 112,
                      ),
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: 4,
                        children: [
                          Text(
                            '${e.numero}. ${e.nome}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          Text(
                            e.trama,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12,
                              color: Colors.white60,
                            ),
                          ),
                          if (v != null && v.posizioneMs > 0 && v.durataMs > 0)
                            LinearProgressIndicator(
                              value: v.posizioneMs / v.durataMs,
                              color: oro,
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Selezionabile(
            onTap: () => Ambito.di(context).segna([o], !visto),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Icon(
                visto ? Icons.check_circle : Icons.check_circle_outline,
                semanticLabel: visto
                    ? 'Segna come non visto'
                    : 'Segna come visto',
                color: visto ? oro : Colors.white60,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
