import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:studio_comune/core.dart';

import 'stato.dart';

/// Le TV tagliano i bordi: qui non si mette nulla da leggere.
const margine = 40.0;
const oro = Color(0xFFE0A458);
const fondo = Color(0xFF12110F);
const rialzo = Color(0xFF24211D);

const _rapido = Duration(milliseconds: 150);

/// Un elemento che il telecomando può selezionare: quello attivo ha il bordo
/// colorato e si porta da solo al centro.
class Selezionabile extends StatefulWidget {
  const Selezionabile({
    super.key,
    required this.child,
    required this.onTap,
    this.autofocus = false,
    this.nodo,
    this.ingrandisci = false,
    this.raggio = 8,
    this.colore = Colors.transparent,
    this.centra = true,
    this.alFuoco,
  });

  final Widget child;
  final VoidCallback? onTap;
  final bool autofocus;
  final FocusNode? nodo;
  final bool ingrandisci;
  final double raggio;
  final Color colore;
  final bool centra;
  final VoidCallback? alFuoco;

  @override
  State<Selezionabile> createState() => _SelezionabileState();
}

class _SelezionabileState extends State<Selezionabile> {
  bool _attivo = false;

  void _cambia(bool attivo) {
    setState(() => _attivo = attivo);
    if (!attivo) return;
    widget.alFuoco?.call();
    if (widget.centra) {
      Scrollable.ensureVisible(
        context,
        alignment: 0.5,
        duration: _rapido,
        curve: Curves.easeOut,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final riquadro = DecoratedBox(
      decoration: BoxDecoration(
        color: widget.colore,
        borderRadius: BorderRadius.circular(widget.raggio),
      ),
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(widget.raggio),
          border: Border.all(
            // L'oro si vede anche sulle locandine bianche.
            color: !_attivo
                ? Colors.transparent
                : (widget.colore == oro ? Colors.white : oro),
            width: 3,
          ),
        ),
        child: widget.child,
      ),
    );
    return Semantics(
      button: true,
      child: FocusableActionDetector(
        enabled: widget.onTap != null,
        autofocus: widget.autofocus,
        focusNode: widget.nodo,
        onFocusChange: _cambia,
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) => widget.onTap?.call(),
          ),
        },
        child: GestureDetector(
          onTap: widget.onTap,
          child: widget.ingrandisci
              ? AnimatedScale(
                  scale: _attivo ? 1.07 : 1,
                  duration: _rapido,
                  child: riquadro,
                )
              : riquadro,
        ),
      ),
    );
  }
}

class Pulsante extends StatelessWidget {
  const Pulsante(
    this.testo, {
    super.key,
    this.icona,
    required this.onTap,
    this.autofocus = false,
    this.pieno = false,
  });

  final String testo;
  final IconData? icona;
  final VoidCallback? onTap;
  final bool autofocus;
  final bool pieno;

  @override
  Widget build(BuildContext context) {
    final colore = onTap == null
        ? Colors.white38
        : (pieno ? fondo : Colors.white);
    return Selezionabile(
      onTap: onTap,
      autofocus: autofocus,
      colore: pieno && onTap != null ? oro : rialzo,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 8,
          children: [
            if (icona != null) Icon(icona, size: 20, color: colore),
            Flexible(
              child: Text(
                testo,
                style: TextStyle(color: colore, fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class Messaggio extends StatelessWidget {
  const Messaggio(this.testo, {super.key, this.azione});

  final String testo;
  final Widget? azione;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(margine),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: 20,
        children: [
          Text(testo, textAlign: TextAlign.center),
          ?azione,
        ],
      ),
    ),
  );
}

/// Legge dati locali e li rilegge quando cambiano, senza far sparire quelli
/// già mostrati: il telecomando perderebbe il posto.
class Carica<T> extends StatefulWidget {
  const Carica({super.key, required this.leggi, required this.costruisci});

  final Future<T> Function(StatoTv stato) leggi;
  final Widget Function(BuildContext context, T dati) costruisci;

  @override
  State<Carica<T>> createState() => _CaricaState<T>();
}

class _CaricaState<T> extends State<Carica<T>> {
  T? _dati;
  Object? _errore;
  int _richiesta = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _leggi();
  }

  Future<void> _leggi() async {
    final richiesta = ++_richiesta;
    final stato = Ambito.osserva(context);
    try {
      final dati = await widget.leggi(stato);
      if (!mounted || richiesta != _richiesta) return;
      setState(() {
        _dati = dati;
        _errore = null;
      });
    } catch (e) {
      if (mounted && richiesta == _richiesta) setState(() => _errore = e);
    }
  }

  void _riprova() {
    setState(() => _errore = null);
    _leggi();
  }

  @override
  Widget build(BuildContext context) {
    final dati = _dati;
    if (dati != null) return widget.costruisci(context, dati);
    return _errore == null
        ? const Center(child: CircularProgressIndicator())
        : Messaggio(
            '$_errore',
            azione: Pulsante('Riprova', autofocus: true, onTap: _riprova),
          );
  }
}

/// Un'immagine alla misura in cui si vede: decodificarla intera costerebbe
/// memoria che la TV non ha.
class Figura extends StatefulWidget {
  const Figura({
    super.key,
    this.tmdb,
    this.formato = Immagine.poster,
    this.web,
    required this.larghezza,
  });

  final String? tmdb;
  final Immagine formato;
  final String? web;
  final double larghezza;

  @override
  State<Figura> createState() => _FiguraState();
}

class _FiguraState extends State<Figura> {
  String? _file;

  /// Tenendo premuta una freccia le righe passano in un attimo: non vale la
  /// pena di scaricarne le locandine.
  bool _ferma = false;
  late Timer _attesa;

  @override
  void initState() {
    super.initState();
    _aspetta();
  }

  void _aspetta() => _attesa = Timer(const Duration(milliseconds: 150), () {
    if (_scorre()) return _aspetta();
    setState(() => _ferma = true);
    _carica();
  });

  /// La riga o la pagina che la contiene si sta muovendo.
  bool _scorre() {
    for (
      var s = Scrollable.maybeOf(context);
      s != null;
      s = Scrollable.maybeOf(s.context)
    ) {
      if (s.position.isScrollingNotifier.value) return true;
    }
    return false;
  }

  @override
  void dispose() {
    _attesa.cancel();
    super.dispose();
  }

  @override
  void didUpdateWidget(Figura prima) {
    super.didUpdateWidget(prima);
    if (prima.tmdb != widget.tmdb) {
      _file = null;
      if (_ferma) _carica();
    }
  }

  Future<void> _carica() async {
    final percorso = widget.tmdb;
    if (percorso == null) return;
    try {
      final file = await Ambito.di(context).studio
          .immagine(percorso: percorso, formato: widget.formato);
      if (mounted && percorso == widget.tmdb) setState(() => _file = file);
    } catch (_) {
      // Senza rete resta il segnaposto.
    }
  }

  @override
  Widget build(BuildContext context) {
    final px = (widget.larghezza * MediaQuery.devicePixelRatioOf(context))
        .round();
    final web = Uri.tryParse(widget.web ?? '');
    final ImageProvider? immagine = _file != null
        ? FileImage(File(_file!))
        : widget.tmdb == null &&
              web != null &&
              (web.isScheme('http') || web.isScheme('https'))
        ? NetworkImage('$web')
        : null;
    return ColoredBox(
      color: rialzo,
      child: immagine == null || !_ferma
          ? const SizedBox.expand()
          : Image(
              image: ResizeImage(
                immagine,
                width: px,
                policy: ResizeImagePolicy.fit,
              ),
              fit: BoxFit.cover,
              // È già alla misura giusta: un filtro migliore costa e basta.
              filterQuality: FilterQuality.low,
              width: double.infinity,
              height: double.infinity,
              errorBuilder: (_, _, _) => const SizedBox.expand(),
            ),
    );
  }
}

/// Locandina con titolo; [avanzamento] e [visto] sono i segni dell'attività.
class Locandina extends StatelessWidget {
  const Locandina({
    super.key,
    required this.titolo,
    this.sottotitolo,
    this.tmdb,
    this.web,
    this.larghezza = 118,
    this.altezza = 177,
    this.formato = Immagine.poster,
    this.avanzamento,
    this.visto = false,
    this.autofocus = false,
    this.alFuoco,
    required this.onTap,
  });

  final String titolo;
  final String? sottotitolo;
  final String? tmdb;
  final String? web;
  final double larghezza;
  final double altezza;
  final Immagine formato;
  final double? avanzamento;
  final bool visto;
  final bool autofocus;
  final VoidCallback? alFuoco;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: larghezza,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Selezionabile(
          ingrandisci: true,
          autofocus: autofocus,
          alFuoco: alFuoco,
          onTap: onTap,
          child: SizedBox(
            width: larghezza,
            height: altezza,
            child: Stack(
              fit: StackFit.expand,
              children: [
                Figura(
                  tmdb: tmdb,
                  web: web,
                  formato: formato,
                  larghezza: larghezza,
                ),
                if (visto)
                  const Align(
                    alignment: Alignment.topRight,
                    child: Padding(
                      padding: EdgeInsets.all(6),
                      child: Icon(Icons.check_circle, color: oro, size: 22),
                    ),
                  )
                else if (avanzamento != null)
                  Align(
                    alignment: Alignment.bottomCenter,
                    child: LinearProgressIndicator(
                      value: avanzamento!.clamp(0.0, 1.0),
                      minHeight: 5,
                      color: oro,
                      backgroundColor: Colors.black54,
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          titolo,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 13),
        ),
        if (sottotitolo != null)
          Text(
            sottotitolo!,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12, color: Colors.white60),
          ),
      ],
    ),
  );
}

/// Una riga che scorre in orizzontale e ricorda a che punto era.
class RigaTv extends StatelessWidget {
  const RigaTv({
    super.key,
    required this.nome,
    required this.numero,
    required this.elemento,
    this.altezza = 210,
  });

  final String nome;
  final int numero;
  final double altezza;
  final Widget Function(int i) elemento;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 20),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, margine, 10),
          child: Text(
            nome,
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
          ),
        ),
        SizedBox(
          height: altezza,
          child: ListView.separated(
            key: PageStorageKey(nome),
            clipBehavior: Clip.none,
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(24, 0, margine, 0),
            itemCount: numero,
            separatorBuilder: (_, _) => const SizedBox(width: 16),
            itemBuilder: (_, i) => elemento(i),
          ),
        ),
      ],
    ),
  );
}

/// Un elenco da cui scegliere, a tutto schermo; null se si torna indietro.
Future<T?> scegli<T>(
  BuildContext context,
  String titolo,
  List<(T, String)> voci, {
  T? scelta,
}) => Navigator.push<T>(
  context,
  MaterialPageRoute(
    builder: (context) => Scaffold(
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(margine, 32, margine, 12),
            child: Text(titolo, style: const TextStyle(fontSize: 24)),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(margine, 4, 420, 32),
              children: [
                for (final (i, (valore, testo)) in voci.indexed)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Pulsante(
                      testo,
                      icona: valore == scelta ? Icons.check : null,
                      autofocus: scelta == null ? i == 0 : valore == scelta,
                      onTap: () => Navigator.pop(context, valore),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    ),
  ),
);

/// Chiede un testo con la tastiera della TV. Sta in una pagina a parte: dentro
/// un campo le frecce muovono il cursore e non si uscirebbe più.
Future<String?> chiediTesto(
  BuildContext context,
  String titolo, {
  String iniziale = '',
}) => Navigator.push<String>(
  context,
  MaterialPageRoute(builder: (_) => _Testo(titolo, iniziale)),
);

class _Testo extends StatefulWidget {
  const _Testo(this.titolo, this.iniziale);

  final String titolo;
  final String iniziale;

  @override
  State<_Testo> createState() => _TestoState();
}

class _TestoState extends State<_Testo> {
  late final _testo = TextEditingController(text: widget.iniziale);

  @override
  void dispose() {
    _testo.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Padding(
      padding: const EdgeInsets.fromLTRB(margine, 32, margine, 0),
      child: TextField(
        controller: _testo,
        autofocus: true,
        textInputAction: TextInputAction.search,
        onSubmitted: (v) => Navigator.pop(context, v.trim()),
        decoration: InputDecoration(
          labelText: widget.titolo,
          border: const OutlineInputBorder(),
        ),
      ),
    ),
  );
}

void avvisa(BuildContext context, String testo) => ScaffoldMessenger.of(context)
  ..clearSnackBars()
  ..showSnackBar(
    SnackBar(content: Text(testo), duration: const Duration(seconds: 6)),
  );
