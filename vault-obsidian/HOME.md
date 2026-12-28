---
tipo: indice
tags: [graphify, home]
---

# 🏠 Ore Libere HF — Vault del progetto

Vault generato da graphify: grafo di **3914 nodi** e **6498 archi**.

## 📊 Grafo interattivo

![[graph.html]]

> Se il grafo non appare incorporato, aprilo con un click destro → *Open in default browser*, oppure usa il plugin community **Graphify Visualizer** (collega graph.json dentro Obsidian).

## 🧭 Indici

- [[Simboli centrali]] — hub architettonici (i nodi più connessi)
- [[Report del grafo]] — report generato da graphify (community, connessioni sorprendenti)
- Cartella `comunita/` — una nota per gruppo di simboli
- Cartella `codice/` — una nota per ogni file di codice, con wikilink ai file correlati
- Cartella `docs/` — copia dei documenti di progetto

## 📁 Aree del progetto (file di codice)

- `app/` — 69 file
- `core/` — 31 file
- `prototipi/` — 24 file
- `hermes/` — 5 file
- `.github/` — 2 file

## ❓ Come usare

1. Obsidian → *Open folder as vault* → seleziona questa cartella (`vault-obsidian`).
2. Parti da **HOME** e dalla vista grafo (Ctrl+G) per esplorare le relazioni.
3. Le note in `codice/` spiegano cosa contiene ogni file e a quali altri file è collegato.
4. Da terminale puoi interrogare il grafo: `graphify query "<domanda>"`, `graphify explain "<simbolo>"`, `graphify path "A" "B"`.