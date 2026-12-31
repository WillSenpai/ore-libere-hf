import 'package:flutter_test/flutter_test.dart';
import 'package:studio_comune/core.dart';
import 'package:studio_tv/torrent.dart';

StatoMagnet _s({
  bool trovato = false,
  bool pronto = false,
  int utenti = 0,
  int velocita = 0,
  String? errore,
}) => StatoMagnet(
  attivo: true,
  trovato: trovato,
  pronto: pronto,
  utenti: utenti,
  velocita: velocita,
  errore: errore,
);

void main() {
  String? via;
  late List<StatoMagnet> stati;
  late List<String?> aperti;
  late int fermati;
  late void Function() collega;
  late Torrent torrent;

  setUp(() {
    via = '127.0.0.1:1';
    stati = [];
    aperti = [];
    fermati = 0;
    collega = () {};
    torrent = Torrent(
      cartella: '/dati',
      proxy: () => via,
      collega: () async => collega(),
      passo: Duration.zero,
      apriCore: ({required magnet, proxy, required cartella}) async {
        aperti.add(proxy);
        return 'http://127.0.0.1:5/x/video/1';
      },
      statoCore: () async => stati.length > 1 ? stati.removeAt(0) : stati.first,
      fermaCore: () async => fermati++,
    );
  });

  test('senza VPN non si apre nulla, e lo si dice', () async {
    via = null;
    await expectLater(
      torrent.apri('magnet:?x'),
      throwsA('Per i torrent serve la VPN: collegala nelle Impostazioni.'),
    );
    expect(aperti, isEmpty);
  });

  test('se la VPN è accesa la collega da solo', () async {
    via = null;
    collega = () => via = '127.0.0.1:2';
    stati = [_s(pronto: true)];
    await torrent.apri('magnet:?x');
    expect(aperti, ['127.0.0.1:2']);
  });

  test('aspetta l’inizio del video dicendo a che punto è', () async {
    stati = [
      _s(),
      _s(trovato: true, utenti: 1, velocita: 1500000),
      _s(trovato: true, utenti: 3, pronto: true),
    ];
    final testi = <String>[];
    expect(
      await torrent.apri('magnet:?x', segui: testi.add),
      'http://127.0.0.1:5/x/video/1',
    );
    expect(testi, ['Cerco chi condivide il file…', '1 utente · 1,5 MB/s']);
  });

  test('un errore del motore si legge', () async {
    stati = [_s(errore: 'Non c’è spazio')];
    await expectLater(torrent.apri('magnet:?x'), throwsA('Non c’è spazio'));
  });

  test('chi torna indietro interrompe l’attesa', () async {
    stati = [_s()];
    var giri = 0;
    await expectLater(
      torrent.apri('magnet:?x', ancora: () => ++giri < 4),
      throwsA(isA<TorrentInterrotto>()),
    );
    await torrent.ferma();
    await torrent.ferma();
    expect(fermati, 1);
  });

  test('se la VPN cade ci si ferma subito, anche durante il video', () async {
    stati = [_s()];
    await expectLater(
      torrent.apri('magnet:?x', segui: (_) => via = null),
      throwsA(vpnCaduta),
    );
    via = '127.0.0.1:1';
    stati = [_s(pronto: true, utenti: 2, trovato: true)];
    await torrent.apri('magnet:?x');
    torrent.vpnCambiata();
    expect(fermati, 0);
    // Ricollegata su un'altra porta: non è più la stessa.
    via = '127.0.0.1:9';
    torrent.vpnCambiata();
    expect(fermati, 1);
    expect(await torrent.motivo(), vpnCaduta);
  });
}
