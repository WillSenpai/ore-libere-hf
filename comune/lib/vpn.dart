/// VPN WireGuard: un processo a parte offre a Studio un proxy locale, senza
/// driver né permessi di amministratore. La usa solo ciò che ne ha bisogno.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint;

/// Un client che passa da [proxy], se c'è.
HttpClient clientHttp({String? proxy}) => HttpClient()
  ..connectionTimeout = const Duration(seconds: 10)
  ..findProxy = ((_) => proxy == null ? 'DIRECT' : 'PROXY $proxy');

enum FaseVpn { spenta, collegamento, collegata, errore }

/// Ciò che serve di un file .conf di WireGuard. Lancia una `String` da
/// mostrare se non va bene.
class ConfigurazioneVpn {
  ConfigurazioneVpn(String testo) {
    Map<String, String>? sezione;
    for (final grezza in const LineSplitter().convert(testo)) {
      final riga = grezza.split('#').first.trim();
      if (riga.isEmpty) continue;
      if (riga.startsWith('[')) {
        sezione = switch (riga.toLowerCase()) {
          '[interface]' => _interfaccia,
          '[peer]' => (_server..add({})).last,
          _ => {},
        };
        continue;
      }
      final i = riga.indexOf('=');
      if (i < 0 || sezione == null) continue;
      final nome = riga.substring(0, i).trim().toLowerCase();
      final valore = riga.substring(i + 1).trim();
      // Il client leggerebbe $NOME come una variabile d'ambiente.
      if (valore.contains(r'$')) throw 'Il file contiene un valore non valido.';
      sezione.update(nome, (v) => '$v,$valore', ifAbsent: () => valore);
    }
    if (!_chiave(_interfaccia['privatekey']) ||
        _interfaccia['address'] == null ||
        _server.isEmpty ||
        _server.any((s) => !_chiave(s['publickey']) || s['endpoint'] == null)) {
      throw 'Non è un file di configurazione WireGuard completo.';
    }
  }

  final _interfaccia = <String, String>{};
  final _server = <Map<String, String>>[];

  static bool _chiave(String? v) {
    try {
      return base64.decode(v ?? '').length == 32;
    } on FormatException {
      return false;
    }
  }

  /// Senza, i nomi si chiederebbero alla rete di casa.
  bool get conDns => _dns.isNotEmpty;

  List<String> get _dns => [
    for (final d in (_interfaccia['dns'] ?? '').split(','))
      // Può contenere anche domini di ricerca.
      if (InternetAddress.tryParse(d.trim()) != null) d.trim(),
  ];

  /// Cerca qui gli indirizzi dei server: su Android il client non sa farlo.
  Future<void> risolviServer() async {
    for (final s in _server) {
      final intero = s['endpoint']!;
      final i = intero.lastIndexOf(':');
      if (i < 0) throw 'Non è un file di configurazione WireGuard completo.';
      final (nome, porta) = (intero.substring(0, i), intero.substring(i));
      if (nome.startsWith('[') || InternetAddress.tryParse(nome) != null) {
        continue;
      }
      try {
        final trovati = await InternetAddress.lookup(nome);
        final ip = trovati.firstWhere(
          (i) => i.type == InternetAddressType.IPv4,
          orElse: () => trovati.first,
        );
        final v6 = ip.type == InternetAddressType.IPv6;
        s['endpoint'] = '${v6 ? '[${ip.address}]' : ip.address}$porta';
      } on SocketException {
        throw 'Il server della VPN non si trova: controlla la connessione.';
      }
    }
  }

  /// Le chiavi non vanno su disco: il client le prende dall'ambiente.
  Map<String, String> get ambiente => {
    'STUDIO_VPN_CHIAVE': _interfaccia['privatekey']!,
    for (final (i, s) in _server.indexed)
      'STUDIO_VPN_CONDIVISA_$i': ?s['presharedkey'],
  };

  /// Con [portaSocks] il client offre anche un proxy SOCKS5.
  String perIlClient(int porta, {int? portaSocks}) {
    final dns = _dns.join(',');
    return [
      '[Interface]',
      'Address = ${_interfaccia['address']}',
      r'PrivateKey = $STUDIO_VPN_CHIAVE',
      if (dns.isNotEmpty) 'DNS = $dns',
      if (_interfaccia['mtu'] case final mtu?) 'MTU = $mtu',
      for (final (i, s) in _server.indexed) ...[
        '[Peer]',
        'PublicKey = ${s['publickey']}',
        if (s['presharedkey'] != null)
          'PresharedKey = \$STUDIO_VPN_CONDIVISA_$i',
        'Endpoint = ${s['endpoint']}',
        if (s['allowedips'] case final ip?) 'AllowedIPs = $ip',
        'PersistentKeepalive = ${s['persistentkeepalive'] ?? 25}',
      ],
      '[http]',
      'BindAddress = 127.0.0.1:$porta',
      if (portaSocks != null) ...[
        '[Socks5]',
        'BindAddress = 127.0.0.1:$portaSocks',
      ],
      '',
    ].join('\n');
  }
}

class Vpn {
  Vpn({
    required this.cartella,
    required this.cambiata,
    this.lega,
    this.android = false,
    String? programma,
    Uri? verifica,
    this.attesa = const Duration(seconds: 25),
    this.pausa = const Duration(minutes: 1),
  }) : programma =
           programma ??
           '${File(Platform.resolvedExecutable).parent.path}'
               '${Platform.pathSeparator}$_nome',
       verifica =
           verifica ?? Uri.parse('https://www.cloudflare.com/cdn-cgi/trace');

  static const _nome = 'studio-vpn.exe';

  final String cartella;
  final void Function() cambiata;

  /// Riceve il pid del client: non deve restare aperto senza Studio.
  final Future<void> Function(int pid)? lega;
  final String programma;

  /// Il client per la TV: offre anche il SOCKS5 e non cerca i nomi da solo.
  final bool android;

  /// Risponde con una riga `loc=` e la sigla del paese da cui si esce.
  final Uri verifica;
  final Duration attesa;

  /// Ogni quanto si controlla, e si riprova se è caduta.
  final Duration pausa;

  FaseVpn fase = FaseVpn.spenta;
  String? paese;
  String? errore;

  int _porta = 0;
  int? _portaSocks;
  Process? _processo;
  Timer? _sorveglia;

  /// Cambia a ogni collegamento: quelli superati si fermano da soli.
  int _turno = 0;

  bool get disponibile => File(programma).existsSync();

  /// Indirizzo del proxy, solo se la VPN funziona davvero.
  String? get proxy => fase == FaseVpn.collegata ? '127.0.0.1:$_porta' : null;

  /// Lo stesso, come SOCKS5: c'è solo su Android.
  String? get socks => fase == FaseVpn.collegata && _portaSocks != null
      ? '127.0.0.1:$_portaSocks'
      : null;

  static Future<int> _portaLibera() async {
    final presa = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final porta = presa.port;
    await presa.close();
    return porta;
  }

  void _passa(FaseVpn nuova, [String? motivo]) {
    if (fase == nuova && errore == motivo) return;
    fase = nuova;
    errore = motivo;
    cambiata();
  }

  Future<void> collega(String testo) async {
    await _chiudi();
    final turno = ++_turno;
    paese = null;
    _passa(FaseVpn.collegamento);
    final file = File('$cartella${Platform.pathSeparator}vpn-$turno.conf');
    try {
      final configurazione = ConfigurazioneVpn(testo);
      if (android) await configurazione.risolviServer();
      _porta = await _portaLibera();
      _portaSocks = android ? await _portaLibera() : null;
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(
        configurazione.perIlClient(_porta, portaSocks: _portaSocks),
      );
      if (turno != _turno) return;
      final processo = await Process.start(programma, [
        if (!android) ...['-s', '-c'],
        file.path,
      ], environment: configurazione.ambiente);
      if (turno != _turno) {
        processo.kill();
        return;
      }
      _processo = processo;
      // Se non riesce la VPN funziona lo stesso.
      unawaited(
        lega?.call(processo.pid).catchError((Object e) {
          debugPrint('VPN: $e');
        }),
      );
      unawaited(processo.stdout.drain<void>());
      unawaited(processo.stderr.drain<void>());
      var chiuso = false;
      unawaited(
        processo.exitCode.then((_) {
          chiuso = true;
          if (turno != _turno) return;
          _passa(FaseVpn.errore, 'La VPN si è chiusa: controlla il file.');
          _ricontrolla(turno, testo);
        }),
      );
      final fine = DateTime.now().add(attesa);
      while (turno == _turno && !chiuso) {
        final va = await _funziona();
        if (turno != _turno || chiuso) return;
        if (va || DateTime.now().isAfter(fine)) {
          va
              ? _passa(FaseVpn.collegata)
              : _passa(FaseVpn.errore, 'Il server della VPN non risponde.');
          _ricontrolla(turno, testo);
          return;
        }
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
    } catch (e) {
      if (turno != _turno) return;
      await _chiudi();
      _passa(FaseVpn.errore, e is String ? e : 'La VPN non si avvia: $e');
    } finally {
      if (file.existsSync()) file.deleteSync();
    }
  }

  /// Su Windows il client può restare muto dopo un'interruzione della rete:
  /// se non va più si riavvia, finché non si ricollega.
  void _ricontrolla(int turno, String testo) {
    _sorveglia?.cancel();
    _sorveglia = Timer(pausa, () async {
      final va =
          fase == FaseVpn.collegata && (await _funziona() || await _funziona());
      if (turno != _turno) return;
      va ? _ricontrolla(turno, testo) : unawaited(collega(testo));
    });
  }

  Future<bool> _funziona() async {
    final http = clientHttp(proxy: '127.0.0.1:$_porta');
    try {
      final testo = await () async {
        final risposta = await (await http.getUrl(verifica)).close();
        if (risposta.statusCode != HttpStatus.ok) return null;
        return utf8.decodeStream(risposta);
      }().timeout(const Duration(seconds: 6));
      if (testo == null) return false;
      paese = RegExp(
        r'^loc=(\w+)',
        multiLine: true,
      ).firstMatch(testo)?.group(1);
      return true;
    } catch (_) {
      return false;
    } finally {
      http.close(force: true);
    }
  }

  Future<void> _chiudi() async {
    _turno++;
    _sorveglia?.cancel();
    final processo = _processo;
    _processo = null;
    if (processo == null) return;
    processo.kill();
    await processo.exitCode.timeout(
      const Duration(seconds: 3),
      onTimeout: () => -1,
    );
  }

  Future<void> ferma() async {
    await _chiudi();
    paese = null;
    _passa(FaseVpn.spenta);
  }
}
