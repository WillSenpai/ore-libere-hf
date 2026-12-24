/// VPN WireGuard usata dai soli canali TV: un processo a parte offre a Studio
/// un proxy locale, senza driver né permessi di amministratore.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint;

import 'controllo.dart' show clientHttp;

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

  /// Le chiavi non vanno su disco: il client le prende dall'ambiente.
  Map<String, String> get ambiente => {
    'STUDIO_VPN_CHIAVE': _interfaccia['privatekey']!,
    for (final (i, s) in _server.indexed)
      'STUDIO_VPN_CONDIVISA_$i': ?s['presharedkey'],
  };

  String perIlClient(int porta) {
    final dns = (_interfaccia['dns'] ?? '')
        .split(',')
        .map((d) => d.trim())
        // Può contenere anche domini di ricerca.
        .where((d) => InternetAddress.tryParse(d) != null)
        .join(',');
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
      '',
    ].join('\n');
  }
}

class Vpn {
  Vpn({
    required this.cartella,
    required this.cambiata,
    this.lega,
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

  /// Risponde con una riga `loc=` e la sigla del paese da cui si esce.
  final Uri verifica;
  final Duration attesa;

  /// Ogni quanto si controlla, e si riprova se è caduta.
  final Duration pausa;

  FaseVpn fase = FaseVpn.spenta;
  String? paese;
  String? errore;

  int _porta = 0;
  Process? _processo;
  Timer? _sorveglia;

  /// Cambia a ogni collegamento: quelli superati si fermano da soli.
  int _turno = 0;

  bool get disponibile => Platform.isWindows && File(programma).existsSync();

  /// Indirizzo del proxy, solo se la VPN funziona davvero.
  String? get proxy => fase == FaseVpn.collegata ? '127.0.0.1:$_porta' : null;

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
      final presa = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      _porta = presa.port;
      await presa.close();
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(configurazione.perIlClient(_porta));
      if (turno != _turno) return;
      final processo = await Process.start(programma, [
        '-s',
        '-c',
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
