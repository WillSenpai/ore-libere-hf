import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:flutter/widgets.dart';

import 'opzioni.dart';
import 'aggiornamenti.dart';
import 'anteprima.dart';
import 'attivita.dart';
import 'controllo.dart';
import 'conversione.dart';
import 'motore_video.dart';
import 'src/rust/api.dart';
import 'src/rust/modelli.dart';
import 'src/rust/servizi.dart';
import 'src/rust/stremio.dart';
import 'src/rust/tv.dart';
import 'trasmissione.dart';
import 'torrent.dart';
import 'vpn.dart';

/// Preferenze che servono prima di aprire il database.
class Preferenze {
  Preferenze(this.cartella) {
    try {
      final v = jsonDecode(_file.readAsStringSync());
      if (v is Map<String, dynamic>) _valori = v;
    } on Exception {
      // Assente o illeggibile: valgono i valori predefiniti.
    }
  }

  final String cartella;
  Map<String, dynamic> _valori = {};

  File get _file => File('$cartella${Platform.pathSeparator}preferenze.json');

  String get lingua => _valori['lingua'] as String? ?? 'it-IT';
  set lingua(String v) => _scrivi('lingua', v);

  Motore get motore =>
      _valori['nativo'] == true ? Motore.nativo : Motore.texture;
  set motore(Motore v) => _scrivi('nativo', v == Motore.nativo);

  /// I canali compresi nell'app si propongono una volta sola.
  bool get canaliProposti => _valori['canali'] == true;
  set canaliProposti(bool v) => _scrivi('canali', v);

  /// La VPN dei canali TV è accesa.
  bool get vpn => _valori['vpn'] == true;
  set vpn(bool v) => _scrivi('vpn', v);

  /// Passa dalla VPN ogni canale, non solo quelli che ne hanno bisogno.
  bool get vpnOvunque => _valori['vpnOvunque'] == true;
  set vpnOvunque(bool v) => _scrivi('vpnOvunque', v);

  /// Si è letto l'avviso sui torrent.
  bool get torrentAccettati => _valori['torrent'] == true;
  set torrentAccettati(bool v) => _scrivi('torrent', v);

  /// Categorie rinominate (nome di prima, nome nuovo); vuoto se eliminata.
  Map<String, String> get categorie =>
      Map<String, String>.from(_valori['categorie'] as Map? ?? const {});
  set categorie(Map<String, String> v) => _scrivi('categorie', v);

  /// Video dal vivo quando ci si ferma su un canale.
  bool get anteprima => _valori['anteprima'] != false;
  set anteprima(bool v) => _scrivi('anteprima', v);

  /// Ultimi canali guardati, dal più recente.
  List<int> get recenti =>
      List<int>.from(_valori['recenti'] as List? ?? const []);
  set recenti(List<int> v) => _scrivi('recenti', v);

  /// Dove si è lasciato il riquadro del video: sinistra, alto, destra, basso.
  List<int> get riquadro =>
      List<int>.from(_valori['riquadro'] as List? ?? const []);
  set riquadro(List<int> v) => _scrivi('riquadro', v);

  /// Addon Stremio aggiunti dall'utente. Studio Catalogo, che girava a parte
  /// su questo PC, ora è integrato: chi lo aveva aggiunto non lo vede più.
  List<Addon> get addon => [
    for (final a in _valori['addon'] as List? ?? const [])
      if (a case {
        'nome': final String nome,
        'base': final String base,
        'tipi': final List<dynamic> tipi,
      } when !_vecchioCatalogo.hasMatch(base))
        Addon(
          id: base,
          nome: nome,
          base: base,
          tipi: tipi.whereType<String>().toList(),
        ),
  ];
  set addon(List<Addon> v) => _scrivi('addon', [
    for (final a in v) {'nome': a.nome, 'base': a.base, 'tipi': a.tipi},
  ]);

  static final _vecchioCatalogo = RegExp(
    r'^http://(127\.0\.0\.1|localhost):7979(/|$)',
  );

  void _scrivi(String chiave, Object valore) {
    _valori[chiave] = valore;
    Directory(cartella).createSync(recursive: true);
    _file.writeAsStringSync(jsonEncode(_valori));
  }

  static String cartellaPredefinita() {
    final a = Platform.environment;
    final scelta = a['STUDIO_DATI'];
    if (scelta != null && scelta.isNotEmpty) return scelta;
    if (Platform.isWindows) return '${a['LOCALAPPDATA']}\\Studio\\dati';
    return '${a['XDG_DATA_HOME'] ?? '${a['HOME']}/.local/share'}/studio';
  }
}

/// Stato condiviso. Ogni notifica significa: i dati locali sono cambiati.
class Stato extends ChangeNotifier {
  Stato(this.preferenze, this.motore) {
    // Il core non ricontrolla comunque più di una volta al minuto.
    _ritorno = AppLifecycleListener(
      onResume: _sincronizza,
      onExitRequested: () async {
        await anteprima.chiudi();
        // Senza il PC la TV resterebbe a metà.
        await trasmissione.ferma().timeout(
          const Duration(seconds: 2),
          onTimeout: () {},
        );
        await torrent.chiudi().timeout(
          const Duration(seconds: 8),
          onTimeout: () {},
        );
        await vpn.ferma();
        return AppExitResponse.exit;
      },
    );
    MotoreVideo.ascoltaPrimoPiano(
      (davanti) => davanti
          ? anteprima.riprendi(this)
          : unawaited(anteprima.sospendi(this)),
    );
    _periodico = Timer.periodic(const Duration(minutes: 15), (_) {
      _sincronizza();
      _aggiornaTv();
      _cercaVersione();
    });
  }

  late final AppLifecycleListener _ritorno;
  late final Timer _periodico;

  @override
  void dispose() {
    _chiuso = true;
    _ritorno.dispose();
    _periodico.cancel();
    anteprima.dispose();
    unawaited(trasmissione.ferma());
    unawaited(torrent.chiudi());
    unawaited(vpn.ferma());
    super.dispose();
  }

  final Preferenze preferenze;

  /// Motore con cui è partita l'app: cambiarlo richiede il riavvio.
  final Motore motore;

  late final controllo = Controllo(preferenze.cartella);

  /// Che cosa si è visto e iniziato, per i segni sulle locandine.
  Segni segni = Segni(const []);
  bool _chiuso = false;

  /// Ciò che si sta guardando sulla TV.
  (Contenuto, Registrazione)? _sullaTv;

  void _salvaDallaTv(Contenuto cosa, Duration posizione, Duration durata) {
    var attuale = _sullaTv;
    if (attuale == null || !identical(attuale.$1, cosa)) {
      attuale = _sullaTv = (
        cosa,
        Registrazione(studio, video: cosa.video?.id, opera: cosa.opera),
      );
    }
    unawaited(
      attuale.$2
          .salva(posizione, durata, guardato: trasmissione.guardato)
          .whenComplete(attivitaCambiata),
    );
  }

  /// L'attività salvata è cambiata: rilegge i segni e ridisegna. Con [completa]
  /// riconosce prima i titoli aperti da un addon e ne scarica le schede.
  Future<void> attivitaCambiata({bool completa = false}) async {
    await _leggiSegni();
    if (!completa || !pronto || _chiuso) return;
    try {
      await studio.completaVisioni();
    } catch (e) {
      // Senza rete ci si riprova al prossimo aggiornamento.
      debugPrint('Titoli non riconosciuti: $e');
      return;
    }
    await _leggiSegni();
  }

  Future<void> _leggiSegni() async {
    if (!pronto || _chiuso) return;
    try {
      segni = Segni(await studio.stati());
    } catch (e) {
      debugPrint('Attività non letta: $e');
    }
    if (!_chiuso) notifyListeners();
  }

  /// Fino alla 1.7.10 gli stream avevano un file a parte: si importa una volta
  /// e si conserva con un altro nome.
  Future<void> _importaCronologia() async {
    final file = File(
      '${preferenze.cartella}${Platform.pathSeparator}cronologia.json',
    );
    try {
      if (file.existsSync()) {
        await studio.importaCronologia(json: file.readAsStringSync());
        file.renameSync('${file.path}.importata');
      }
    } catch (e) {
      debugPrint('Cronologia non importata: $e');
    }
    await attivitaCambiata(completa: true);
  }

  /// Segna a mano film o episodi, anche senza un file.
  Future<void> segna(List<RifOpera> opere, bool visto) async {
    await studio.segnaOpere(opere: opere, visto: visto);
    cambiato();
  }

  late final Vpn vpn = Vpn(
    cartella: preferenze.cartella,
    lega: MotoreVideo.legaProcesso,
    cambiata: () {
      torrent.vpnCambiata();
      if (hasListeners) notifyListeners();
    },
  );

  late final Torrent torrent = Torrent(
    cartella: preferenze.cartella,
    proxy: () => vpn.proxy,
  );

  /// Il torrent [link] passa alla TV: si ferma quando finisce la trasmissione.
  void torrentAllaTv(String link) {
    void controlla() {
      if (trasmissione.contenuto?.indirizzo == link) return;
      trasmissione.removeListener(controlla);
      unawaited(torrent.ferma(link));
    }

    trasmissione.addListener(controlla);
    controlla();
  }

  late final anteprima = Anteprima(
    attiva: () => preferenze.anteprima && inVisione == 0,
    via: via,
    riuscito: canaleRiuscito,
  );

  late final trasmissione = Trasmissione(
    salva: _salvaDallaTv,
    segnala: (video, fase, posizione, durata) =>
        unawaited(segnala(video, fase, posizione, durata)),
    sveglio: (attivo) => unawaited(MotoreVideo.restaSveglio(attivo)),
    convertitore: Convertitore(lega: MotoreVideo.legaProcesso),
  );

  void usaAnteprima(bool accesa) {
    preferenze.anteprima = accesa;
    notifyListeners();
  }

  /// Aggiunge l'addon a [indirizzo], o lo rilegge se c'è già. Lancia un testo
  /// da mostrare.
  Future<Addon> aggiungiAddon(String indirizzo) async {
    final nuovo = await leggiAddonStremio(indirizzo: indirizzo);
    preferenze.addon = [
      for (final a in preferenze.addon)
        if (a.id != nuovo.id) a,
      nuovo,
    ];
    notifyListeners();
    return nuovo;
  }

  void togliAddon(Addon addon) {
    preferenze.addon = [
      for (final a in preferenze.addon)
        if (a.id != addon.id) a,
    ];
    notifyListeners();
  }

  /// C'è una configurazione della VPN importata.
  bool vpnPronta = false;
  Future<void>? _avvioVpn;

  /// Quante pagine del player sono aperte: il controllo aspetta.
  int get inVisione => _inVisione;
  int _inVisione = 0;
  set inVisione(int n) {
    _inVisione = n;
    // Le pagine lo cambiano mentre si costruiscono o si chiudono, quando non
    // si può ridisegnare altro.
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => playerAperto.value = _inVisione > 0,
    );
  }

  /// Sullo schermo c'è un video: i comandi della TV si fanno da parte.
  final playerAperto = ValueNotifier(false);

  Future<void> _avviaVpn() async {
    if (!vpn.disponibile) return;
    try {
      final testo = await vpnSalvata(cartellaDati: preferenze.cartella);
      vpnPronta = testo != null;
      if (testo != null && preferenze.vpn) await vpn.collega(testo);
      notifyListeners();
    } catch (e) {
      debugPrint('VPN: $e');
    }
  }

  /// Conserva la configurazione e si collega. Lancia un testo da mostrare.
  Future<void> importaVpn(String testo) async {
    ConfigurazioneVpn(testo);
    await conservaVpn(cartellaDati: preferenze.cartella, configurazione: testo);
    vpnPronta = true;
    await usaVpn(true);
  }

  Future<void> usaVpn(bool accesa) async {
    preferenze.vpn = accesa;
    notifyListeners();
    if (accesa) {
      await _avviaVpn();
      // Solo adesso si può sapere quali canali ne hanno bisogno.
      if (vpn.proxy != null) await controllaCanali();
    } else {
      await vpn.ferma();
    }
  }

  Future<void> usaVpnOvunque(bool ovunque) async {
    preferenze.vpnOvunque = ovunque;
    notifyListeners();
    if (vpn.proxy != null) await controllaCanali();
  }

  Future<void> togliVpn() async {
    await usaVpn(false);
    await conservaVpn(cartellaDati: preferenze.cartella);
    vpnPronta = false;
    notifyListeners();
  }

  bool get soloVpn => preferenze.vpn && preferenze.vpnOvunque;

  /// Se il canale passa dalla VPN, e il suo proxy se è collegata. Con [prova]
  /// si tenta anche se non risulta che gli serva.
  ({bool vpn, String? proxy}) via(Canale canale, {bool prova = false}) {
    final proxy = vpn.proxy;
    final conVpn =
        soloVpn || proxy != null && (prova || controllo.viaVpn(canale));
    return (vpn: conVpn, proxy: conVpn ? proxy : null);
  }

  /// Il canale è partito nel player: va in cima ai recenti.
  void visto(Canale canale) => preferenze.recenti = [
    canale.id,
    ...preferenze.recenti.where((id) => id != canale.id).take(19),
  ];

  /// Restituisce il motivo se non si è potuto fare.
  Future<String?> controllaCanali() async {
    final errore = await controllo.esegui(
      await studio.canali(),
      proxy: () => vpn.proxy,
      soloVpn: soloVpn,
      occupato: () => inVisione > 0,
    );
    notifyListeners();
    return errore;
  }

  void canaleRiuscito(Canale canale, {required bool vpn}) {
    if (controllo.riuscito(canale, vpn: vpn, soloVpn: soloVpn)) {
      notifyListeners();
    }
  }

  Studio? _studio;
  Studio get studio => _studio!;
  bool get pronto => _studio != null;

  bool aggiornamento = false;

  /// Versione più nuova da installare, se c'è.
  Aggiornamento? nuovaVersione;
  bool installando = false;

  Future<void> _cercaVersione() async {
    if (!aggiornabile) return;
    try {
      final info = await PackageInfo.fromPlatform();
      nuovaVersione = await cercaAggiornamento(info.version);
      notifyListeners();
    } catch (e) {
      debugPrint('Aggiornamenti: $e');
    }
  }

  /// Chiude l'app: la riapre l'installer. Restituisce solo se fallisce.
  Future<String> aggiornaApp() async {
    installando = true;
    notifyListeners();
    try {
      await installa(nuovaVersione!);
      // Un programma aperto non si può sostituire.
      await anteprima.chiudi();
      await trasmissione.ferma();
      await torrent.chiudi();
      await vpn.ferma();
      exit(0);
    } catch (e) {
      installando = false;
      notifyListeners();
      return 'Aggiornamento non riuscito: $e';
    }
  }

  String? erroreRete;
  EsitoLibreria? esitoLibreria;

  /// Apre l'app con il token già salvato. Falso se bisogna chiederlo.
  Future<bool> avvia() async {
    final token =
        Platform.environment['TMDB_TOKEN'] ??
        await tokenSalvato(cartellaDati: preferenze.cartella);
    if (token == null || token.isEmpty) return false;
    _usa(await _apri(token));
    return true;
  }

  Future<void> usaToken(String token) async {
    final nuovo = await _apri(token);
    try {
      await nuovo.conservaToken();
    } catch (_) {
      nuovo.dispose();
      rethrow;
    }
    _usa(nuovo);
  }

  Future<void> cambiaLingua(String lingua) async {
    preferenze.lingua = lingua;
    await avvia();
  }

  Future<Studio> _apri(String token) => Studio.apri(
    cartellaDati: preferenze.cartella,
    token: token,
    lingua: preferenze.lingua,
  );

  void _usa(Studio nuovo) {
    _studio = nuovo;
    _avvioVpn ??= _avviaVpn();
    notifyListeners();
    unawaited(_importaCronologia());
    unawaited(aggiorna());
  }

  /// Rinnova Home e libreria. Un errore non toglie i dati già presenti.
  Future<void> aggiorna({bool forza = false}) async {
    if (aggiornamento) return;
    aggiornamento = true;
    notifyListeners();
    final s = studio;
    // I canali non dipendono da TMDB: vanno per conto loro.
    unawaited(_aggiornaTv(forza: forza));
    unawaited(_cercaVersione());
    try {
      erroreRete = await s.aggiornaHome(forza: forza);
      notifyListeners();
      esitoLibreria = await s.aggiornaLibreria();
      erroreRete ??= esitoLibreria?.errore;
      notifyListeners();
      await s.sincronizza();
      await _leggiSegni();
    } catch (e) {
      erroreRete = '$e';
    } finally {
      aggiornamento = false;
      notifyListeners();
    }
    // Token o lingua cambiati nel frattempo: si riparte con quelli nuovi.
    if (!identical(s, _studio)) await aggiorna();
  }

  /// Rilegge liste e guide scadute; i loro errori sono nelle impostazioni.
  Future<void> _aggiornaTv({bool forza = false}) async {
    if (!pronto) return;
    try {
      await _canaliCompresi();
      await studio.aggiornaTv(forza: forza);
      notifyListeners();
      if (controllo.daFare) {
        await _avvioVpn;
        await controllaCanali();
      }
    } catch (e) {
      debugPrint('Canali TV: $e');
    }
  }

  /// Aggiunge la lista dei canali italiani, o la rinnova quando cambia. Se
  /// l'utente l'ha tolta non torna.
  Future<void> _canaliCompresi() async {
    const nome = 'Canali italiani';
    final file = File(
      '${preferenze.cartella}${Platform.pathSeparator}$nome.m3u',
    );
    if (preferenze.canaliProposti) {
      final liste = await studio.listeTv();
      if (!liste.any((l) => l.nome == nome)) return;
    }
    // Quella pubblicata; senza rete l'ultima avuta, o quella compresa.
    final testo =
        await scaricaLista() ??
        (file.existsSync()
            ? file.readAsStringSync()
            : await rootBundle.loadString('canali/italia.m3u'));
    if (preferenze.canaliProposti &&
        file.existsSync() &&
        file.readAsStringSync() == testo) {
      return;
    }
    file.writeAsStringSync(testo);
    await studio.aggiungiListaTv(origine: file.path);
    preferenze.canaliProposti = true;
  }

  Future<void> preferisci(Canale canale, bool preferito) async {
    await studio.preferisciCanale(id: canale.id, preferito: preferito);
    notifyListeners();
  }

  /// Rilegge i dati mostrati, senza altri effetti.
  void ridisegna() => notifyListeners();

  /// Legge da Trakt e Simkl; i loro errori si vedono nelle impostazioni.
  Future<void> _sincronizza() async {
    if (!pronto || aggiornamento) return;
    try {
      await studio.sincronizza();
      await _leggiSegni();
    } catch (e) {
      debugPrint('Sincronizzazione: $e');
    }
  }

  /// I dati locali sono cambiati: ridisegna e avvisa Trakt e Simkl.
  void cambiato() {
    notifyListeners();
    unawaited(_leggiSegni());
    unawaited(_invia());
  }

  Future<void> _invia() async {
    try {
      await studio.inviaModifiche();
    } catch (e) {
      debugPrint('Invio modifiche: $e');
    }
  }

  /// Avvio, pausa o fine per Trakt e Simkl. Senza account non fa nulla.
  Future<void> segnala(
    Video video,
    Fase fase,
    Duration posizione,
    Duration durata,
  ) async {
    try {
      await studio.segnala(
        video: video.id,
        fase: fase,
        posizioneMs: posizione.inMilliseconds,
        durataMs: durata.inMilliseconds,
      );
    } catch (e) {
      debugPrint('Riproduzione non segnalata: $e');
    }
    await _invia();
  }
}

class Ambito extends InheritedNotifier<Stato> {
  const Ambito({super.key, required Stato stato, required super.child})
    : super(notifier: stato);

  /// Senza dipendenza: per eventi e letture una tantum.
  static Stato di(BuildContext context) =>
      context.getInheritedWidgetOfExactType<Ambito>()!.notifier!;

  static Stato osserva(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<Ambito>()!.notifier!;
}
