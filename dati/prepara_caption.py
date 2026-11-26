"""Caption e mappa dei tempi per la voce MONTATA (senza pause né ripetizioni).

- Testo: dalla trascrizione della voce intera (trascrizione-c.json), con l'ortografia del copione v2 e le correzioni
  verificate a mano («quando hai», «una per una», «piene»).
- Tempi: dalla trascrizione della voce montata (voce-montata.json), che parte subito col parlato e quindi non ha lo
  slittamento di whisper sulle prime parole. Le parole delle ripetizioni tolte dal montaggio vengono scartate.
- mappa-tempi.json: per ogni parola abbinata [tempo vecchio, tempo nuovo] (tempi del video = voce + 1,5 s), usata da
  build.mjs per portare tutte le animazioni sulla voce montata.
Uscita: dati/caption.json, dati/caption.txt, dati/mappa-tempi.json
"""
import json, re, difflib, unicodedata
from pathlib import Path

H = Path(__file__).resolve().parent
OL = H.parent.parent / "ore-libere-v0"
OFF = 1.5          # tempi «vecchi»: registrazione intera + 1,5 s (ancore scritte in build.mjs)
NOFF = 0.0         # la voce montata parte al fotogramma 0: niente attesa prima del parlato (William, 25/11/2026)
norm = lambda w: re.sub(r"[^a-z0-9]", "", unicodedata.normalize("NFD", w.lower()).encode("ascii", "ignore").decode())


def leggi(path, off):
    raw = json.load(open(path, encoding="utf-8"))
    out = []
    for s in raw["transcription"]:
        t = s["text"].strip()
        if t and not t.startswith("[_") and norm(t):
            out.append({"text": t, "start": round(s["offsets"]["from"] / 1000 + off, 3),
                        "end": round(s["offsets"]["to"] / 1000 + off, 3), "punt": ""})
    return out


vecchie = leggi(OL / "audio/voce/trascrizione-c.json", OFF)
nuove = leggi(OL / "audio/voce/voce-montata.json", NOFF)

# 1) ortografia e punteggiatura dal copione, abbinando per posizione
copione = (OL / "copione-v2.md").read_text(encoding="utf-8").split("---")[1]
ctoks = re.findall(r"[\w']+[.,:?!]*", copione.replace("/", " "))
sm = difflib.SequenceMatcher(None, [norm(w["text"]) for w in vecchie], [norm(c) for c in ctoks], autojunk=False)
for b in sm.get_matching_blocks():
    for k in range(b.size):
        c = ctoks[b.b + k]
        vecchie[b.a + k]["text"] = re.sub(r"[.,:?!]+$", "", c)
        vecchie[b.a + k]["punt"] = re.findall(r"[.,:?!]*$", c)[0]
low = lambda i: vecchie[i]["text"].lower()
for i in range(1, len(vecchie)):                       # «quando hai la testa spenta»: whisper sente «è»
    if low(i) == "è" and low(i - 1) == "quando":
        vecchie[i]["text"] = "hai"
for i in range(len(vecchie) - 4):                      # «quante ore piena» -> «piene»
    if [low(i + k) for k in range(5)] == ["quante", "ore", "quante", "ore", "piena"]:
        vecchie[i + 4]["text"] = "piene"
        break
for i in range(len(vecchie) - 2):                      # «una per una»: whisper perde la seconda «una»
    if [low(i), low(i + 1), low(i + 2)] == ["una", "per", "probabilmente"]:
        e = vecchie[i + 1]["end"]
        vecchie.insert(i + 2, {"text": "una", "start": e, "end": round(e + 0.22, 3), "punt": ",", "inserita": True})
        break
assert not [w for w in vecchie if "�" in w["text"]]

# 2) via le parole delle ripetizioni tolte dal montaggio (tempi della voce intera)
RIP = [(r["da"] + OFF, r["a"] + OFF) for r in json.load(open(H / "edl.json", encoding="utf-8"))["report"]["ripetizioniTolte"]]
vecchie = [w for w in vecchie if not any(a <= w["start"] < b for a, b in RIP)]

# 3) tempi nuovi: abbinamento per posizione con la trascrizione della voce montata
sm = difflib.SequenceMatcher(None, [norm(w["text"]) for w in vecchie], [norm(w["text"]) for w in nuove], autojunk=False)
coppie = {}
for b in sm.get_matching_blocks():
    for k in range(b.size):
        coppie[b.a + k] = b.b + k
mono = []
for i, w in enumerate(vecchie):                        # la mappa deve crescere sempre
    if i in coppie and not w.get("inserita"):
        o, n = w["start"], nuove[coppie[i]]["start"]
        if not mono or (o > mono[-1][0] and n > mono[-1][1]):
            mono.append([o, n])


def converti(t):
    if t <= mono[0][0]:
        return mono[0][1] - (mono[0][0] - t)
    for (o0, n0), (o1, n1) in zip(mono, mono[1:]):
        if t <= o1:
            return n0 + (t - o0) * (n1 - n0) / (o1 - o0)
    return mono[-1][1] + (t - mono[-1][0])


words = []
for i, w in enumerate(vecchie):
    if i in coppie and not w.get("inserita"):
        n = nuove[coppie[i]]
        s0, e0 = n["start"], n["end"]
    else:
        s0, e0 = converti(w["start"]), converti(w["end"])
    words.append({"text": w["text"], "start": round(max(NOFF, s0), 3), "end": round(max(NOFF, e0, s0 + 0.08), 3), "punt": w["punt"]})

# 4) gruppi leggibili (regola di William, 26/11/2026): frasi intere fino a 2 righe, mai più corte di 1,1 s,
#    che compaiono un attimo PRIMA della voce (anticipo 0,12 s) e restano fino all'inizio del gruppo dopo.
FUNC = {"a", "e", "se", "di", "la", "il", "le", "che", "ne", "ti", "in", "con", "per", "da", "tra", "una",
        "non", "nei", "quel", "della", "ci", "te", "tu", "me", "vanno", "molte", "hai", "quante", "un", "lo", "i"}
KEY = {"168", "40", "56", "8", "25", "47", "sera", "notifica", "energia", "settimana", "pezzetti", "piene", "commenti", "meno"}
MAXC, MINDUR, ANTICIPO = 44, 0.9, 0.12
chars = lambda g: len(" ".join(w["text"] for w in g))
# frasi decise a mano (dati/frasi-caption.txt): tagli di senso, non a conteggio di parole
frasi = [r.split() for r in (H / "frasi-caption.txt").read_text(encoding="utf-8").splitlines() if r.strip() and not r.startswith("#")]
groups, i = [], 0
for f in frasi:
    g = words[i:i + len(f)]
    assert [norm(w["text"]) for w in g] == [norm(x) for x in f], (f, [w["text"] for w in g])
    groups.append(g); i += len(f)
assert i == len(words), f"parole non coperte dalle frasi: {[w['text'] for w in words[i:]]}"
merged = []
for g in groups:                                       # frasi troppo rapide: si uniscono alla precedente se ci stanno
    dur = lambda x: x[-1]["end"] - x[0]["start"]
    if merged and dur(g) < MINDUR and chars(merged[-1] + g) <= MAXC:
        merged[-1] = merged[-1] + g
    else:
        merged.append(g)
G = []
for k, g in enumerate(merged):
    G.append({"id": f"c{k}", "start": round(max(0.0, g[0]["start"] - ANTICIPO), 3), "end": round(g[-1]["end"] + 0.35, 3),
              "words": [{"t": w["text"].upper(), "k": w["text"].lower() in KEY} for w in g]})
for k in range(1, len(G)):                             # frase rapida: se prima c'è silenzio, compare in anticipo
    lp = len(" ".join(w["t"] for w in G[k - 1]["words"]))
    prima = min(merged[k - 1][-1]["end"] + 0.08, G[k - 1]["start"] + max(1.2, lp / 14))   # il gruppo prima ha tempo in più
    fine = G[k + 1]["start"] if k + 1 < len(G) else G[k]["end"]
    if fine - G[k]["start"] < 1.2 or len(" ".join(w["t"] for w in G[k]["words"])) / (fine - G[k]["start"]) > 20:
        G[k]["start"] = round(min(G[k]["start"], max(prima, merged[k][0]["start"] - 0.5, G[k]["start"] - 0.4)), 3)
for a_, b_ in zip(G, G[1:]):                           # nessun buco e nessuna sovrapposizione: cambio secco
    a_["end"] = b_["start"]
for g in G:
    assert g["end"] - g["start"] >= 0.6, g

json.dump({"words": words, "groups": G}, open(H / "caption.json", "w", encoding="utf-8"), ensure_ascii=False, indent=0)
json.dump(mono, open(H / "mappa-tempi.json", "w"), indent=0)
with open(H / "caption.txt", "w", encoding="utf-8") as f:
    for g in G:
        f.write(f'{g["start"]:6.2f}-{g["end"]:6.2f}  ' + " ".join(w["t"] for w in g["words"]) + "\n")
print(len(words), "parole", len(G), "gruppi", len(mono), "punti di mappa")
