import 'package:fake_async/fake_async.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studio/anteprima.dart';
import 'package:studio/src/rust/tv.dart';

class FonteFinta implements FonteAnteprima {
  final fatti = <String>[];
  late ValueChanged<bool> esito;

  @override
  Future<void> apri(
    Canale canale, {
    String? proxy,
    required bool grande,
    required ValueChanged<bool> esito,
  }) async {
    fatti.add('apri ${canale.id}${proxy == null ? '' : ' via $proxy'}');
    this.esito = esito;
  }

  @override
  Future<void> ferma() async => fatti.add('ferma');
  @override
  Future<void> chiudi() async => fatti.add('chiudi');
  @override
  Widget video() => const SizedBox.shrink();
}

Canale canale(int id) => Canale(
  id: id,
  nome: 'Canale $id',
  nota: '',
  gruppi: const [],
  indirizzo: 'https://v.it/$id',
  preferito: false,
  manuale: false,
);

void main() {
  late FonteFinta fonte;
  late List<int> riusciti;
  late bool attiva;
  late ({bool vpn, String? proxy}) via;

  void prova(
    String nome,
    void Function(FakeAsync tempo, Anteprima anteprima) corpo,
  ) => test(nome, () {
    fonte = FonteFinta();
    riusciti = [];
    attiva = true;
    via = (vpn: false, proxy: null);
    fakeAsync((tempo) {
      final anteprima = Anteprima(
        attiva: () => attiva,
        via: (_) => via,
        riuscito: (c, {required vpn}) => riusciti.add(c.id),
        crea: () => fonte,
      );
      corpo(tempo, anteprima);
      anteprima.dispose();
      tempo.flushMicrotasks();
      expect(tempo.pendingTimers, isEmpty);
    });
  });

  const a = 'posto a', b = 'posto b', motivo = 'player';

  prova('chi passa oltre non si collega', (tempo, anteprima) {
    for (var i = 0; i < 10; i++) {
      anteprima.mostra('posto $i', canale(i));
      tempo.elapse(const Duration(milliseconds: 100));
    }
    tempo.elapse(Anteprima.sosta);
    expect(fonte.fatti, ['apri 9']);
  });

  prova('un solo video per volta, nel suo riquadro', (tempo, anteprima) {
    anteprima.mostra(a, canale(1));
    tempo.elapse(Anteprima.sosta);
    expect(anteprima.fase(a), FaseAnteprima.avvio);
    fonte.esito(true);
    expect(anteprima.fase(a), FaseAnteprima.video);
    expect(riusciti, [1]);
    // Lo stesso canale, in un'altra riga.
    anteprima.mostra(b, canale(1));
    // Il riquadro di prima se ne accorge dopo.
    anteprima.lascia(a);
    tempo.elapse(Anteprima.sosta);
    expect(anteprima.fase(a), FaseAnteprima.ferma);
    expect(anteprima.fase(b), FaseAnteprima.avvio);
    expect(fonte.fatti, ['apri 1', 'ferma', 'apri 1']);
  });

  prova('un avvio superato non copre quello nuovo', (tempo, anteprima) {
    anteprima.mostra(a, canale(1));
    tempo.elapse(Anteprima.sosta);
    final vecchio = fonte.esito;
    anteprima.mostra(b, canale(2));
    tempo.elapse(Anteprima.sosta);
    vecchio(true);
    expect(anteprima.fase(b), FaseAnteprima.avvio);
    expect(riusciti, isEmpty);
  });

  prova('se tarda rinuncia senza segnarlo', (tempo, anteprima) {
    anteprima.mostra(a, canale(1));
    tempo.elapse(Anteprima.sosta + Anteprima.pazienza);
    expect(anteprima.fase(a), FaseAnteprima.assente);
    expect(fonte.fatti, ['apri 1', 'ferma']);
    expect(riusciti, isEmpty);
  });

  prova('con la VPN scollegata non si collega', (tempo, anteprima) {
    via = (vpn: true, proxy: null);
    anteprima.mostra(a, canale(1));
    tempo.elapse(Anteprima.sosta);
    expect(anteprima.fase(a), FaseAnteprima.assente);
    expect(fonte.fatti, isEmpty);
    via = (vpn: true, proxy: '127.0.0.1:9');
    anteprima.mostra(b, canale(1));
    tempo.elapse(Anteprima.sosta);
    expect(fonte.fatti, ['apri 1 via 127.0.0.1:9']);
  });

  prova('si ferma per il player e poi riprende', (tempo, anteprima) {
    anteprima.mostra(a, canale(1));
    tempo.elapse(Anteprima.sosta);
    fonte.esito(true);
    var libero = false;
    anteprima.sospendi(motivo).then((_) {
      libero = true;
      expect(fonte.fatti.last, 'ferma');
    });
    tempo.flushMicrotasks();
    expect(libero, isTrue);
    tempo.elapse(const Duration(seconds: 5));
    expect(fonte.fatti, ['apri 1', 'ferma']);
    anteprima.riprendi(motivo);
    tempo.elapse(Anteprima.sosta);
    expect(fonte.fatti.last, 'apri 1');
  });

  prova('spenta non si collega', (tempo, anteprima) {
    attiva = false;
    anteprima.mostra(a, canale(1));
    tempo.elapse(const Duration(seconds: 5));
    expect(fonte.fatti, isEmpty);
  });

  prova('riusa sempre lo stesso player', (tempo, anteprima) {
    for (var i = 0; i < 3; i++) {
      anteprima.mostra(a, canale(i));
      tempo.elapse(Anteprima.sosta);
      anteprima.lascia(a);
      tempo.elapse(const Duration(minutes: 5));
    }
    expect(fonte.fatti, isNot(contains('chiudi')));
    anteprima.chiudi();
    tempo.flushMicrotasks();
    expect(fonte.fatti.last, 'chiudi');
  });
}
