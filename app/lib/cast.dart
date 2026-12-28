/// Google Cast: trova i ricevitori sulla rete e parla con loro.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

@immutable
class Ricevitore {
  const Ricevitore({
    required this.nome,
    required this.modello,
    required this.indirizzo,
    required this.porta,
    required this.locale,
  });

  final String nome;
  final String modello;
  final String indirizzo;
  final int porta;

  /// L'indirizzo del PC sulla rete della TV: è da lì che ha risposto.
  final InternetAddress locale;

  @override
  bool operator ==(Object other) =>
      other is Ricevitore &&
      other.indirizzo == indirizzo &&
      other.porta == porta;

  @override
  int get hashCode => Object.hash(indirizzo, porta);
}

/// «Chi offre _googlecast._tcp.local?», con risposta diretta a chi chiede.
final domandaMdns = Uint8List.fromList([
  0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, //
  11, ...'_googlecast'.codeUnits, 4, ...'_tcp'.codeUnits,
  5, ...'local'.codeUnits, 0, 0, 12, 0x80, 1,
]);

/// I ricevitori che mostrano video descritti in una risposta arrivata da [da].
List<Ricevitore> leggiMdns(Uint8List dati, String da, InternetAddress locale) {
  final b = ByteData.sublistView(dati);
  final campi = <String, Map<String, String>>{};
  final porte = <String, int>{};

  (String, int) nome(int i) {
    final parti = <String>[];
    int? dopo;
    // I rimandi di un pacchetto malfatto possono girare in tondo.
    for (var passi = 0; passi < 64; passi++) {
      final n = dati[i];
      if (n == 0) return (parti.join('.'), dopo ?? i + 1);
      if (n & 0xC0 == 0xC0) {
        dopo ??= i + 2;
        i = b.getUint16(i) & 0x3FFF;
        continue;
      }
      parti.add(
        utf8.decode(dati.sublist(i + 1, i + 1 + n), allowMalformed: true),
      );
      i += n + 1;
    }
    throw const FormatException('Nome troppo lungo');
  }

  try {
    var i = 12;
    for (var n = b.getUint16(4); n > 0; n--) {
      i = nome(i).$2 + 4;
    }
    final record = b.getUint16(6) + b.getUint16(8) + b.getUint16(10);
    for (var n = 0; n < record; n++) {
      final (chi, dopo) = nome(i);
      final tipo = b.getUint16(dopo);
      final inizio = dopo + 10;
      final fine = inizio + b.getUint16(dopo + 8);
      if (chi.contains('._googlecast._tcp.')) {
        if (tipo == 33) porte[chi] = b.getUint16(inizio + 4);
        if (tipo == 16) {
          final testi = campi.putIfAbsent(chi, () => {});
          for (var j = inizio; j < fine; j += dati[j] + 1) {
            final testo = utf8.decode(
              dati.sublist(j + 1, j + 1 + dati[j]),
              allowMalformed: true,
            );
            final uguale = testo.indexOf('=');
            if (uguale > 0) {
              testi[testo.substring(0, uguale)] = testo.substring(uguale + 1);
            }
          }
        }
      }
      i = fine;
    }
  } on Exception {
    return const [];
  } on RangeError {
    return const [];
  }
  return [
    for (final MapEntry(:key, value: t) in campi.entries)
      // Il primo bit dice se ha uno schermo: gli altoparlanti no.
      if ((int.tryParse(t['ca'] ?? '') ?? 1).isOdd)
        Ricevitore(
          nome: t['fn'] ?? t['md'] ?? da,
          modello: t['md'] ?? '',
          indirizzo: da,
          porta: porte[key] ?? 8009,
          locale: locale,
        ),
  ];
}

/// Cerca i ricevitori su tutte le reti del PC, finché si ascolta.
Stream<Ricevitore> cercaRicevitori() {
  final prese = <RawDatagramSocket>[];
  final visti = <Ricevitore>{};
  Timer? ripeti;
  late final StreamController<Ricevitore> uscita;

  void chiedi() {
    for (final p in prese) {
      try {
        p.send(domandaMdns, InternetAddress('224.0.0.251'), 5353);
      } on SocketException {
        // Una scheda senza rete non deve fermare le altre.
      }
    }
  }

  Future<void> avvia() async {
    final schede = await NetworkInterface.list(type: InternetAddressType.IPv4);
    for (final indirizzo in schede.expand((s) => s.addresses)) {
      try {
        final presa = await RawDatagramSocket.bind(indirizzo, 0);
        if (uscita.isClosed) return presa.close();
        presa.setRawOption(
          RawSocketOption(
            RawSocketOption.levelIPv4,
            RawSocketOption.IPv4MulticastInterface,
            indirizzo.rawAddress,
          ),
        );
        presa.listen((evento) {
          if (evento != RawSocketEvent.read) return;
          for (Datagram? d; (d = presa.receive()) != null;) {
            leggiMdns(
              d!.data,
              d.address.address,
              indirizzo,
            ).where(visti.add).forEach(uscita.add);
          }
        }, onError: (_) {});
        prese.add(presa);
      } on SocketException {
        continue;
      }
    }
    chiedi();
    ripeti = Timer.periodic(const Duration(seconds: 2), (_) => chiedi());
  }

  uscita = StreamController(
    onListen: () => unawaited(avvia()),
    onCancel: () {
      ripeti?.cancel();
      for (final p in prese) {
        p.close();
      }
      unawaited(uscita.close());
    },
  );
  return uscita.stream;
}

typedef MessaggioCast = ({
  String da,
  String spazio,
  Map<String, dynamic> corpo,
});

/// Un messaggio del protocollo: un protobuf di sei campi, sempre gli stessi.
Uint8List scriviMessaggio(String a, String spazio, Object corpo) {
  final b = BytesBuilder()..add([0x08, 0]);
  void testo(int campo, String valore) {
    final dati = utf8.encode(valore);
    b.addByte(campo << 3 | 2);
    var n = dati.length;
    while (n > 0x7F) {
      b.addByte(n & 0x7F | 0x80);
      n >>= 7;
    }
    b
      ..addByte(n)
      ..add(dati);
  }

  testo(2, 'sender-studio');
  testo(3, a);
  testo(4, spazio);
  b.add([0x28, 0]);
  testo(6, jsonEncode(corpo));
  final dati = b.takeBytes();
  return Uint8List(4 + dati.length)
    ..buffer.asByteData().setUint32(0, dati.length)
    ..setAll(4, dati);
}

MessaggioCast? leggiMessaggio(Uint8List dati) {
  var i = 0;
  int numero() {
    var n = 0;
    for (var s = 0; ; s += 7) {
      final b = dati[i++];
      n |= (b & 0x7F) << s;
      if (b < 0x80) return n;
    }
  }

  final testi = <int, String>{};
  try {
    while (i < dati.length) {
      final chiave = numero();
      if (chiave & 7 == 0) {
        numero();
      } else {
        final n = numero();
        testi[chiave >> 3] = utf8.decode(
          dati.sublist(i, i + n),
          allowMalformed: true,
        );
        i += n;
      }
    }
    final corpo = jsonDecode(testi[6] ?? '');
    return corpo is Map<String, dynamic>
        ? (da: testi[2] ?? '', spazio: testi[4] ?? '', corpo: corpo)
        : null;
  } on Exception {
    return null;
  } on RangeError {
    return null;
  }
}

const spazioRicevitore = 'urn:x-cast:com.google.cast.receiver';
const spazioMedia = 'urn:x-cast:com.google.cast.media';
const _spazioCollegamento = 'urn:x-cast:com.google.cast.tp.connection';
const _spazioBattito = 'urn:x-cast:com.google.cast.tp.heartbeat';

typedef Collega = Future<Socket> Function(String indirizzo, int porta);

/// I ricevitori hanno un certificato proprio, che nessuna autorità firma.
Future<Socket> _collegaTls(String indirizzo, int porta) => SecureSocket.connect(
  indirizzo,
  porta,
  onBadCertificate: (_) => true,
  timeout: const Duration(seconds: 6),
);

class ConnessioneCast {
  ConnessioneCast._(this._presa) {
    _presa.listen(
      _ricevi,
      onError: (_) => chiudi(),
      onDone: chiudi,
      cancelOnError: true,
    );
    // Gli errori di scrittura arrivano da qui.
    _presa.done.then((_) => chiudi(), onError: (_) => chiudi());
    _battito = Timer.periodic(const Duration(seconds: 5), (_) {
      if (DateTime.now().difference(_sentito) > const Duration(seconds: 20)) {
        chiudi();
      } else {
        invia('receiver-0', _spazioBattito, {'type': 'PING'});
      }
    });
    collegaA('receiver-0');
  }

  static Future<ConnessioneCast> apri(
    Ricevitore r, {
    Collega collega = _collegaTls,
  }) async => ConnessioneCast._(await collega(r.indirizzo, r.porta));

  final Socket _presa;
  late final Timer _battito;
  final _messaggi = StreamController<MessaggioCast>.broadcast();
  final _attese = <int, Completer<Map<String, dynamic>>>{};
  final _arrivo = BytesBuilder();
  DateTime _sentito = DateTime.now();
  int _ultima = 0;
  bool _chiusa = false;

  late final InternetAddress remoto = _presa.remoteAddress;

  /// Finisce quando cade il collegamento.
  Stream<MessaggioCast> get messaggi => _messaggi.stream;
  bool get chiusa => _chiusa;

  void invia(String a, String spazio, Map<String, Object?> corpo) {
    if (!_chiusa) _presa.add(scriviMessaggio(a, spazio, corpo));
  }

  void collegaA(String a) => invia(a, _spazioCollegamento, {
    'type': 'CONNECT',
    'origin': <String, Object>{},
  });

  /// Invia e aspetta la risposta con lo stesso numero.
  Future<Map<String, dynamic>> richiedi(
    String a,
    String spazio,
    Map<String, Object?> corpo, {
    Duration limite = const Duration(seconds: 10),
  }) {
    if (_chiusa) throw const SocketException.closed();
    final numero = ++_ultima;
    final attesa = _attese[numero] = Completer();
    invia(a, spazio, {...corpo, 'requestId': numero});
    return attesa.future
        .timeout(limite)
        .whenComplete(() => _attese.remove(numero));
  }

  void _ricevi(Uint8List pezzo) {
    // La TV può rispondere ancora mentre si chiude.
    if (_chiusa) return;
    _sentito = DateTime.now();
    _arrivo.add(pezzo);
    var dati = _arrivo.takeBytes();
    while (dati.length >= 4) {
      final n = ByteData.sublistView(dati).getUint32(0);
      // Il protocollo non supera i 64 KB.
      if (n > 1 << 20) return chiudi();
      if (dati.length < 4 + n) break;
      final m = leggiMessaggio(Uint8List.sublistView(dati, 4, 4 + n));
      dati = Uint8List.sublistView(dati, 4 + n);
      if (m == null) continue;
      if (m.corpo['type'] == 'PING') {
        invia(m.da, _spazioBattito, {'type': 'PONG'});
        continue;
      }
      _messaggi.add(m);
      final attesa = _attese[m.corpo['requestId']];
      if (attesa != null && !attesa.isCompleted) attesa.complete(m.corpo);
    }
    _arrivo.add(dati);
  }

  void chiudi() {
    if (_chiusa) return;
    _chiusa = true;
    _battito.cancel();
    for (final a in [..._attese.values]) {
      if (!a.isCompleted) a.completeError(const SocketException.closed());
    }
    unawaited(_messaggi.close());
    // Lascia partire ciò che è già in coda.
    unawaited(
      _presa
          .flush()
          .timeout(const Duration(seconds: 1))
          .catchError((_) {})
          .whenComplete(_presa.destroy),
    );
  }
}
