CREATE TABLE titoli (
  id               INTEGER PRIMARY KEY,
  tipo             TEXT NOT NULL CHECK (tipo IN ('film', 'serie')),
  tmdb_id          INTEGER NOT NULL,
  titolo           TEXT NOT NULL,
  titolo_originale TEXT NOT NULL,
  anno             INTEGER,
  trama            TEXT NOT NULL,
  poster           TEXT,
  sfondo           TEXT,
  voto             REAL NOT NULL,
  popolarita       REAL NOT NULL,
  aggiornato_il    INTEGER NOT NULL,
  -- Risposta completa di TMDB in JSONB, solo per i titoli aperti.
  dettagli         BLOB,
  dettagli_il      INTEGER,
  imdb_id          TEXT GENERATED ALWAYS AS (json_extract(dettagli, '$.external_ids.imdb_id')) VIRTUAL,
  UNIQUE (tipo, tmdb_id)
) STRICT;

CREATE INDEX titoli_imdb ON titoli (imdb_id) WHERE imdb_id IS NOT NULL;
CREATE INDEX titoli_eta ON titoli (aggiornato_il);

CREATE VIRTUAL TABLE titoli_fts USING fts5 (
  titolo, titolo_originale,
  content = 'titoli', content_rowid = 'id',
  tokenize = 'trigram remove_diacritics 1'
);
CREATE TRIGGER titoli_ai AFTER INSERT ON titoli BEGIN
  INSERT INTO titoli_fts (rowid, titolo, titolo_originale)
  VALUES (new.id, new.titolo, new.titolo_originale);
END;
CREATE TRIGGER titoli_ad AFTER DELETE ON titoli BEGIN
  INSERT INTO titoli_fts (titoli_fts, rowid, titolo, titolo_originale)
  VALUES ('delete', old.id, old.titolo, old.titolo_originale);
END;
CREATE TRIGGER titoli_au AFTER UPDATE OF titolo, titolo_originale ON titoli BEGIN
  INSERT INTO titoli_fts (titoli_fts, rowid, titolo, titolo_originale)
  VALUES ('delete', old.id, old.titolo, old.titolo_originale);
  INSERT INTO titoli_fts (rowid, titolo, titolo_originale)
  VALUES (new.id, new.titolo, new.titolo_originale);
END;

CREATE TABLE righe_home (
  id            INTEGER PRIMARY KEY,
  posizione     INTEGER NOT NULL,
  nome          TEXT NOT NULL,
  sorgente      TEXT NOT NULL CHECK (json_valid(sorgente)),
  ttl_secondi   INTEGER NOT NULL,
  aggiornata_il INTEGER
) STRICT;

CREATE TABLE righe_titoli (
  riga_id   INTEGER NOT NULL REFERENCES righe_home (id) ON DELETE CASCADE,
  posizione INTEGER NOT NULL,
  titolo_id INTEGER NOT NULL REFERENCES titoli (id) ON DELETE CASCADE,
  PRIMARY KEY (riga_id, posizione)
) STRICT, WITHOUT ROWID;
CREATE INDEX righe_titoli_titolo ON righe_titoli (titolo_id);

CREATE TABLE impostazioni (
  chiave TEXT PRIMARY KEY,
  valore TEXT NOT NULL
) STRICT, WITHOUT ROWID;
