import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'pagine/dettaglio.dart';
import 'src/rust/modelli.dart';
import 'stato.dart';

const margine = 32.0;

/// Carica dati locali e li rilegge a ogni cambiamento, senza sfarfallii: i
/// valori precedenti restano finché non arrivano i nuovi.
class Carica<T> extends StatefulWidget {
  const Carica({
    super.key,
    required this.leggi,
    required this.costruisci,
    this.compatto = false,
    this.ricaricaAutomatica = true,
  });

  final Future<T> Function(Stato stato) leggi;
  final Widget Function(BuildContext context, T dati) costruisci;

  /// Nulla al posto di attesa ed errore, per le parti facoltative.
  final bool compatto;

  /// Se true, ricarica automaticamente quando cambiano le dipendenze.
  /// Se false, carica solo una volta all'inizio (utile per evitare reset dello scroll).
  final bool ricaricaAutomatica;

  @override
  State<Carica<T>> createState() => _CaricaState<T>();
}

class _CaricaState<T> extends State<Carica<T>> {
  T? _dati;
  Object? _errore;
  int _richiesta = 0;
  bool _caricatoInizialmente = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Carica solo una volta se ricaricaAutomatica è false
    if (widget.ricaricaAutomatica || !_caricatoInizialmente) {
      _leggi();
      _caricatoInizialmente = true;
    }
  }

  Future<void> _leggi() async {
    final richiesta = ++_richiesta;
    try {
      final dati = await widget.leggi(Ambito.osserva(context));
      if (!mounted || richiesta != _richiesta) return;
      setState(() {
        _dati = dati;
        _errore = null;
      });
    } catch (e) {
      if (mounted && richiesta == _richiesta) setState(() => _errore = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final dati = _dati;
    if (dati != null) return widget.costruisci(context, dati);
    if (widget.compatto) return const SizedBox.shrink();
    if (_errore == null) {
      return const Center(child: CircularProgressIndicator());
    }
    return Messaggio(
      icona: Icons.cloud_off,
      testo: '$_errore',
      azione: FilledButton(onPressed: _leggi, child: const Text('Riprova')),
    );
  }
}

class Messaggio extends StatelessWidget {
  const Messaggio({
    super.key,
    required this.icona,
    required this.testo,
    this.azione,
  });

  final IconData icona;
  final String testo;
  final Widget? azione;

  @override
  Widget build(BuildContext context) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 420),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: 16,
        children: [
          Icon(icona, size: 40, color: Theme.of(context).hintColor),
          Text(testo, textAlign: TextAlign.center),
          ?azione,
        ],
      ),
    ),
  );
}

/// Immagine di TMDB letta dalla copia su disco.
class ImmagineTmdb extends StatefulWidget {
  const ImmagineTmdb(this.percorso, this.formato, {super.key, this.icona});

  final String? percorso;
  final Immagine formato;
  final IconData? icona;

  @override
  State<ImmagineTmdb> createState() => _ImmagineTmdbState();
}

class _ImmagineTmdbState extends State<ImmagineTmdb> {
  String? _file;

  @override
  void initState() {
    super.initState();
    _carica();
  }

  @override
  void didUpdateWidget(ImmagineTmdb prima) {
    super.didUpdateWidget(prima);
    if (prima.percorso != widget.percorso) {
      _file = null;
      _carica();
    }
  }

  Future<void> _carica() async {
    final percorso = widget.percorso;
    if (percorso == null) return;
    try {
      final file = await Ambito.di(context).studio
          .immagine(percorso: percorso, formato: widget.formato);
      if (mounted && percorso == widget.percorso) setState(() => _file = file);
    } catch (_) {
      // Senza rete resta il segnaposto.
    }
  }

  @override
  Widget build(BuildContext context) {
    final file = _file;
    return ColoredBox(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: file == null
          ? (widget.icona == null
                ? const SizedBox.expand()
                : Center(
                    child: Icon(
                      widget.icona,
                      color: Theme.of(context).disabledColor,
                    ),
                  ))
          : Image.file(
              File(file),
              fit: BoxFit.cover,
              width: double.infinity,
              height: double.infinity,
              errorBuilder: (_, _, _) => const SizedBox.expand(),
            ),
    );
  }
}

/// Riquadro premibile con mouse o Invio, evidenziato quando è selezionato.
class Riquadro extends StatefulWidget {
  const Riquadro({
    super.key,
    required this.immagine,
    required this.titolo,
    this.sottotitolo,
    this.avanzamento,
    this.visto = false,
    this.rimasti,
    this.sopra = false,
    required this.onTap,
    this.suPresenza,
  });

  final Widget immagine;
  final String titolo;
  final String? sottotitolo;
  final double? avanzamento;
  final bool visto;

  /// Episodi usciti e non ancora visti.
  final int? rimasti;

  /// Il nome sta sopra l'immagine, in basso, e si legge tutto; altrimenti sta
  /// sotto, su una riga.
  final bool sopra;
  final VoidCallback onTap;

  /// Il mouse o la tastiera arrivano sul riquadro, o se ne vanno.
  final ValueChanged<bool>? suPresenza;

  @override
  State<Riquadro> createState() => _RiquadroState();
}

class _RiquadroState extends State<Riquadro> {
  bool _attivo = false;

  int? get _mancano =>
      !widget.visto && (widget.rimasti ?? 0) > 0 ? widget.rimasti : null;

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    return Semantics(
      button: true,
      label: [
        widget.titolo,
        if (widget.visto) 'visto',
        if (_mancano case final n?) '$n da vedere',
      ].join(', '),
      child: InkWell(
        onTap: widget.onTap,
        onHover: widget.suPresenza,
        onFocusChange: (v) {
          setState(() => _attivo = v);
          widget.suPresenza?.call(v);
        },
        focusColor: Colors.transparent,
        hoverColor: Colors.transparent,
        borderRadius: BorderRadius.circular(8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Container(
                foregroundDecoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    width: 3,
                    color: _attivo
                        ? tema.colorScheme.primary
                        : Colors.transparent,
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    widget.immagine,
                    if (widget.visto || _mancano != null)
                      Align(
                        alignment: Alignment.topRight,
                        child: _Segno(widget.visto ? null : _mancano),
                      ),
                    Align(
                      alignment: Alignment.bottomCenter,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (widget.sopra) _nome(tema.textTheme),
                          if (widget.avanzamento != null)
                            LinearProgressIndicator(
                              value: widget.avanzamento,
                              minHeight: 5,
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (!widget.sopra) ...[
              const SizedBox(height: 8),
              Text(
                widget.titolo,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: tema.textTheme.bodyMedium,
              ),
              Text(
                widget.sottotitolo ?? '',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: tema.textTheme.bodySmall?.copyWith(
                  color: tema.hintColor,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  static const _ombra = [Shadow(blurRadius: 3)];

  Widget _nome(TextTheme testi) => Container(
    width: double.infinity,
    color: Colors.black.withValues(alpha: 0.5),
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          widget.titolo,
          style: testi.bodySmall?.copyWith(
            color: Colors.white,
            fontWeight: FontWeight.w600,
            // Su una locandina chiara il nero a metà non basta.
            shadows: _ombra,
          ),
        ),
        if (widget.sottotitolo case final testo? when testo.isNotEmpty)
          Text(
            testo,
            style: testi.labelSmall?.copyWith(
              color: Colors.white,
              shadows: _ombra,
            ),
          ),
      ],
    ),
  );
}

/// Spunta per ciò che si è visto, o quanti episodi mancano.
class _Segno extends StatelessWidget {
  const _Segno(this.mancano);

  final int? mancano;

  @override
  Widget build(BuildContext context) {
    final colori = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.all(6),
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
      constraints: const BoxConstraints(minWidth: 24, minHeight: 24),
      decoration: BoxDecoration(
        color: colori.primary,
        borderRadius: BorderRadius.circular(12),
      ),
      child: mancano == null
          ? Icon(Icons.check, size: 16, color: colori.onPrimary)
          : Text(
              '$mancano',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: colori.onPrimary,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
    );
  }
}

class Locandina extends StatelessWidget {
  const Locandina(this.titolo, {super.key, this.onTap});

  static const larghezza = 140.0;

  /// Le locandine sono in 2:3: così si vedono intere.
  static const altezza = larghezza * 1.5;

  final Titolo titolo;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final segno = Ambito.osserva(
      context,
    ).segni.diTmdb(titolo.tipo, titolo.tmdbId);
    return Riquadro(
      immagine: ImmagineTmdb(
        titolo.poster,
        Immagine.poster,
        icona: Icons.movie_outlined,
      ),
      titolo: titolo.titolo,
      sottotitolo: descrizioneBreve(titolo),
      avanzamento: segno?.avanzamento,
      visto: segno?.visto ?? false,
      rimasti: segno?.rimasti,
      sopra: true,
      onTap: onTap ?? () => apriDettaglio(context, titolo),
    );
  }
}

String descrizioneBreve(Titolo t) => [
  if (t.tipo == Tipo.serie) 'Serie',
  if (t.anno != null) '${t.anno}',
].join(' · ');

class GrigliaTitoli extends StatelessWidget {
  const GrigliaTitoli(this.titoli, {super.key});

  final List<Titolo> titoli;

  @override
  Widget build(BuildContext context) => GridView.builder(
    padding: const EdgeInsets.fromLTRB(margine, 8, margine, margine),
    gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
      maxCrossAxisExtent: Locandina.larghezza + 20,
      childAspectRatio: 2 / 3,
      crossAxisSpacing: 16,
      mainAxisSpacing: 20,
    ),
    itemCount: titoli.length,
    itemBuilder: (_, i) => Locandina(titoli[i]),
  );
}

/// Riga orizzontale con titolo; con il mouse si scorre dalle frecce.
class RigaScorrevole extends StatefulWidget {
  const RigaScorrevole({
    super.key,
    required this.nome,
    required this.numero,
    required this.elemento,
    this.larghezza = Locandina.larghezza,
    this.altezza = Locandina.altezza,
    this.vediTutti,
  });

  final String nome;
  final int numero;
  final Widget Function(int indice) elemento;
  final double larghezza;
  final double altezza;
  final VoidCallback? vediTutti;

  @override
  State<RigaScorrevole> createState() => _RigaScorrevoleState();
}

class _RigaScorrevoleState extends State<RigaScorrevole> {
  final _scorri = ScrollController();

  @override
  void dispose() {
    _scorri.dispose();
    super.dispose();
  }

  void _sposta(int verso) {
    final p = _scorri.position;
    _scorri.animateTo(
      (p.pixels + verso * p.viewportDimension * 0.8).clamp(
        0,
        p.maxScrollExtent,
      ),
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOut,
    );
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(margine, 0, margine, 8),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  widget.nome,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              if (widget.vediTutti case final vedi?)
                TextButton(onPressed: vedi, child: const Text('Vedi tutti')),
              // Con la tastiera si usano le frecce sui riquadri.
              ExcludeFocus(
                child: Row(
                  children: [
                    IconButton(
                      tooltip: 'Indietro',
                      onPressed: () => _sposta(-1),
                      icon: const Icon(Icons.chevron_left),
                    ),
                    IconButton(
                      tooltip: 'Avanti',
                      onPressed: () => _sposta(1),
                      icon: const Icon(Icons.chevron_right),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        SizedBox(
          height: widget.altezza,
          child: ListView.separated(
            controller: _scorri,
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: margine),
            itemCount: widget.numero,
            separatorBuilder: (_, _) => const SizedBox(width: 16),
            itemBuilder: (_, i) =>
                SizedBox(width: widget.larghezza, child: widget.elemento(i)),
          ),
        ),
      ],
    ),
  );
}

void avvisa(BuildContext context, String testo) => ScaffoldMessenger.of(context)
  ..hideCurrentSnackBar()
  ..showSnackBar(SnackBar(content: Text(testo)));

/// Chiede conferma prima di dimenticare qualcosa.
Future<bool> confermaCancellazione(
  BuildContext context,
  String domanda,
  String spiegazione,
) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(domanda),
        content: Text(spiegazione),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Annulla'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Cancella'),
          ),
        ],
      ),
    ) ??
    false;
