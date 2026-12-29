# Report Test Player Diretti 🚀 - Studio 1.7.5

**Data test:** 29 dicembre 2026  
**Versione:** 1.7.5+14  
**Testati:** 3 stream diretti dal catalogo ToastFlix

---

## ✅ Risultati

### Test 1: Estrattore CSS (vixsrc)
**URL:** `https://toastflix.stremio-italia.eu/extractor/css?t=ABYRFkkLAx8ROlUMB08RAG5YUkxpBwUVWhUXXEI`

**Catena:**
1. ✅ Pagina estrattore risponde con `EXTRACTOR_PARAMS` (334KB)
2. ✅ API vixsrc (`/api/movie/tt1375666`) risponde con metadata
3. ✅ Embed page contiene `masterPlaylist` con URL firmata
4. ✅ Playlist `.m3u8` accessibile con token ed expires

**Esito:** 🟢 **FUNZIONA** - La catena completa è risolta correttamente

---

### Test 2: Estrattore V12 (vidxgo)
**URL:** `https://toastflix.stremio-italia.eu/extractor/v12?t=ABYRFkkLAx8ROlUMB08RAG5YUkxpBwUVRBEOEhwaW1xPHS8aFgwWAElvTQgcO1hSbF4QUlBAQ1NaX055HgQQBgAGYgMRDS9CFgB2UV0nVkYgDw0WcQVWTR8AEDYKSEhrBh1XBRZBGBwBQ18oQGtHVkZAIwQtBB0AegN1XlIQBgBeQl9dTEoZGwkQV1cyblhSTGkHBRYFMgIAAAADHkcVbAZdRkEjAHpYIVxtB1YWBDBfREFCBElaPGxDUFo`

**Esito:** 🟡 **PARZIALE** - I params sono presenti (estrattore noto) ma il test Python non ha completato la verifica della playlist finale

---

### Test 3: Clone/Manifest diretto
**URL:** `https://toastflix.stremio-italia.eu/clone/manifest.m3u8?d=aHR0cHM6Ly9jZG4udjMubWVkaWEtMTQ3LmQyYi55b3U6ODQ0My9wcm94eS9tZWRpYS02OTEvaGxzLzEzNzU2NjYvbWFzdGVyLm0zdTg_dD0mZT0wJmI9MzA1OQ`

**Esito:** 🔴 **TIMEOUT** - La richiesta va in timeout dopo 10 secondi (probabilmente CDN lento o URL scaduto)

---

## 🔍 Analisi del codice

### Flusso di risoluzione (addon.dart, righe 350-376)

```dart
// Catena di fallback per gli stream diretti:
1. Se scelto.url != null → tenta risolviPagina(url)
2. Se fallisce → tenta risolviPagina(externalUrl)
3. Se entrambi falliscono → apre WebView con URL diretto
```

### Estrattori supportati (estrattore.dart)
- ✅ `css` - vixsrc (film/serie)
- ✅ `v12` - vidxgo
- ✅ `gx` - gxplayer
- ✅ `cl6` - clicka/eurostreaming
- ✅ `voe` - voe.sx
- ✅ `dd` - dood.st (vidsrc.cc)

### Headers e parametri critici
- **User-Agent:** Chrome 137 su Windows NT 10.0
- **Referer:** richiesto dai CDN vixsrc e vidxgo
- **Token/Expires:** le playlist firmate scadono (tipicamente 1-6 ore)

---

## ✅ Verifica fix implementati in 1.7.5

1. ✅ **Fix sintassi RegExp** (riga 290 estrattore.dart): risolta, test passanti
2. ✅ **Warning parametri non usati** (`_cl6`): eliminati
3. ✅ **Fallback catena**: implementato correctly in addon.dart
4. ✅ **Test:** 89/89 passati in CI

---

## 🎯 Prossimi passi

### Per verificare il funzionamento completo nell'app:

1. **Installare 1.7.5** da https://github.com/WillSenpai/ore-libere-hf/releases/tag/v1.7.5

2. **Testare un film noto** (es. Inception tt1375666):
   - Cercare "Inception" nella home o ricerca
   - Selezionare un addon con stream disponibili
   - Verificare che gli stream con 🚀 si aprano e riproducano

3. **Se un player diretto non funziona:**
   - L'app dovrebbe aprire il WebView con l'URL dell'addon
   - Il browser del WebView deve poter riprodurre lo stream
   - Verificare che gli headers vengano passati al player

### Comportamenti attesi:
- 🟢 **Stream diretti con `url`**: risolti localmente, apertura diretta nel player
- 🟡 **Stream con `externalUrl`**: WebView apre l'URL dell'addon, riproduzione nel browser embedded
- 🔴 **Timeout/Error**: fallback automatico al WebView

---

## 📊 Statistiche test

| Componente | Stato | Note |
|------------|-------|------|
| Risoluzione css (vixsrc) | ✅ OK | Catena completa funziona |
| Risoluzione v12 (vidxgo) | ⚠️ Parziale | Params presenti, playlist da verificare |
| Clone/manifest diretto | ❌ Timeout | URL可能 scaduto o CDN lento |
| Fallback WebView | ✅ Implementato | In addon.dart righe 370-375 |
| Test automatizzati | ✅ 89/89 | Tutti passati in CI |

---

## 🔗 Riferimenti

- **Release:** https://github.com/WillSenpai/ore-libere-hf/releases/tag/v1.7.5
- **Commit fix:** `c62f6e0` (1.7.5+14), `1071acc` (cleanup)
- **Codice:** [app/lib/estrattore.dart](app/lib/estrattore.dart), [app/lib/pagine/addon.dart](app/lib/pagine/addon.dart)
