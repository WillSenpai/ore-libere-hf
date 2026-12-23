CREATE TABLE cartelle (
  id       INTEGER PRIMARY KEY,
  percorso TEXT NOT NULL UNIQUE
) STRICT;

-- tmdb_id non punta a `titoli`: i metadati scadono, l'abbinamento resta.
CREATE TABLE video (
  id            INTEGER PRIMARY KEY,
  cartella_id   INTEGER NOT NULL REFERENCES cartelle (id) ON DELETE CASCADE,
  percorso      TEXT NOT NULL UNIQUE,
  -- 0 se il file non si trova più: si conserva il punto di visione.
  presente      INTEGER NOT NULL DEFAULT 1,
  nome          TEXT NOT NULL,
  anno          INTEGER,
  stagione      INTEGER,
  episodio      INTEGER,
  episodio_fine INTEGER,
  tipo          TEXT NOT NULL CHECK (tipo IN ('film', 'serie')),
  tmdb_id       INTEGER,
  cercato_il    INTEGER,
  posizione_ms  INTEGER NOT NULL DEFAULT 0,
  durata_ms     INTEGER NOT NULL DEFAULT 0,
  visto         INTEGER NOT NULL DEFAULT 0,
  guardato_il   INTEGER
) STRICT;
CREATE INDEX video_titolo ON video (tipo, tmdb_id);
CREATE INDEX video_cartella ON video (cartella_id);
CREATE INDEX video_guardato ON video (guardato_il) WHERE guardato_il IS NOT NULL;

CREATE TABLE stagioni (
  tmdb_id       INTEGER NOT NULL,
  numero        INTEGER NOT NULL,
  dettagli      BLOB NOT NULL,
  aggiornata_il INTEGER NOT NULL,
  PRIMARY KEY (tmdb_id, numero)
) STRICT, WITHOUT ROWID;

CREATE TABLE lista (
  tipo        TEXT NOT NULL CHECK (tipo IN ('film', 'serie')),
  tmdb_id     INTEGER NOT NULL,
  aggiunto_il INTEGER NOT NULL,
  PRIMARY KEY (tipo, tmdb_id)
) STRICT, WITHOUT ROWID;
