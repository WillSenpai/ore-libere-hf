"""Genera un vault Obsidian dal grafo graphify del progetto.

Output: vault-obsidian/
  HOME.md                  indice con link
  graph.html               grafo interattivo (copiato da graphify-out)
  Report del grafo.md      GRAPH_REPORT.md copiato
  codice/<path>.md         una nota per ogni file di codice, con wikilink
  comunita/Cxxx.md         una nota per community di simboli
  Simboli centrali.md      i nodi piu' connessi (hub architettonici)
  docs/<file>.md           copia dei documenti markdown del progetto
"""
import json, os, re, shutil, collections

ROOT = os.path.dirname(os.path.abspath(__file__))
G = json.load(open(os.path.join(ROOT, 'graphify-out', 'graph.json'), encoding='utf-8'))
VAULT = os.path.join(ROOT, 'vault-obsidian')

def sanitize(name):
    #Obsidian non ama questi nei nomi di nota
    for ch in ['*', '"', '<', '>', '|', '?', '#', ':']:
        name = name.replace(ch, '-')
    return name.strip()

def note_path(*parts):
    return os.path.join(VAULT, *parts)

def write(path, text):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, 'w', encoding='utf-8') as f:
        f.write(text)

# ---- aggregazione ----
nodes = {n['id']: n for n in G['nodes']}

# mappa basename -> path per risolvere i nodi con source_file vuoto
by_basename = collections.defaultdict(set)
for n in G['nodes']:
    sf = (n.get('source_file') or '').replace('\\', '/')
    if sf:
        by_basename[os.path.basename(sf)].add(sf)

def resolve_file(node):
    sf = (node.get('source_file') or '').replace('\\', '/')
    if sf:
        return sf
    lbl = node.get('label') or ''
    if lbl in by_basename and len(by_basename[lbl]) == 1:
        return next(iter(by_basename[lbl]))
    return ''
degree = collections.Counter()
file_adj = collections.Counter()   # (fileA, fileB) -> n edge
file_nodes = collections.defaultdict(list)
for nid, n in nodes.items():
    sf = resolve_file(n)
    if sf:
        file_nodes[sf].append(nid)

for l in G['links']:
    s, t = l['source'], l['target']
    degree[s] += 1
    degree[t] += 1
    fs = resolve_file(nodes[s]) if s in nodes else ''
    ft = resolve_file(nodes[t]) if t in nodes else ''
    if fs and ft and fs != ft:
        file_adj[(fs, ft)] += 1
        file_adj[(ft, fs)] += 1

# relation counters per file
file_rel = collections.defaultdict(collections.Counter)
for l in G['links']:
    fs = resolve_file(nodes[l['source']]) if l['source'] in nodes else ''
    ft = resolve_file(nodes[l['target']]) if l['target'] in nodes else ''
    if fs and ft:
        file_rel[fs][l.get('relation', '?')] += 1
        file_rel[ft][l.get('relation', '?')] += 1

# ---- note per file ----
for sf, nids in sorted(file_nodes.items()):
    if not sf: continue
    base = os.path.splitext(sf)[0]
    note = 'codice/' + sanitize(base) + '.md'
    ext = os.path.splitext(sf)[1].lstrip('.') or '?'
    # simboli principali per grado
    syms = sorted(nids, key=lambda i: -degree[i])
    rel = file_rel[sf].most_common(8)
    # file correlati
    adj = sorted(((b, c) for (a, b), c in file_adj.items() if a == sf and c), key=lambda x: -x[1])
    lines = [f'---',
             f'tipo: file-codice',
             f'linguaggio: {ext}',
             f'percorso: "{sf}"',
             f'nodi: {len(nids)}',
             f'tags: [codice, "area/{sf.split("/")[0]}"]',
             f'---', '',
             f'# {base}', '',
             f'> Nota generata da graphify da `{sf}`. Nodi nel grafo: **{len(nids)}**.', '',
             '## File correlati']
    if adj:
        for b, c in adj[:15]:
            lines.append(f'- [[codice/{sanitize(os.path.splitext(b)[0])}|{b}]] — {c} connessioni')
    else:
        lines.append('- (nessuna connessione diretta con altri file)')
    lines += ['', '## Relazioni', '']
    if rel:
        lines += [f'- `{r}` x{c}' for r, c in rel]
    else:
        lines.append('- (nessuna)')
    lines += ['', '## Simboli principali', '']
    top = syms[:12]
    for nid in top:
        n = nodes[nid]
        loc = n.get('source_location') or ''
        kind = 'simbolo' if n.get('_callable') else n.get('file_type', 'elemento')
        lines.append(f'- **{n["label"]}** (`{kind}`{", riga " + str(loc) if loc else ""}) — grado {degree[nid]}')
    if len(syms) > 12:
        lines.append(f'- ...e altri {len(syms)-12} simboli (vedi `graph.html`)')
    lines.append('')
    write(note_path(note), '\n'.join(lines))

# ---- note per community ----
coms = collections.defaultdict(list)
for nid, n in nodes.items():
    c = n.get('community')
    if c is not None:
        coms[str(c)].append(nid)
for cid, nids in sorted(coms.items(), key=lambda kv: int(kv[0])):
    if len(nids) < 3: continue
    name = nodes[nids[0]].get('community_name') or f'Comunità {cid}'
    files = sorted({(nodes[i].get('source_file') or '').replace('\\', '/') for i in nids if nodes[i].get('source_file')})
    top = sorted(nids, key=lambda i: -degree[i])[:10]
    lines = ['---', 'tipo: community', f'id: {cid}', 'tags: [community, graphify]', '---', '',
             f'# {name}', '', f'Simboli: **{len(nids)}**', '', '## File coinvolti', '']
    for f in files[:40]:
        lines.append(f'- [[codice/{sanitize(os.path.splitext(f)[0])}|{f}]]')
    if len(files) > 40: lines.append(f'- ...e altri {len(files)-40}')
    lines += ['', '## Simboli centrali', '']
    for nid in top:
        lines.append(f'- **{nodes[nid]["label"]}** — grado {degree[nid]}')
    lines.append('')
    write(note_path(f'comunita/C{int(cid):03d} - {sanitize(name)}.md'), '\n'.join(lines))

# ---- simboli centrali (god nodes) ----
gods = degree.most_common(25)
lines = ['---', 'tipo: indice', 'tags: [graphify, hub]', '---', '', '# Simboli più connessi', '',
         'Hub architettonici del progetto: più modifiche a questi toccano molte parti.', '']
for nid, d in gods:
    n = nodes[nid]
    sf = (n.get('source_file') or '').replace('\\', '/')
    link = f' — in [[codice/{sanitize(os.path.splitext(sf)[0])}|{sf}]]' if sf else ''
    lines.append(f'- **{n["label"]}** (grado {d}){link}')
lines.append('')
write(note_path('Simboli centrali.md'), '\n'.join(lines))

# ---- copie di graph.html e report ----
shutil.copy(os.path.join(ROOT, 'graphify-out', 'graph.html'), os.path.join(VAULT, 'graph.html'))
rep = os.path.join(ROOT, 'graphify-out', 'GRAPH_REPORT.md')
if os.path.exists(rep):
    shutil.copy(rep, os.path.join(VAULT, 'Report del grafo.md'))

# ---- copia docs ----
docs_dir = os.path.join(ROOT, 'docs')
ndocs = 0
for dirpath, _, files in os.walk(docs_dir):
    for fn in files:
        if fn.lower().endswith('.md'):
            src = os.path.join(dirpath, fn)
            relp = os.path.relpath(src, ROOT)
            shutil.copy(src, os.path.join(VAULT, 'docs', relp))
            ndocs += 1

# ---- HOME ----
areas = collections.Counter(sf.split('/')[0] for sf in file_nodes)
home = ['---', 'tipo: indice', 'tags: [graphify, home]', '---', '',
        '# 🏠 Ore Libere HF — Vault del progetto', '',
        'Vault generato da graphify: grafo di **{n} nodi** e **{e} archi**.'.format(n=len(nodes), e=len(G['links'])), '',
        '## 📊 Grafo interattivo', '',
        '![[graph.html]]', '',
        '> Se il grafo non appare incorporato, aprilo con un click destro → *Open in default browser*, oppure usa il plugin community **Graphify Visualizer** (collega graph.json dentro Obsidian).', '',
        '## 🧭 Indici', '',
        '- [[Simboli centrali]] — hub architettonici (i nodi più connessi)',
        '- [[Report del grafo]] — report generato da graphify (community, connessioni sorprendenti)',
        '- Cartella `comunita/` — una nota per gruppo di simboli',
        '- Cartella `codice/` — una nota per ogni file di codice, con wikilink ai file correlati',
        '- Cartella `docs/` — copia dei documenti di progetto', '',
        '## 📁 Aree del progetto (file di codice)', '']
for a, c in areas.most_common():
    home.append(f'- `{a}/` — {c} file')
home += ['', '## ❓ Come usare', '',
         '1. Obsidian → *Open folder as vault* → seleziona questa cartella (`vault-obsidian`).',
         '2. Parti da **HOME** e dalla vista grafo (Ctrl+G) per esplorare le relazioni.',
         '3. Le note in `codice/` spiegano cosa contiene ogni file e a quali altri file è collegato.',
         '4. Da terminale puoi interrogare il grafo: `graphify query "<domanda>"`, `graphify explain "<simbolo>"`, `graphify path "A" "B"`.']
write(note_path('HOME.md'), '\n'.join(home))

n_notes = sum(len(fs) for _, _, fs in os.walk(VAULT))
print(f'Vault creato: {VAULT}')
print(f'Note codice: {len(file_nodes)}, community: {sum(1 for v in coms.values() if len(v)>=3)}, docs copiate: {ndocs}, file totali nel vault: {n_notes}')
