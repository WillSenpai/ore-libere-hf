import 'package:flutter_test/flutter_test.dart';
import 'package:studio_comune/vpn.dart';

// Chiavi finte: non aprono nulla.
const _chiave = 'UPlHCbfwK2ouqiA48Lq9gkzVb3XYVhncDw7+r0e+nEE=';

ConfigurazioneVpn _conf({String dns = '', String server = '192.0.2.1:51820'}) =>
    ConfigurazioneVpn('''
[Interface]
PrivateKey = $_chiave
Address = 10.9.0.2/32
$dns
[Peer]
PublicKey = $_chiave
Endpoint = $server
''');

void main() {
  test('il SOCKS5 c’è solo se richiesto', () {
    expect(_conf().perIlClient(1), isNot(contains('Socks5')));
    expect(
      _conf().perIlClient(1, portaSocks: 2),
      contains('[Socks5]\nBindAddress = 127.0.0.1:2\n'),
    );
  });

  test('riconosce se manca il DNS', () {
    expect(_conf().conDns, isFalse);
    expect(_conf(dns: 'DNS = casa.lan').conDns, isFalse);
    expect(_conf(dns: 'DNS = 10.9.0.1, casa.lan').conDns, isTrue);
  });

  test('cerca il nome del server e lascia stare gli indirizzi', () async {
    Future<String> dopo(String server) async {
      final c = _conf(server: server);
      await c.risolviServer();
      return RegExp(r'Endpoint = (.*)').firstMatch(c.perIlClient(1))![1]!;
    }

    expect(await dopo('localhost:51820'), '127.0.0.1:51820');
    expect(await dopo('192.0.2.1:51820'), '192.0.2.1:51820');
    expect(await dopo('[2001:db8::1]:51820'), '[2001:db8::1]:51820');
    await expectLater(dopo('non-esiste.invalid:1'), throwsA(isA<String>()));
    await expectLater(dopo('senzaporta'), throwsA(isA<String>()));
  });
}
