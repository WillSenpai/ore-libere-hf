import 'dart:io';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show ExternalLibrary;
import 'package:material_ui/material_ui.dart';
import 'package:studio_comune/core.dart';

import 'elementi.dart';
import 'pagine/benvenuto.dart';
import 'pagine/principale.dart';
import 'ponte.dart';
import 'stato.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = PocheConnessioni();
  PaintingBinding.instance.imageCache
    ..maximumSizeBytes = 40 << 20
    ..maximumSize = 200;
  // Con il telecomando la selezione si vede sempre.
  FocusManager.instance.highlightStrategy =
      FocusHighlightStrategy.alwaysTraditional;
  await Core.init(externalLibrary: ExternalLibrary.open('libstudio_core.so'));
  final ponte = Ponte();
  final cartella = await ponte.cartella();
  runApp(
    App(
      StatoTv(
        Preferenze('$cartella/dati'),
        ponte,
        await ponte.capacita(),
        programmi: await ponte.programmi(),
      ),
    ),
  );
}

/// Ogni connessione cifrata costa: su una TV aprirne decine insieme per le
/// locandine ferma lo scorrimento.
class PocheConnessioni extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context)..maxConnectionsPerHost = 4;
}

class App extends StatelessWidget {
  const App(this.stato, {super.key});

  final StatoTv stato;

  @override
  Widget build(BuildContext context) => Ambito(
    stato: stato,
    child: MaterialApp(
      title: 'Studio',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: oro,
          brightness: Brightness.dark,
          surface: fondo,
        ),
        // Sulla TV le dissolvenze a tutto schermo costano fotogrammi.
        pageTransitionsTheme: const PageTransitionsTheme(
          builders: {TargetPlatform.android: _Subito()},
        ),
      ),
      builder: (_, pagine) => FocusTraversalGroup(
        // Lo scorrimento lo fa già Selezionabile, senza scatti.
        policy: ReadingOrderTraversalPolicy(
          requestFocusCallback: (
            nodo, {
            alignment,
            alignmentPolicy,
            curve,
            duration,
          }) => nodo.requestFocus(),
        ),
        child: pagine!,
      ),
      home: const Avvio(),
    ),
  );
}

class _Subito extends PageTransitionsBuilder {
  const _Subito();

  @override
  Duration get transitionDuration => Duration.zero;

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => child;
}

class Avvio extends StatefulWidget {
  const Avvio({super.key});

  @override
  State<Avvio> createState() => _AvvioState();
}

class _AvvioState extends State<Avvio> {
  late final Future<bool> _avvio = Ambito.di(context).avvia();
  late final AppLifecycleListener _ritorno;

  @override
  void initState() {
    super.initState();
    _ritorno = AppLifecycleListener(
      onResume: () => Ambito.di(context).aggiorna(),
    );
  }

  @override
  void dispose() {
    _ritorno.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final stato = Ambito.osserva(context);
    if (stato.pronto && stato.configurato) return const Principale();
    return FutureBuilder(
      future: _avvio,
      builder: (context, s) => s.connectionState == ConnectionState.done
          ? PaginaBenvenuto(errore: s.hasError ? '${s.error}' : null)
          : const Scaffold(),
    );
  }
}
