import 'package:material_ui/material_ui.dart';

import '../anteprima.dart';
import '../elementi.dart';
import '../src/rust/tv.dart';
import '../stato.dart';
import 'player.dart';
import 'tv.dart';

/// Canali di una categoria: elenco a sinistra, anteprima grande a destra.
class ElencoCanali extends StatefulWidget {
  const ElencoCanali(this.canali, {super.key});

  /// Sotto questa larghezza non c'è posto per le due parti.
  static const larghezzaMinima = 820.0;

  final List<Canale> canali;

  @override
  State<ElencoCanali> createState() => _ElencoCanaliState();
}

class _ElencoCanaliState extends State<ElencoCanali> {
  late final Anteprima _anteprima = Ambito.di(context).anteprima;
  late int _scelto = widget.canali.first.id;

  Canale get _canale => widget.canali.firstWhere(
    (c) => c.id == _scelto,
    orElse: () => widget.canali.first,
  );

  @override
  void initState() {
    super.initState();
    _anteprima.mostra(this, _canale, grande: true);
  }

  @override
  void didUpdateWidget(ElencoCanali prima) {
    super.didUpdateWidget(prima);
    // Il canale scelto può essere sparito o avere un altro indirizzo.
    _scelto = _canale.id;
    _anteprima.mostra(this, _canale, grande: true);
  }

  @override
  void dispose() {
    _anteprima.lascia(this);
    super.dispose();
  }

  void _scegli(Canale canale) {
    if (canale.id != _scelto) setState(() => _scelto = canale.id);
    _anteprima.mostra(this, canale, grande: true);
  }

  void _guarda(Canale canale) {
    _scegli(canale);
    guardaCanale(context, canale, widget.canali);
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(margine - 12, 8, margine, 24),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 24,
      children: [
        Expanded(
          flex: 2,
          // Lo sfondo delle righe si disegna su questo Material.
          child: Material(
            type: MaterialType.transparency,
            child: ListView.builder(
              itemExtent: 72,
              itemCount: widget.canali.length,
              itemBuilder: (_, i) {
                final c = widget.canali[i];
                return _Voce(
                  c,
                  key: ValueKey(c.id),
                  scelto: c.id == _canale.id,
                  suScelta: () => _scegli(c),
                  suApertura: () => _guarda(c),
                );
              },
            ),
          ),
        ),
        Expanded(flex: 3, child: _dettagli(context, _canale)),
      ],
    ),
  );

  Widget _dettagli(BuildContext context, Canale canale) {
    final testi = Theme.of(context).textTheme;
    final ora = canale.ora;
    final dopo = canale.dopo;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Flexible(
          child: AspectRatio(
            aspectRatio: 16 / 9,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: GestureDetector(
                onTap: () => _guarda(canale),
                child: VistaAnteprima(
                  anteprima: _anteprima,
                  posto: this,
                  sotto: LogoCanale(canale),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 16),
        Text(
          canale.nome,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: testi.titleLarge,
        ),
        for (final (quando, programma) in [('Ora', ora), ('Dopo', dopo)])
          if (programma != null)
            Text(
              '$quando: ${programma.titolo}  '
              '${orario(programma.inizio)}–${orario(programma.fine)}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
        const SizedBox(height: 12),
        Row(
          spacing: 12,
          children: [
            FilledButton.icon(
              onPressed: () => _guarda(canale),
              icon: const Icon(Icons.play_arrow),
              label: const Text('Guarda'),
            ),
            IconButton(
              tooltip: canale.preferito
                  ? 'Togli dai preferiti'
                  : 'Aggiungi ai preferiti',
              onPressed: () =>
                  Ambito.di(context).preferisci(canale, !canale.preferito),
              icon: Icon(canale.preferito ? Icons.star : Icons.star_border),
            ),
          ],
        ),
      ],
    );
  }
}

class _Voce extends StatelessWidget {
  const _Voce(
    this.canale, {
    super.key,
    required this.scelto,
    required this.suScelta,
    required this.suApertura,
  });

  final Canale canale;
  final bool scelto;
  final VoidCallback suScelta;
  final VoidCallback suApertura;

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    final ora = canale.ora;
    final sotto = ora?.titolo ?? canale.nota;
    return Semantics(
      selected: scelto,
      child: InkWell(
        onTap: suApertura,
        onHover: (sopra) => sopra ? suScelta() : null,
        onFocusChange: (attivo) => attivo ? suScelta() : null,
        borderRadius: BorderRadius.circular(8),
        child: Ink(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: scelto ? tema.colorScheme.secondaryContainer : null,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            spacing: 16,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: SizedBox(
                  width: 80,
                  height: 48,
                  child: LogoCanale(canale, piccolo: true),
                ),
              ),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      canale.nome,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (sotto.isNotEmpty)
                      Text(
                        sotto,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: tema.textTheme.bodySmall?.copyWith(
                          color: tema.hintColor,
                        ),
                      ),
                    if (ora != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: LinearProgressIndicator(
                          value: avanzamentoDi(ora),
                          minHeight: 2,
                        ),
                      ),
                  ],
                ),
              ),
              if (canale.preferito)
                Icon(Icons.star, size: 16, color: tema.colorScheme.primary),
            ],
          ),
        ),
      ),
    );
  }
}
