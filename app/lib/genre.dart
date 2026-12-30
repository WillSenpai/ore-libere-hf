/// I generi degli addon, ricondotti a un solo nome italiano.
///
/// Ogni addon scrive i generi a modo suo ("Sci-Fi", "Science Fiction",
/// "Fantascienza") e alcune etichette ne valgono due ("Action & Adventure"):
/// per questo un'etichetta diventa un insieme di generi, non uno solo.
const _generi = <String, Set<String>>{
  'action': {'Azione'},
  'azione': {'Azione'},
  'adventure': {'Avventura'},
  'avventura': {'Avventura'},
  'action & adventure': {'Azione', 'Avventura'},
  'animation': {'Animazione'},
  'animazione': {'Animazione'},
  'biography': {'Biografia'},
  'biografia': {'Biografia'},
  'biografico': {'Biografia'},
  'comedy': {'Commedia'},
  'commedia': {'Commedia'},
  'crime': {'Crimine'},
  'crimine': {'Crimine'},
  'documentary': {'Documentario'},
  'documentario': {'Documentario'},
  'drama': {'Dramma'},
  'dramma': {'Dramma'},
  'drammatico': {'Dramma'},
  'family': {'Famiglia'},
  'famiglia': {'Famiglia'},
  'sci fi': {'Fantascienza'},
  'scifi': {'Fantascienza'},
  'science fiction': {'Fantascienza'},
  'fantascienza': {'Fantascienza'},
  'fantasy': {'Fantasy'},
  'sci fi & fantasy': {'Fantascienza', 'Fantasy'},
  'history': {'Storia'},
  'storia': {'Storia'},
  'storico': {'Storia'},
  'horror': {'Horror'},
  'music': {'Musica'},
  'musica': {'Musica'},
  'musical': {'Musical'},
  'mystery': {'Mistero'},
  'mistery': {'Mistero'},
  'mistero': {'Mistero'},
  'romance': {'Romantico'},
  'romantico': {'Romantico'},
  'sentimentale': {'Romantico'},
  'short': {'Corto'},
  'corto': {'Corto'},
  'cortometraggio': {'Corto'},
  'sport': {'Sport'},
  'thriller': {'Thriller'},
  'tv movie': {'Film TV'},
  'film tv': {'Film TV'},
  'televisione film': {'Film TV'},
  'war': {'Guerra'},
  'guerra': {'Guerra'},
  'politics': {'Politica'},
  'politica': {'Politica'},
  'war & politics': {'Guerra', 'Politica'},
  'western': {'Western'},
  'kids': {'Bambini'},
  'bambini': {'Bambini'},
  'news': {'Notizie'},
  'notizie': {'Notizie'},
  'reality': {'Reality'},
  'reality tv': {'Reality'},
  'talk': {'Talk show'},
  'talk show': {'Talk show'},
  'game show': {'Game show'},
  'soap': {'Soap'},
};

final _separatori = RegExp(r'[\s_-]+');

/// Le etichette sono poche e si ripetono su migliaia di titoli.
final _giaVisti = <String, Set<String>>{};

/// I generi, in italiano, che un'etichetta di un addon rappresenta. Una
/// sconosciuta resta com'è, con l'iniziale maiuscola; una vuota non vale nulla.
Set<String> generiCanonici(String etichetta) =>
    _giaVisti[etichetta] ??= _canonici(etichetta);

Set<String> _canonici(String etichetta) {
  final pulita = etichetta.trim();
  if (pulita.isEmpty) return const {};
  return _generi[pulita.toLowerCase().replaceAll(_separatori, ' ')] ??
      {pulita[0].toUpperCase() + pulita.substring(1)};
}
