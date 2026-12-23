-- Scelte dell'utente sui canali: la rilettura della lista non le tocca.
ALTER TABLE canali ADD COLUMN gruppi_utente TEXT;
ALTER TABLE canali ADD COLUMN nascosto INTEGER NOT NULL DEFAULT 0;
