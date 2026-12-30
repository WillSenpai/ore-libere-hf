import 'src/rust/stremio.dart';

/// Come mpv disegna il video.
enum Motore {
  /// In una texture di Flutter: compatibile ovunque.
  texture,

  /// In una finestra nativa sotto a Flutter: necessario per l'HDR.
  nativo,
}

/// Argomenti da riga di comando: servono ad aprire un file e alle prove.
class Opzioni {
  const Opzioni({
    this.motore,
    this.sorgente,
    this.rapporto,
    this.dopo = const Duration(seconds: 8),
    this.mpv = const {},
    this.intestazioni,
    this.alternative = const [],
  });

  /// Assente se decide l'impostazione dell'utente.
  final Motore? motore;
  final String? sorgente;

  /// Intestazioni che accompagnano la richiesta di [sorgente]; null per i
  /// file locali e gli stream che non le pretendono.
  final Map<String, String>? intestazioni;

  /// Stream alternativi da offrire se [sorgente] non parte.
  final List<SorgenteStream> alternative;

  /// Se presente, scrive qui le metriche dopo [dopo].
  final String? rapporto;
  final Duration dopo;

  /// Opzioni mpv aggiuntive: `--mpv=chiave=valore`, ripetibile.
  final Map<String, String> mpv;

  static Opzioni leggi(List<String> argomenti) {
    Motore? motore;
    String? sorgente;
    String? rapporto;
    var dopo = const Duration(seconds: 8);
    final mpv = <String, String>{};
    for (final a in argomenti) {
      if (a.startsWith('--motore=')) {
        final nome = a.substring('--motore='.length);
        motore = Motore.values.firstWhere(
          (m) => m.name == nome,
          orElse: () => throw FormatException('Motore sconosciuto', nome),
        );
      } else if (a.startsWith('--rapporto=')) {
        rapporto = a.substring('--rapporto='.length);
      } else if (a.startsWith('--dopo=')) {
        dopo = Duration(seconds: int.parse(a.substring('--dopo='.length)));
      } else if (a.startsWith('--mpv=')) {
        final coppia = a.substring('--mpv='.length);
        final i = coppia.indexOf('=');
        if (i <= 0) throw FormatException('Atteso --mpv=chiave=valore', a);
        mpv[coppia.substring(0, i)] = coppia.substring(i + 1);
      } else if (!a.startsWith('--')) {
        sorgente = a;
      }
    }
    return Opzioni(
      motore: motore,
      sorgente: sorgente,
      rapporto: rapporto,
      dopo: dopo,
      mpv: mpv,
    );
  }
}

String formattaTempo(Duration d) {
  String due(int n) => n.toString().padLeft(2, '0');
  final minuti = due(d.inMinutes % 60);
  final secondi = due(d.inSeconds % 60);
  return d.inHours > 0 ? '${d.inHours}:$minuti:$secondi' : '$minuti:$secondi';
}
