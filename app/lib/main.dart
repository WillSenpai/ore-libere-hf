import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show ExternalLibrary;
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import 'opzioni.dart';
import 'pagine/benvenuto.dart';
import 'pagine/cerca.dart';
import 'pagine/film.dart';
import 'pagine/home.dart';
import 'pagine/impostazioni.dart';
import 'pagine/libreria.dart';
import 'pagine/player.dart';
import 'pagine/serie_tv.dart';
import 'pagine/trasmetti.dart';
import 'pagine/tv.dart';
import 'src/rust/frb_generated.dart';
import 'stato.dart';

Future<void> main(List<String> argomenti) async {
  WidgetsFlutterBinding.ensureInitialized();
  final opzioni = Opzioni.leggi(argomenti);
  final preferenze = Preferenze(Preferenze.cartellaPredefinita());

  // Le finestre native si creano all'avvio: se l'utente ha scelto l'HDR si
  // riparte con l'argomento giusto, prima di mostrare qualcosa.
  if (opzioni.motore == null && preferenze.motore == Motore.nativo) {
    await riavvia([...argomenti, '--motore=nativo']);
  }

  MediaKit.ensureInitialized();
  final cartella = File(Platform.resolvedExecutable).parent.path;
  await Core.init(
    externalLibrary: ExternalLibrary.open(
      Platform.isWindows
          ? '$cartella\\studio_core.dll'
          : '$cartella/lib/libstudio_core.so',
    ),
  );
  final stato = Stato(preferenze, opzioni.motore ?? Motore.texture);
  runApp(App(stato: stato, opzioni: opzioni));
}

Future<Never> riavvia(List<String> argomenti) async {
  await Process.start(
    Platform.resolvedExecutable,
    argomenti,
    mode: ProcessStartMode.detached,
  );
  exit(0);
}

class App extends StatelessWidget {
  const App({super.key, required this.stato, required this.opzioni});

  final Stato stato;
  final Opzioni opzioni;

  @override
  Widget build(BuildContext context) => Ambito(
    stato: stato,
    child: MaterialApp(
      title: 'Studio',
      debugShowCheckedModeBanner: false,
      color: Colors.transparent,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFFE0A458),
          brightness: Brightness.dark,
          surface: const Color(0xFF12110F),
        ),
      ),
      // Sopra a ogni pagina, non solo alla principale. Qui il Navigator non
      // c'è ancora: a tooltip, cursori e menu serve un Overlay.
      builder: (_, pagine) => Overlay.wrap(
        child: Stack(
          fit: StackFit.expand,
          children: [
            pagine!,
            PannelloTrasmissione(
              stato.trasmissione,
              nascosto: stato.playerAperto,
            ),
          ],
        ),
      ),
      home: opzioni.sorgente == null
          ? const Avvio()
          : PaginaPlayer.file(opzioni: opzioni),
    ),
  );
}

class Avvio extends StatefulWidget {
  const Avvio({super.key});

  @override
  State<Avvio> createState() => _AvvioState();
}

class _AvvioState extends State<Avvio> {
  late final Future<bool> _avvio = Ambito.di(context).avvia();

  @override
  Widget build(BuildContext context) {
    // Una volta inserito il token si passa da soli alla pagina principale.
    if (Ambito.osserva(context).pronto) return const Principale();
    return FutureBuilder(
      future: _avvio,
      builder: (context, s) => s.connectionState == ConnectionState.done
          ? PaginaBenvenuto(errore: s.hasError ? '${s.error}' : null)
          : const Scaffold(),
    );
  }
}

class Principale extends StatefulWidget {
  const Principale({super.key});

  @override
  State<Principale> createState() => _PrincipaleState();
}

class _PrincipaleState extends State<Principale> {
  int _pagina = 0;

  void _vai(int pagina) => setState(() => _pagina = pagina);

  @override
  Widget build(BuildContext context) {
    final stato = Ambito.osserva(context);
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyF, control: true): () =>
            _vai(1),
        const SingleActivator(LogicalKeyboardKey.f5): () =>
            stato.aggiorna(forza: true),
      },
      child: Scaffold(
        body: Row(
          children: [
            NavigationRail(
              selectedIndex: _pagina,
              onDestinationSelected: _vai,
              labelType: NavigationRailLabelType.all,
              groupAlignment: -0.9,
              trailing: Padding(
                padding: const EdgeInsets.only(top: 24),
                child: Column(
                  spacing: 16,
                  children: [
                    if (stato.aggiornamento || stato.installando)
                      const SizedBox.square(
                        dimension: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    if (stato.nuovaVersione case final nuova?)
                      FilledButton(
                        onPressed: stato.installando
                            ? null
                            : () async {
                                final messaggi = ScaffoldMessenger.of(context);
                                final errore = await stato.aggiornaApp();
                                messaggi.showSnackBar(
                                  SnackBar(content: Text(errore)),
                                );
                              },
                        child: Tooltip(
                          message: 'Installa la versione ${nuova.versione}',
                          child: Text(
                            stato.installando ? 'Scarico…' : 'Aggiorna',
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              destinations: const [
                NavigationRailDestination(
                  icon: Icon(Icons.home_outlined),
                  selectedIcon: Icon(Icons.home),
                  label: Text('Home'),
                ),
                NavigationRailDestination(
                  icon: Icon(Icons.search),
                  label: Text('Cerca'),
                ),
                NavigationRailDestination(
                  icon: Icon(Icons.movie_outlined),
                  selectedIcon: Icon(Icons.movie),
                  label: Text('Film'),
                ),
                NavigationRailDestination(
                  icon: Icon(Icons.tv_outlined),
                  selectedIcon: Icon(Icons.tv),
                  label: Text('Serie TV'),
                ),
                NavigationRailDestination(
                  icon: Icon(Icons.video_library_outlined),
                  selectedIcon: Icon(Icons.video_library),
                  label: Text('Libreria'),
                ),
                NavigationRailDestination(
                  icon: Icon(Icons.live_tv_outlined),
                  selectedIcon: Icon(Icons.live_tv),
                  label: Text('TV'),
                ),
                NavigationRailDestination(
                  icon: Icon(Icons.settings_outlined),
                  selectedIcon: Icon(Icons.settings),
                  label: Text('Impostazioni'),
                ),
              ],
            ),
            Expanded(
              // Tutte le pagine restano vive (IndexedStack): tornando
              // all'home i dati sono gia in memoria e non si rivede
              // nemmeno un lampo di caricamento delle liste.
              child: IndexedStack(
                index: _pagina.clamp(0, 6),
                children: [
                  const PaginaHome(),
                  const PaginaCerca(),
                  const PaginaFilm(),
                  const PaginaSerieTv(),
                  PaginaLibreria(apriImpostazioni: () => _vai(6)),
                  const PaginaTv(),
                  const PaginaImpostazioni(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
