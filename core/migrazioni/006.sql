-- Attività su film ed episodi, da file o da stream. Nessun riferimento a
-- `titoli` o `video`: quelle righe si cancellano, l'attività no.
CREATE TABLE visioni (
  id           INTEGER PRIMARY KEY,
  tipo         TEXT NOT NULL CHECK (tipo IN ('film', 'serie')),
  -- Manca finché non si riconosce un titolo aperto solo da un addon.
  tmdb_id      INTEGER,
  -- Id del titolo per gli addon, di solito quello IMDb.
  addon_id     TEXT,
  -- Id con cui si chiedono gli stream: per le serie indica l'episodio.
  episodio_id  TEXT,
  -- Zero per i film.
  stagione     INTEGER NOT NULL DEFAULT 0,
  episodio     INTEGER NOT NULL DEFAULT 0,
  -- Da mostrare quando i metadati di TMDB non ci sono.
  titolo       TEXT NOT NULL,
  immagine     TEXT,
  posizione_ms INTEGER NOT NULL DEFAULT 0,
  durata_ms    INTEGER NOT NULL DEFAULT 0,
  visto        INTEGER NOT NULL DEFAULT 0,
  visto_il     INTEGER,
  guardato_il  INTEGER,
  nascosta_il  INTEGER,
  -- Da dove si è guardato l'ultima volta.
  origine      TEXT CHECK (origine IN ('file', 'stream')),
  CHECK (tmdb_id IS NOT NULL OR addon_id IS NOT NULL)
) STRICT;
CREATE UNIQUE INDEX visioni_tmdb ON visioni (tipo, tmdb_id, stagione, episodio)
  WHERE tmdb_id IS NOT NULL;
CREATE INDEX visioni_addon ON visioni (addon_id) WHERE addon_id IS NOT NULL;

-- Una riga per ogni riproduzione: date, rivisioni e tempo guardato davvero.
CREATE TABLE sessioni (
  id          INTEGER PRIMARY KEY AUTOINCREMENT,
  visione_id  INTEGER NOT NULL REFERENCES visioni (id) ON DELETE CASCADE,
  origine     TEXT NOT NULL CHECK (origine IN ('file', 'stream')),
  iniziata_il INTEGER NOT NULL,
  finita_il   INTEGER NOT NULL,
  guardati_ms INTEGER NOT NULL DEFAULT 0,
  completata  INTEGER NOT NULL DEFAULT 0
) STRICT;
CREATE INDEX sessioni_visione ON sessioni (visione_id);
