CREATE TABLE servizi (
  nome             TEXT PRIMARY KEY CHECK (nome IN ('trakt', 'simkl')),
  client_id        TEXT NOT NULL,
  collegato        INTEGER NOT NULL DEFAULT 0,
  -- Date di modifica lette all'ultima sincronizzazione riuscita per intero.
  segnalibri       TEXT,
  sincronizzato_il INTEGER,
  errore           TEXT
) STRICT, WITHOUT ROWID;

-- Copia di ciò che c'è sul servizio: dal confronto si ricavano le modifiche.
-- `elemento` è l'id del servizio; per i film stagione ed episodio sono 0.
CREATE TABLE visti_remoti (
  servizio TEXT NOT NULL,
  elemento INTEGER NOT NULL,
  tipo     TEXT NOT NULL CHECK (tipo IN ('film', 'serie')),
  tmdb_id  INTEGER NOT NULL,
  stagione INTEGER NOT NULL,
  episodio INTEGER NOT NULL,
  visto_il TEXT,
  PRIMARY KEY (tipo, tmdb_id, stagione, episodio, servizio, elemento)
) STRICT, WITHOUT ROWID;

CREATE TABLE lista_remota (
  servizio TEXT NOT NULL,
  elemento INTEGER NOT NULL,
  tipo     TEXT NOT NULL CHECK (tipo IN ('film', 'serie')),
  tmdb_id  INTEGER NOT NULL,
  PRIMARY KEY (tipo, tmdb_id, servizio, elemento)
) STRICT, WITHOUT ROWID;

-- Modifiche locali da inviare: sopravvivono alla mancanza di rete.
CREATE TABLE coda (
  id         INTEGER PRIMARY KEY AUTOINCREMENT,
  servizio   TEXT NOT NULL,
  operazione TEXT NOT NULL,
  creata_il  INTEGER NOT NULL,
  tentativi  INTEGER NOT NULL DEFAULT 0
) STRICT;
