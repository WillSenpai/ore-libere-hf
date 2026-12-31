import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:studio_comune/attivita.dart';
import 'package:studio_comune/cataloghi.dart';
import 'package:studio_comune/flusso.dart';
import 'package:studio_comune/fonti.dart';
import 'package:studio_comune/proxy_stream.dart';
import 'package:studio_comune/core.dart';
import 'package:studio_comune/vpn.dart';

import 'ponte.dart';
import 'stream.dart';
import 'torrent.dart';

/// Le scelte dell'utente, in un file accanto al catalogo.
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

  File get _file => File('$cartella/preferenze.json');

  String get lingua => _valori['lingua'] as String? ?? 'it-IT';
  set lingua(String v) => _scrivi('lingua', v);

  /// La VPN è accesa: ci si collega quando serve, cioè per un torrent.
  bool get vpn => _valori['vpn'] == true;
  set vpn(bool v) => _scrivi('vpn', v);

  /// Si è letto l'avviso sui torrent.
  bool get torrentAccettati => _valori['torrent'] == true;
  set torrentAccettati(bool v) => _scrivi('torrent', v);

  List<Addon> get addon => [
    for (final a in _valori['addon'] as List? ?? const [])
      if (a case {
        'nome': final String nome,
        'base': final String base,
        'tipi': final List<dynamic> tipi,
      })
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

  /// Scrive a parte e poi rinomina: una TV si spegne anche dalla spina.
  void _scrivi(String chiave, Object valore) {
    _valori[chiave] = valore;
    Directory(cartella).createSync(recursive: true);
    File('${_file.path}.nuovo')
      ..writeAsStringSync(jsonEncode(_valori), flush: true)
      ..renameSync(_file.path);
  }
}

/// La rete è caduta durante il video: cambiare sorgente non servirebbe.
class VideoInterrotto implements Exception {
  const VideoInterrotto();

  @override
  String toString() => 'Il video si è interrotto: il punto è salvato.';
}

/// Stato condiviso. Ogni notifica significa: i dati locali sono cambiati.
class StatoTv extends ChangeNotifier {
  StatoTv(this.preferenze, this.ponte, this.capacita, {this.programmi = ''});

  final Preferenze preferenze;
  final Ponte ponte;
  final Capacita capacita;
  final String programmi;

  late final Vpn vpn = Vpn(
    cartella: preferenze.cartella,
    programma: '$programmi/libstudio_vpn.so',
    android: true,
    cambiata: () {
      torrent.vpnCambiata();
      notifyListeners();
    },
  );
  late final Torrent torrent = Torrent(
    cartella: preferenze.cartella,
    proxy: () => vpn.socks,
    collega: collegaVpn,
  );

  /// C'è una configurazione della VPN importata.
  bool vpnPronta = false;

  Studio? _studio;
  Studio get studio => _studio!;
  bool get pronto => _studio != null;

  /// La prima configurazione è finita: si può mostrare la Home.
  bool configurato = false;

  /// Che cosa si è visto e iniziato, per i segni sulle locandine.
  Segni segni = Segni(const []);
  String? erroreRete;
  bool aggiornamento = false;
  Timer? _riprovaDopo;
  int _tentativi = 0;

  final _voci = <String, CaricatoreVoci>{};

  /// Gli stream con un errore del server, finché l'app resta aperta: vanno in
  /// fondo, così riprendendo un video si parte da quello che funziona.
  final _rotti = <String>{};

  /// Falso se manca la chiave.
  Future<bool> avvia() async {
    final token = await tokenSalvato(cartellaDati: preferenze.cartella);
    if (token == null || token.isEmpty) return false;
    _usa(await _apri(token));
    try {
      vpnPronta = await vpnSalvata(cartellaDati: preferenze.cartella) != null;
    } catch (e) {
      debugPrint('VPN: $e');
    }
    configurato = true;
    notifyListeners();
    return true;
  }

  Future<Studio> _apri(String token) => Studio.apri(
    cartellaDati: preferenze.cartella,
    token: token,
    lingua: preferenze.lingua,
  );

  /// Verifica la chiave, la conserva e la usa.
  Future<void> usaChiave(String token) async {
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

  void configura() {
    configurato = true;
    notifyListeners();
  }

  @visibleForTesting
  void usaStudio(Studio studio) => _studio = studio;

  void _usa(Studio nuovo) {
    _studio = nuovo;
    // Titoli e generi sono nella lingua di prima.
    _dimenticaVoci();
    notifyListeners();
    unawaited(aggiorna());
  }

  Future<void> aggiorna({bool forza = false}) async {
    if (aggiornamento || !pronto) return;
    aggiornamento = true;
    final s = studio;
    try {
      erroreRete = await s.aggiornaHome(forza: forza);
    } catch (e) {
      erroreRete = '$e';
    }
    aggiornamento = false;
    await attivitaCambiata();
    _riprovaDopo?.cancel();
    if (erroreRete == null) {
      _tentativi = 0;
      for (final c in _voci.values) {
        if (c.voci.isEmpty && c.errore != null) c.carica(const FiltriVoci());
      }
    } else if (_tentativi++ < 5) {
      // All'accensione della TV il Wi-Fi arriva spesso dopo l'app.
      _riprovaDopo = Timer(const Duration(seconds: 20), aggiorna);
    }
    // Chiave o lingua cambiate nel frattempo.
    if (!identical(s, _studio)) await aggiorna();
  }

  /// L'attività salvata è cambiata: rilegge i segni e ridisegna. Con [completa]
  /// riconosce prima i titoli aperti da un addon.
  Future<void> attivitaCambiata({bool completa = false}) async {
    try {
      segni = Segni(await studio.stati());
      if (completa) {
        notifyListeners();
        await studio.completaVisioni();
        segni = Segni(await studio.stati());
      }
    } catch (e) {
      debugPrint('Attività non letta: $e');
    }
    notifyListeners();
  }

  Future<void> segna(List<RifOpera> opere, bool visto) async {
    await studio.segnaOpere(opere: opere, visto: visto);
    await attivitaCambiata();
  }

  /// Conserva la configurazione e comincia a collegarsi. Lancia un testo da
  /// mostrare.
  Future<void> importaVpn(String testo) async {
    if (!ConfigurazioneVpn(testo).conDns) {
      throw 'Nel file manca il DNS: senza, i nomi dei server si cercherebbero '
          'fuori dalla VPN.';
    }
    // Può arrivare prima della chiave TMDB, quando non c'è ancora nulla.
    Directory(preferenze.cartella).createSync(recursive: true);
    await conservaVpn(cartellaDati: preferenze.cartella, configurazione: testo);
    vpnPronta = true;
    preferenze.vpn = true;
    notifyListeners();
    unawaited(vpn.collega(testo));
  }

  /// Si collega, se la VPN è accesa e non lo è già.
  Future<void> collegaVpn() async {
    if (!preferenze.vpn || vpn.socks != null) return;
    final testo = await vpnSalvata(cartellaDati: preferenze.cartella);
    if (testo != null) await vpn.collega(testo);
  }

  Future<void> usaVpn(bool accesa) async {
    preferenze.vpn = accesa;
    notifyListeners();
    await (accesa ? collegaVpn() : vpn.ferma());
  }

  Future<void> togliVpn() async {
    await usaVpn(false);
    await conservaVpn(cartellaDati: preferenze.cartella);
    vpnPronta = false;
    notifyListeners();
  }

  /// Aggiunge l'addon a [indirizzo], o lo rilegge se c'è già. Lancia un testo
  /// da mostrare.
  Future<String> aggiungiAddon(String indirizzo) async {
    final nuovo = await leggiAddonStremio(indirizzo: indirizzo);
    _cambiaAddon([
      for (final a in preferenze.addon)
        if (a.id != nuovo.id) a,
      nuovo,
    ]);
    return nuovo.nome;
  }

  void togliAddon(Addon addon) => _cambiaAddon([
    for (final a in preferenze.addon)
      if (a.id != addon.id) a,
  ]);

  void _cambiaAddon(List<Addon> v) {
    preferenze.addon = v;
    // Le voci di un addon tolto non devono restare: si riparte da capo.
    _dimenticaVoci();
    notifyListeners();
  }

  void _dimenticaVoci() {
    for (final c in _voci.values) {
      c.dispose();
    }
    _voci.clear();
  }

  /// Le voci dei cataloghi per "movie" o "series", in comune tra le pagine:
  /// sulla TV la memoria è poca.
  CaricatoreVoci voci(String tipo) => _voci[tipo] ??= CaricatoreVoci(
    tipo: tipo,
    studio: () => studio,
    addons: () async => [
      for (final a in [...await addonsStremio(), ...preferenze.addon])
        if (a.tipi.contains(tipo)) a,
    ],
  )..carica(const FiltriVoci());

  /// Gli stream apribili di un film o di un episodio.
  Future<List<SorgenteStream>> stream(RifOpera o) async {
    final addons = [...await addonsStremio(), ...preferenze.addon];
    final tipo = o.tipo == Tipo.film ? 'movie' : 'series';
    Future<List<SorgenteStream>> cerca(String id) async => rottiInFondo(
      ordinaStream(await flussiDaTutti(addons, tipo: tipo, id: id), capacita),
    );
    final trovati = await cerca(o.episodioId!);
    if (trovati.any((s) => !eTorrent(s.url)) ||
        o.tipo == Tipo.film ||
        o.addonId == null) {
      return trovati;
    }
    // Qualche addon usa per gli episodi un id tutto suo.
    final episodi = await episodiDaTutti(
      addons,
      id: o.addonId!,
    ).timeout(const Duration(seconds: 8), onTimeout: () => const []);
    for (final e in episodi) {
      if (e.stagione == o.stagione &&
          e.numero == o.episodio &&
          e.id != o.episodioId) {
        final altri = await cerca(e.id);
        return altri.isEmpty ? trovati : altri;
      }
    }
    return trovati;
  }

  /// Apre [s] nel player, dal punto salvato, e ricorda dove si arriva. Dà
  /// "chiuso" o "finito"; lancia un testo da mostrare se la sorgente non va, e
  /// [VideoInterrotto] se è caduta la rete. Se nel frattempo [ancora] diventa
  /// falso non apre nulla. Di un torrent [segui] dice a che punto è.
  Future<String> guarda(
    RifOpera opera,
    SorgenteStream s, {
    bool Function()? ancora,
    void Function(String)? segui,
  }) async {
    if (!eTorrent(s.url)) return _guarda(opera, s, ancora);
    try {
      return await _guarda(
        opera,
        s,
        ancora,
        torrent: (magnet) => torrent.apri(magnet, ancora: ancora, segui: segui),
      );
    } on TorrentInterrotto {
      return 'chiuso';
    } finally {
      await torrent.ferma();
    }
  }

  Future<String> _guarda(
    RifOpera opera,
    SorgenteStream s,
    bool Function()? ancora, {
    Future<String> Function(String magnet)? torrent,
  }) async {
    final flusso = await risolviSorgente(s, torrent: torrent);
    if (flusso == null) throw 'Questa sorgente non dà un link valido.';
    final visione = await studio.visione(opera: opera);
    final salvata = Duration(milliseconds: visione?.posizioneMs ?? 0);
    final inizio = salvata > const Duration(seconds: 5)
        ? salvata
        : Duration.zero;
    if (ancora != null && !ancora()) return 'chiuso';
    final registro = Registrazione(studio, opera: opera);
    // Il video ha bisogno della memoria più delle locandine.
    PaintingBinding.instance.imageCache
      ..clear()
      ..clearLiveImages();
    int? codice;
    for (final indirizzo
        in torrent == null
            ? indirizziDaProvare(flusso.indirizzo)
            : [flusso.indirizzo]) {
      var partito = false;
      final fine = await ponte.guarda(
        indirizzo,
        titolo: nomeOpera(opera),
        lingua: preferenze.lingua.split('-').first,
        intestazioni: flusso.intestazioni,
        inizio: inizio,
        paziente: torrent != null,
        segui: (posizione, durata, avanza) {
          registro.scorre(avanza);
          partito = partito || avanza;
          if (partito && posizione > Duration.zero && durata > Duration.zero) {
            unawaited(registro.salva(posizione, durata));
          }
        },
      );
      registro.scorre(false);
      if (partito && fine.durata > Duration.zero) {
        // Se il server smette di mandare dati non è un film visto.
        final finito =
            fine.esito == 'finito' &&
            arrivatoInFondo(fine.posizione, fine.durata);
        await registro.salva(
          finito ? fine.durata : fine.posizione,
          fine.durata,
        );
      }
      if (partito) unawaited(attivitaCambiata(completa: true));
      if (fine.esito != 'errore') return fine.esito;
      if (torrent != null) throw await this.torrent.motivo();
      final rotto = (fine.http ?? 0) >= 400;
      if (rotto) _rotti.add(_chiave(s));
      if (partito) {
        if (!rotto) throw const VideoInterrotto();
        throw 'Il video si è interrotto: sul server mancano dei pezzi.';
      }
      codice = fine.http ?? codice;
      debugPrint('Player: ${fine.errore} ${fine.http ?? ''}');
    }
    throw await motivoDelFallimento(
      flusso.indirizzo,
      flusso.intestazioni,
      nelVideo: codice,
    );
  }

  static String _chiave(SorgenteStream s) => s.url ?? s.externalUrl ?? '';

  /// [tutti], con in fondo quelli che si sono già rivelati rotti.
  List<SorgenteStream> rottiInFondo(List<SorgenteStream> tutti) => [
    for (final s in tutti)
      if (!_rotti.contains(_chiave(s))) s,
    for (final s in tutti)
      if (_rotti.contains(_chiave(s))) s,
  ];

  @override
  void dispose() {
    _riprovaDopo?.cancel();
    unawaited(vpn.ferma());
    for (final c in _voci.values) {
      c.dispose();
    }
    super.dispose();
  }
}

class Ambito extends InheritedNotifier<StatoTv> {
  const Ambito({super.key, required StatoTv stato, required super.child})
    : super(notifier: stato);

  static StatoTv di(BuildContext context) =>
      context.getInheritedWidgetOfExactType<Ambito>()!.notifier!;

  static StatoTv osserva(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<Ambito>()!.notifier!;
}
