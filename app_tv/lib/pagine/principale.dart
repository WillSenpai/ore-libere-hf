import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../elementi.dart';
import 'cerca.dart';
import 'griglia.dart';
import 'home.dart';
import 'impostazioni.dart';

/// Il menu a sinistra e la pagina scelta.
class Principale extends StatefulWidget {
  const Principale({super.key, this.pagine = _pagine});

  final List<(IconData, String, Widget)> pagine;

  static const _pagine = [
    (Icons.home_outlined, 'Home', PaginaHome()),
    (Icons.search, 'Cerca', PaginaCerca()),
    (Icons.movie_outlined, 'Film', PaginaGriglia(key: Key('movie'), 'movie')),
    (Icons.tv, 'Serie TV', PaginaGriglia(key: Key('series'), 'series')),
    (Icons.settings_outlined, 'Impostazioni', PaginaImpostazioni()),
  ];

  @override
  State<Principale> createState() => _PrincipaleState();
}

class _PrincipaleState extends State<Principale> {
  int _pagina = 0;
  late final _nodi = [
    for (final p in widget.pagine) FocusNode(debugLabel: p.$2),
  ];
  final _contenuto = FocusScopeNode(debugLabel: 'contenuto');

  @override
  void dispose() {
    for (final n in _nodi) {
      n.dispose();
    }
    _contenuto.dispose();
    super.dispose();
  }

  /// Dal contenuto si torna al menu, dal menu alla Home, dalla Home si esce.
  void _indietro() {
    if (_contenuto.hasFocus) {
      _nodi[_pagina].requestFocus();
    } else if (_pagina != 0) {
      setState(() => _pagina = 0);
      _nodi[0].requestFocus();
    } else {
      SystemNavigator.pop();
    }
  }

  /// Le frecce non escono da sole da un FocusScope: verso il menu e verso il
  /// contenuto si passa qui.
  KeyEventResult _sinistra(FocusNode _, KeyEvent e) {
    if (e is KeyUpEvent || e.logicalKey != LogicalKeyboardKey.arrowLeft) {
      return KeyEventResult.ignored;
    }
    final attivo = _contenuto.focusedChild;
    if (attivo == null || !attivo.focusInDirection(TraversalDirection.left)) {
      _nodi[_pagina].requestFocus();
    }
    return KeyEventResult.handled;
  }

  KeyEventResult _destra(FocusNode _, KeyEvent e) {
    if (e is KeyUpEvent || e.logicalKey != LogicalKeyboardKey.arrowRight) {
      return KeyEventResult.ignored;
    }
    if (_contenuto.focusedChild == null) {
      _contenuto.requestFocus();
      _contenuto.nextFocus();
    } else {
      _contenuto.requestFocus();
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    onPopInvokedWithResult: (uscito, _) {
      if (!uscito) _indietro();
    },
    child: Scaffold(
      body: Row(
        children: [
          Focus(
            canRequestFocus: false,
            skipTraversal: true,
            onKeyEvent: _destra,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 0, 0),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                spacing: 10,
                children: [
                  for (final (i, (icona, nome, _)) in widget.pagine.indexed)
                    Selezionabile(
                      nodo: _nodi[i],
                      autofocus: i == 0,
                      centra: false,
                      colore: i == _pagina ? rialzo : Colors.transparent,
                      onTap: () {
                        if (i != _pagina) setState(() => _pagina = i);
                      },
                      child: Padding(
                        padding: const EdgeInsets.all(11),
                        child: Icon(
                          icona,
                          semanticLabel: nome,
                          size: 26,
                          color: i == _pagina ? oro : Colors.white70,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          Expanded(
            child: Focus(
              canRequestFocus: false,
              skipTraversal: true,
              onKeyEvent: _sinistra,
              child: FocusScope(
                node: _contenuto,
                child: ClipRect(child: widget.pagine[_pagina].$3),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}
