CREATE TABLE liste_tv (
  id            INTEGER PRIMARY KEY,
  nome          TEXT NOT NULL,
  -- Indirizzo http(s) o percorso di un file M3U.
  origine       TEXT NOT NULL UNIQUE,
  -- Guida scelta dall'utente; altrimenti vale quella indicata dalla lista.
  guida         TEXT,
  guida_lista   TEXT,
  aggiornata_il INTEGER,
  guida_il      INTEGER,
  errore        TEXT
) STRICT;

CREATE TABLE canali (
  id          INTEGER PRIMARY KEY,
  lista_id    INTEGER NOT NULL REFERENCES liste_tv (id) ON DELETE CASCADE,
  -- Riconosce il canale quando la lista viene riletta.
  chiave      TEXT NOT NULL,
  posizione   INTEGER NOT NULL,
  nome        TEXT NOT NULL,
  nota        TEXT NOT NULL,
  -- Separati da punto e virgola.
  gruppi      TEXT NOT NULL,
  logo        TEXT,
  guida_id    TEXT,
  indirizzo   TEXT NOT NULL,
  agente      TEXT,
  provenienza TEXT,
  preferito   INTEGER NOT NULL DEFAULT 0,
  UNIQUE (lista_id, chiave)
) STRICT;

CREATE TABLE programmi (
  canale_id   INTEGER NOT NULL REFERENCES canali (id) ON DELETE CASCADE,
  inizio      INTEGER NOT NULL,
  fine        INTEGER NOT NULL,
  titolo      TEXT NOT NULL,
  descrizione TEXT NOT NULL,
  PRIMARY KEY (canale_id, inizio)
) STRICT, WITHOUT ROWID;
