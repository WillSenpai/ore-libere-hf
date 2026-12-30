
        "use strict";

        // --- SECURITY / ANTI-DEVTOOLS / ANTI-DOWNLOAD ---
        (function() {
            if (window.TEST_MODE) return;

            document.addEventListener("contextmenu", e => e.preventDefault());
            document.addEventListener("copy", e => e.preventDefault());
            const style = document.createElement("style");
            style.innerHTML = "* { user-select: none !important; -webkit-user-select: none !important; -moz-user-select: none !important; -ms-user-select: none !important; }";
            document.head.appendChild(style);

            document.addEventListener("keydown", function(e) {
                if (e.key === "F12" || e.keyCode === 123) e.preventDefault();
                if ((e.ctrlKey || e.metaKey) && e.shiftKey && (e.key === "I" || e.key === "i" || e.keyCode === 73)) e.preventDefault();
                if ((e.ctrlKey || e.metaKey) && e.shiftKey && (e.key === "J" || e.key === "j" || e.keyCode === 74)) e.preventDefault();
                if ((e.ctrlKey || e.metaKey) && e.shiftKey && (e.key === "C" || e.key === "c" || e.keyCode === 67)) e.preventDefault();
                if ((e.ctrlKey || e.metaKey) && (e.key === "U" || e.key === "u" || e.keyCode === 85)) e.preventDefault();
                if ((e.ctrlKey || e.metaKey) && (e.key === "S" || e.key === "s" || e.keyCode === 83)) e.preventDefault();
            });

            console.log = function() {};
            console.error = function() {};
            console.warn = function() {};
            console.info = function() {};
        })();

        const PROXY_URL = "http://127.0.0.1:11470";
        const HOST_URL = window.location.origin;
        let stremioProxyOk = false;

        const HEADERS = {
            "User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/146.0.0.0 Safari/537.36",
            "Accept": "*/*",
            "Accept-Language": "it-IT,it;q=0.9,en-US;q=0.8,en;q=0.7",
            "Accept-Encoding": "identity"
        };

        const MD_HOSTS = [
            "mxdrop.top", "mixdrop.top",
            "miixdrop.net", "m1xdrop.net", "mxdrop.net",
            "mixdrop.ag", "mixdrop.co", "mixdrop.sb", "mixdrop.is",
            "mixdrop.club", "mixdrop.to", "mixdrop.vip",
            "m1xdrop.bz", "mixdrop.ch", "mixdrop.ps"
        ];

        const SHG_HOSTS = ["vibuxer.com", "dhcplay.com", "streamhg.com", "sthg.cc", "hgplay.com"];

        // Force identity encoding so the Stremio local proxy on Android TV doesn't
        // hand us gzipped bytes that the WebView fails to decompress.
        const MD_HEADERS = {
            ...HEADERS,
            "Accept-Encoding": "identity",
            "Accept": "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8",
            "Cache-Control": "no-cache",
            "Pragma": "no-cache"
        };

        const VIXSRC_HEADERS = {
            ...HEADERS,
            "Referer": "https://vixsrc.to/",
            "Origin": "https://vixsrc.to"
        };

        function _normalizeMdHost(h) {
            if (!h) return null;
            h = h.replace(/^https?:\/\//i, "").replace(/\/$/, "").trim();
            return h && /^[a-z0-9.-]+$/i.test(h) ? h : null;
        }

        function _mdHostCandidates(preferred) {
            const out = [];
            const seen = new Set();
            const push = (h) => {
                const n = _normalizeMdHost(h);
                if (n && !seen.has(n.toLowerCase())) { seen.add(n.toLowerCase()); out.push(n); }
            };
            push(preferred);
            for (const h of MD_HOSTS) push(h);
            return out;
        }

        function _hostCandidates(preferred, fallbackHosts) {
            const out = [];
            const seen = new Set();
            const push = (h) => {
                const n = _normalizeMdHost(h);
                if (n && !seen.has(n.toLowerCase())) { seen.add(n.toLowerCase()); out.push(n); }
            };
            push(preferred);
            for (const h of fallbackHosts) push(h);
            return out;
        }

        const TEST_MODE = window.TEST_MODE !== undefined ? window.TEST_MODE : true;

        const outputEl = document.getElementById("output");
        function dualStatus(message, detail) {
            if (TEST_MODE || getProvider() !== "dual") return;
            const title = document.getElementById("dual-loading-title");
            const copy = document.getElementById("dual-loading-copy");
            if (title) title.textContent = message;
            if (copy && detail) copy.textContent = detail;
        }

        function dualErrorMessage(error) {
            const code = error && error.dualCode;
            const messages = {
                NO_VIDEO: "Video FHD/4K non disponibile per questo titolo.",
                NO_ITA: "⚠️ Traccia audio italiana non disponibile su Vixsrc per questo titolo/episodio.\n\n💡 Suggerimento: scegli uno degli altri stream italiani nella lista (es. 🎯 FastVideo / EuroStreaming).",
                NO_REFERENCE_AUDIO: "Traccia audio italiana necessaria al calcolo non disponibile.",
                AUDIO_SERVICE: "Servizio audio temporaneamente non raggiungibile. Riprova.",
                SYNC_BUSY: "Troppe analisi contemporanee. Riprova tra poco.",
                SYNC_NETWORK: "Campioni audio/video temporaneamente non raggiungibili. Riprova.",
                SYNC_TIMEOUT: "Calcolo non completato entro 55 secondi. Riprova.",
                EDITIONS_DIFFERENT: "Edizioni audio e video differenti: sincronizzazione affidabile impossibile.",
                VIDEO_EDGE: "Server video temporaneamente non disponibile. Riprova.",
                CDN_UNREACHABLE: "CDN Vidfast non raggiungibile dopo i tentativi disponibili.",
                QUALITY_UNAVAILABLE: "Qualità Vidfast richiesta non disponibile sui server candidati.",
                PLAYER_PROXY: "Proxy locale Stremio non raggiungibile. Apri Stremio e riprova.",
                AUTH: "Accesso FHD/4K non valido. Riconfigura l’addon.",
            };
            return messages[code] || "Errore imprevisto durante la preparazione FHD/4K. Riprova.";
        }

        function log(msg) {
            console.log(msg);
            if (TEST_MODE && outputEl) {
                outputEl.textContent += msg + "\n";
            }
        }

        function redactUrls(text) {
            if (typeof text !== "string") return text;
            return text.replace(/https?:\/\/[^\s"'<>;]+/gi, (url) => {
                try {
                    const parsed = new URL(url);
                    const host = parsed.hostname;
                    const maskedHost = host.replace(/([^.]{1,3})([^.]+)/g, (match, p1, p2) => p1 + "*".repeat(Math.min(5, p2.length)));
                    return `${parsed.protocol}//${maskedHost}${parsed.pathname !== "/" ? "/****" : ""}`;
                } catch (_) {
                    return "http://****";
                }
            }).replace(/\b[a-z0-9-]+\.[a-z]{2,6}\b/gi, (domain) => {
                return domain.replace(/([^.]{1,3})([^.]+)/g, (match, p1, p2) => p1 + "*".repeat(Math.min(5, p2.length)));
            });
        }

        // ---------------------------------------------------------------
        // URL utils
        // ---------------------------------------------------------------
        function getProvider() {
            const parts = window.location.pathname.split("/").filter(Boolean);
            return parts[parts.length - 1] || "";
        }

        function getParams() {
            const p = {};
            if (window.EXTRACTOR_PARAMS && typeof window.EXTRACTOR_PARAMS === "object") {
                Object.assign(p, window.EXTRACTOR_PARAMS);
            }
            for (const [k, v] of new URLSearchParams(window.location.search).entries()) {
                p[k] = v;
            }
            return p;
        }

        // ---------------------------------------------------------------
        // link_builder.js (port of extractors/link_builder.py)
        // ---------------------------------------------------------------
        function buildProxyUrl(hostUrl, path, headers = {}, method = "GET") {
            const hostPart = encodeURIComponent(`d=${hostUrl}`).replace(/\//g, "%2F");

            let headersStr = "";
            for (const [k, v] of Object.entries(headers)) {
                headersStr += `&h=${k}:${v}`;
            }
            if (headersStr) {
                headersStr = encodeURIComponent(headersStr).replace(/\//g, "%2F");
            }

            const allowedOrigin = encodeURIComponent(HOST_URL).replace(/\//g, "%2F");
            const corsHeaders = `%26r%3DAccess-Control-Allow-Origin%3A${allowedOrigin}%26r%3DAccess-Control-Allow-Credentials%3Atrue%26r%3DAccess-Control-Allow-Methods%3AGET%2CPOST%2COPTIONS%26r%3DAccess-Control-Allow-Headers%3A*%26r%3DAccess-Control-Allow-Private-Network%3Atrue`;
            const responseHeader = method === "GET"
                ? `%26r%3DTransfer-Encoding%3Achunked${corsHeaders}`
                : corsHeaders;

            // IMPORTANTE: d=hostUrl DEVE essere codificato, ma NON il "?" o il "&" del query-param d,
            // altrimenti lo Stremio local proxy (scritto in Node/Express) non matcha la signature /proxy/:args,
            // si confonde e lancia 500 Internal Server Error ad ogni singola richiesta!
            const encodedHostUrl = encodeURIComponent(hostUrl).replace(/\//g, "%2F");
            const formattedArgs = `d=${encodedHostUrl}${headersStr}${responseHeader}`;

            return `${PROXY_URL}/proxy/${formattedArgs}${path}`;
        }

        // zlib level=0 (stored blocks) — matches Python zlib.compress(data, level=0)
        function zlibLevel0(bytes) {
            const blocks = [];
            let off = 0;
            if (bytes.length === 0) {
                blocks.push(new Uint8Array([0x01, 0x00, 0x00, 0xFF, 0xFF]));
            } else {
                while (off < bytes.length) {
                    const remaining = bytes.length - off;
                    const len = Math.min(remaining, 65535);
                    const isLast = (off + len) >= bytes.length;
                    const block = new Uint8Array(5 + len);
                    block[0] = isLast ? 0x01 : 0x00;
                    block[1] = len & 0xFF;
                    block[2] = (len >> 8) & 0xFF;
                    block[3] = (~len) & 0xFF;
                    block[4] = ((~len) >> 8) & 0xFF;
                    block.set(bytes.subarray(off, off + len), 5);
                    blocks.push(block);
                    off += len;
                }
            }

            // adler32
            let a = 1, b = 0;
            const MOD = 65521;
            for (let i = 0; i < bytes.length; i++) {
                a = (a + bytes[i]) % MOD;
                b = (b + a) % MOD;
            }

            let total = 2;
            for (const blk of blocks) total += blk.length;
            total += 4;

            const out = new Uint8Array(total);
            out[0] = 0x78;
            out[1] = 0x01;
            let pos = 2;
            for (const blk of blocks) {
                out.set(blk, pos);
                pos += blk.length;
            }
            out[pos++] = (b >>> 8) & 0xFF;
            out[pos++] = b & 0xFF;
            out[pos++] = (a >>> 8) & 0xFF;
            out[pos++] = a & 0xFF;
            return out;
        }

        function bytesToB64(bytes) {
            let s = "";
            for (let i = 0; i < bytes.length; i++) s += String.fromCharCode(bytes[i]);
            return btoa(s);
        }

        function encodeBase64Url(value) {
            return bytesToB64(new TextEncoder().encode(String(value)))
                .replace(/\+/g, "-")
                .replace(/\//g, "_")
                .replace(/=+$/g, "");
        }

        function encodeBase64UrlJson(value) {
            return encodeBase64Url(JSON.stringify(value));
        }

        function encodeStream(obj) {
            const json = JSON.stringify(obj);
            const bytes = new TextEncoder().encode(json);
            const compressed = zlibLevel0(bytes);
            const b64 = bytesToB64(compressed);
            return b64.replace(/\//g, "%2F");
        }

        function buildStremioDeepLink(streamObj, type, id, season = 0, episode = 0, opts = {}) {
            const encodedStream = encodeStream(streamObj);
            const streamManifest = encodeURIComponent(`${HOST_URL}/manifest.json`).replace(/\//g, "%2F");

            // Estrae il metaManifest passato come parametro alla pagina dell'extractor
            const urlParams = getParams();
            const urlMetaManifest = urlParams.metaManifest;

            const metaUrl = opts.metaManifest || urlMetaManifest || "https://easycatalogs.realbestia.com/171e0059-4907-4d87-8b0d-ee4b99552ce7/manifest.json";
            const metaManifest = encodeURIComponent(metaUrl).replace(/\//g, "%2F");
            const videoId = opts.videoId || (type === "series" ? `${id}:${season}:${episode}` : id);
            return `stremio:///player/${encodedStream}/${streamManifest}/${metaManifest}/${type}/${id}/${videoId}`;
        }

        // ---------------------------------------------------------------
        // HLS master filter: keep audio/subs intact, keep only the highest-resolution video variant.
        // ---------------------------------------------------------------
        function filterMasterToHighest(master) {
            const lines = master.split(/\r?\n/);
            const out = [];
            const variants = [];

            for (let i = 0; i < lines.length; i++) {
                const ln = lines[i];
                if (ln.startsWith("#EXT-X-STREAM-INF")) {
                    // Find the next non-empty line as the URI for this variant.
                    let j = i + 1;
                    while (j < lines.length && !lines[j].trim()) j++;
                    const url = (lines[j] || "").trim();
                    const bw = parseInt((ln.match(/BANDWIDTH=(\d+)/) || [])[1] || "0", 10);
                    const resMatch = ln.match(/RESOLUTION=(\d+)x(\d+)/);
                    const width = resMatch ? parseInt(resMatch[1], 10) : 0;
                    const height = resMatch ? parseInt(resMatch[2], 10) : 0;
                    variants.push({ inf: ln, url, bw, width, height });
                    i = j;
                } else {
                    out.push(ln);
                }
            }

            if (!variants.length) return master;
            variants.sort((a, b) => (b.height - a.height) || (b.width - a.width) || (b.bw - a.bw));
            const best = variants[0];
            log(`HLS: ${variants.length} variants, picked ${best.width}x${best.height} bw=${best.bw}`);
            out.push(best.inf);
            out.push(best.url);
            // Trim trailing blanks but keep one final newline.
            while (out.length && !out[out.length - 1].trim()) out.pop();
            return out.join("\n") + "\n";
        }

        function absolutizeLocalProxyUrls(master) {
            return master.replace(/(^|["'])\/proxy\//gm, `$1${PROXY_URL}/proxy/`);
        }

        function unwrapLocalProxyUrls(master) {
            return master.replace(/\/proxy\/([^"'\s]+?)(\/[^"'\s]*)/g, (all, proxyArgs, path) => {
                const d = proxyArgs.match(/(?:^|&)d=([^&]+)/);
                if (!d) return all;
                try {
                    return decodeURIComponent(d[1]) + path;
                } catch (_) {
                    return all;
                }
            });
        }

        async function cacheFilteredM3u8(content) {
            const r = await fetch(`${HOST_URL}/m3u8/cache`, {
                method: "POST",
                headers: { "Content-Type": "application/vnd.apple.mpegurl" },
                body: content
            });
            if (!r.ok) throw new Error(`m3u8 cache failed status=${r.status}`);
            const j = await r.json();
            if (!j.id) throw new Error("m3u8 cache: missing id in response");
            return `${HOST_URL}/m3u8/${j.id}.m3u8`;
        }

        async function buildHighestVariantStreamUrl(masterPlaylistUrl, providerLabel, customHeaders = null) {
            const u = new URL(masterPlaylistUrl);
            log(`${providerLabel}: GET master ${u.pathname}${u.search ? "?…" : ""}`);
            const r = await fetch(buildProxyUrl(u.origin, u.pathname + u.search, customHeaders || HEADERS));
            if (!r.ok) throw new Error(`${providerLabel}: master fetch ${r.status}`);
            const text = await r.text();
            if (!/^\s*#EXTM3U/.test(text)) throw new Error(`${providerLabel}: not an m3u8 (len=${text.length})`);
            const filtered = filterMasterToHighest(unwrapLocalProxyUrls(text));
            log(`${providerLabel}: filtered ${filtered.length}b (was ${text.length}b)`);
            return await cacheFilteredM3u8(filtered);
        }

        // ---------------------------------------------------------------
        // e_sc.js — StreamingCommunity / vixsrc.to
        // ---------------------------------------------------------------
        async function extractSc({ type, id, season = 0, episode = 0 }) {
            const params = getParams();
            const maxRes = params.max === "1" || params.max === "true";
            const apiPath = type === "series"
                ? `/api/tv/${id}/${season}/${episode}?lang=it`
                : `/api/movie/${id}?lang=it`;

            const pageRef = type === "series"
                ? `https://vixsrc.to/tv/${id}/${season}/${episode}`
                : `https://vixsrc.to/movie/${id}`;

            const scHeaders = {
                ...VIXSRC_HEADERS,
                "Referer": pageRef
            };

            log(`SC: GET ${apiPath}`);
            const r1 = await fetch(buildProxyUrl("https://vixsrc.to", apiPath, scHeaders));
            if (!r1.ok) throw new Error(`SC api status ${r1.status}`);
            const data = await r1.json();
            const embedPath = data.src;
            if (!embedPath) throw new Error("SC: missing embed path in api response");

            log(`SC: GET ${embedPath}`);
            const r2 = await fetch(buildProxyUrl("https://vixsrc.to", embedPath, scHeaders));
            if (!r2.ok) throw new Error(`SC embed status ${r2.status}`);
            const html = await r2.text();

            let tokenV = null;
            let expiresV = null;
            let urlV = null;
            let fhdV = false;

            // Preferred: structured window.masterPlaylist = { params: {...}, url: '...' }
            const mp = html.match(/(?:window\.)?masterPlaylist\s*=\s*\{[\s\S]*?params\s*:\s*\{([\s\S]*?)\}\s*,\s*url\s*:\s*['"]([^'"]+)['"]/);
            if (mp) {
                const params = mp[1];
                urlV = mp[2].replace(/\\/g, "");
                const tM = params.match(/['"]token['"]\s*:\s*['"]([^'"]+)['"]/);
                const eM = params.match(/['"]expires['"]\s*:\s*['"]([^'"]+)['"]/);
                if (tM) tokenV = tM[1];
                if (eM) expiresV = eM[1];
            }

            // Fallbacks for older film embeds
            if (!tokenV) {
                const t = html.match(/'token'\s*:\s*'([^']+)'/) || html.match(/"token"\s*:\s*"([^"]+)"/);
                if (t) tokenV = t[1];
            }
            if (!expiresV) {
                const e = html.match(/'expires'\s*:\s*'([^']+)'/) || html.match(/"expires"\s*:\s*"([^"]+)"/);
                if (e) expiresV = e[1];
            }
            if (!urlV) {
                const u = html.match(/url\s*:\s*'([^']+)'/) || html.match(/url\s*:\s*"([^"]+)"/);
                if (u) urlV = u[1].replace(/\\/g, "");
            }

            const fhdMatch = html.match(/window\.canPlayFHD\s*=\s*(true|false)/);
            fhdV = fhdMatch ? fhdMatch[1] === "true" : false;

            if (!urlV) {
                const head = html.slice(0, 160).replace(/\s+/g, " ");
                throw new Error(`SC: playlist url not found (len=${html.length} head='${head}')`);
            }
            if (!tokenV || !expiresV) {
                throw new Error(`SC: token/expires missing (token=${!!tokenV} expires=${!!expiresV})`);
            }

            let playlistUrl;
            if (!urlV.includes("?")) {
                playlistUrl = fhdV
                    ? `${urlV}?token=${tokenV}&expires=${expiresV}&h=1`
                    : `${urlV}?token=${tokenV}&expires=${expiresV}`;
            } else {
                playlistUrl = fhdV
                    ? `${urlV}&token=${tokenV}&expires=${expiresV}&h=1`
                    : `${urlV}&token=${tokenV}&expires=${expiresV}`;
            }
            playlistUrl = playlistUrl.replace("?", ".m3u8?");

            let streamObj;
            if (maxRes) {
                const finalUrl = await buildHighestVariantStreamUrl(playlistUrl, "SC", scHeaders);
                streamObj = {
                    name: "Streaming Community 1080",
                    url: finalUrl,
                    behaviorHints: {
                        notWebReady: true,
                        proxyHeaders: {
                            request: {
                                "User-Agent": HEADERS["User-Agent"],
                                "Accept": "*/*",
                                "Accept-Language": "it-IT,it;q=0.9,en-US;q=0.8,en;q=0.7",
                                "Referer": "https://vixsrc.to/",
                                "Origin": "https://vixsrc.to"
                            }
                        }
                    }
                };
            } else {
                streamObj = {
                    name: "Streaming Community",
                    url: playlistUrl,
                    behaviorHints: {
                        notWebReady: true,
                        proxyHeaders: {
                            request: {
                                "User-Agent": HEADERS["User-Agent"],
                                "Accept": "*/*",
                                "Accept-Language": "it-IT,it;q=0.9,en-US;q=0.8,en;q=0.7",
                                "Referer": "https://vixsrc.to/",
                                "Origin": "https://vixsrc.to"
                            }
                        }
                    }
                };
            }
            return buildStremioDeepLink(streamObj, type, id, parseInt(season) || 0, parseInt(episode) || 0);
        }

        // ---------------------------------------------------------------
        // e_md.js — MixDrop / miixdrop.net
        // ---------------------------------------------------------------
        // Full P.A.C.K.E.R. decoder with base-N token resolution (matches the original
        // JS implementation; needed when radix > 10 because plain numeric `\b<n>\b`
        // wouldn't reach alphanumeric tokens like "1a", "2b", ...).
        function unpackPackedJs(packed) {
            let m = packed.match(/eval\(function\(p,a,c,k,e,d\)\{[\s\S]*?\}\(\s*'((?:\\.|[^'\\])*)'\s*,\s*(\d+|\[\])\s*,\s*(\d+)\s*,\s*'((?:\\.|[^'\\])*)'\s*\.split\(['"]\|['"]\)/);
            if (!m) {
                m = packed.match(/\}\(\s*'((?:\\.|[^'\\])*)'\s*,\s*(\d+|\[\])\s*,\s*(\d+)\s*,\s*'((?:\\.|[^'\\])*)'\s*\.split\(['"]\|['"]\)/);
            }
            if (!m) return null;

            let p = m[1].replace(/\\'/g, "'").replace(/\\\\/g, "\\");
            const a = m[2] === "[]" ? 62 : parseInt(m[2], 10);
            const c = parseInt(m[3], 10);
            const k = m[4].split("|");

            const ALPHA = "0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ";
            function toBaseN(n) {
                if (n < a) return ALPHA[n];
                return toBaseN(Math.floor(n / a)) + ALPHA[n % a];
            }
            const dict = {};
            for (let i = 0; i < c; i++) {
                const key = toBaseN(i);
                dict[key] = (k[i] && k[i].length) ? k[i] : key;
            }
            return p.replace(/\b(\w+)\b/g, (_, w) => dict[w] !== undefined ? dict[w] : w);
        }

        // Multiple stream-URL patterns (modeled on EasyProxy/MixDrop). Order matters:
        // the first match wins.
        const MD_URL_PATTERNS = [
            /(?:MDCore|vsConfig)\.wurl\s*=\s*["']([^"']+)["']/,
            /wurl\s*[:=]\s*["']([^"']+)["']/,
            /<source\s+[^>]*src=["']([^"']+)["']/i,
            /file\s*:\s*["']([^"']+\.(?:mp4|m3u8)[^"']*)["']/,
            /["'](https?:\/\/[^\s"']+\.(?:mp4|m3u8)[^\s"']*)["']/,
            /["'](\/\/[^\s"']+\.(?:mp4|m3u8)[^\s"']*)["']/
        ];

        function extractMdStream(text) {
            for (const re of MD_URL_PATTERNS) {
                const m = text.match(re);
                if (m && m[1]) {
                    let u = m[1].trim();
                    if (u.startsWith("//")) u = "https:" + u;
                    return u;
                }
            }
            return null;
        }

        async function extractMd({ md_id, id, md_host, type = "movie", season = 0, episode = 0, source = "" }) {
            const hosts = _mdHostCandidates(md_host);
            log(`MD: try hosts ${hosts.join(", ")}`);
            let lastErr = null;
            for (const host of hosts) {
                const origin = `https://${host}`;
                log(`MD: GET ${origin}/e/${md_id}`);
                let html = "";
                try {
                    const r = await fetch(buildProxyUrl(origin, `/e/${md_id}`, MD_HEADERS));
                    html = await r.text();
                    log(`MD: status=${r.status} bytes=${html.length}`);
                    if (!r.ok || html.length < 1000) { lastErr = `bad response status=${r.status} len=${html.length}`; continue; }
                } catch (e) {
                    lastErr = `fetch err: ${e.message}`;
                    continue;
                }

                // 1) try direct (in case page already exposes URL in clear)
                // 2) unpack any P.A.C.K.E.R. blocks and concat the result so multi-pattern search hits both
                let combined = html;
                const packerBlocks = html.match(/eval\(function\(p,a,c,k,e,d\)[\s\S]*?\}\([\s\S]*?\.split\(['"]\|['"]\)[\s\S]*?\)\s*\)/g) || [];
                for (const block of packerBlocks) {
                    const u = unpackPackedJs(block);
                    if (u) combined += "\n" + u;
                }

                const streamUrl = extractMdStream(combined);
                if (!streamUrl) {
                    const hasPacker = /eval\(function\(p,a,c,k,e,d\)/.test(html);
                    const looksBinary = !/<html|<body|<script/i.test(html);
                    const head = html.slice(0, 80).replace(/[^\x20-\x7e]/g, ".");
                    lastErr = `stream url not found (hasPacker=${hasPacker} binaryLooking=${looksBinary} len=${html.length} head='${head}')`;
                    log(`MD: ${lastErr}`);
                    continue;
                }

                log(`MD: stream ${streamUrl}`);

                const prov = source || (type === "series" ? "EuroStreaming" : "");
                const streamObj = {
                    name: prov ? `${prov} MixDrop` : "MixDrop",
                    url: streamUrl,
                    behaviorHints: {
                        notWebReady: true,
                        proxyHeaders: { request: { ...HEADERS, "Referer": `${origin}/` } }
                    }
                };
                return buildStremioDeepLink(streamObj, type, id, parseInt(season) || 0, parseInt(episode) || 0);
            }
            throw new Error(`MD: all hosts failed (${lastErr})`);
        }

        // ---------------------------------------------------------------
        // e_shg.js — StreamHG / dhcplay.com / vibuxer.com
        // ---------------------------------------------------------------
        const SHG_URL_PATTERNS = [
            /["']hls2["']\s*:\s*["']([^"']+)["']/i,
            /["']hls4["']\s*:\s*["']([^"']+)["']/i,
            /file\s*:\s*["']([^"']+\.m3u8[^"']*)["']/i,
            /["'](https?:\/\/[^\s"']+\.m3u8[^\s"']*)["']/i
        ];

        function extractShgStream(text, pageUrl) {
            for (const re of SHG_URL_PATTERNS) {
                const m = text.match(re);
                if (m && m[1]) return new URL(m[1].replace(/\\/g, ""), pageUrl).toString();
            }
            return null;
        }

        async function extractShg({ shg_id, id, shg_host }) {
            const hosts = _hostCandidates(shg_host, SHG_HOSTS);
            log(`SHG: try hosts ${hosts.join(", ")}`);
            let lastErr = null;

            for (const host of hosts) {
                const origin = `https://${host}`;
                const pagePath = `/e/${shg_id}`;
                const pageUrl = `${origin}${pagePath}`;
                log(`SHG: GET ${pageUrl}`);

                let html = "";
                try {
                    const r = await fetch(buildProxyUrl(origin, pagePath, MD_HEADERS));
                    html = await r.text();
                    log(`SHG: status=${r.status} bytes=${html.length}`);
                    if (!r.ok || html.length < 1000) { lastErr = `bad response status=${r.status} len=${html.length}`; continue; }
                } catch (e) {
                    lastErr = `fetch err: ${e.message}`;
                    continue;
                }

                let combined = html;
                const packerBlocks = html.match(/eval\(function\(p,a,c,k,e,d\)[\s\S]*?\}\([\s\S]*?\.split\(['"]\|['"]\)[\s\S]*?\)\s*\)/g) || [];
                for (const block of packerBlocks) {
                    const unpacked = unpackPackedJs(block);
                    if (unpacked) combined += "\n" + unpacked;
                }

                const streamUrl = extractShgStream(combined, pageUrl);
                if (!streamUrl) {
                    lastErr = `stream url not found (packers=${packerBlocks.length} len=${html.length})`;
                    log(`SHG: ${lastErr}`);
                    continue;
                }

                log(`SHG: stream ${streamUrl}`);
                const streamObj = {
                    name: "StreamHG",
                    url: streamUrl,
                    behaviorHints: {
                        notWebReady: true,
                        proxyHeaders: {
                            request: {
                                "User-Agent": HEADERS["User-Agent"],
                                "Accept": "*/*",
                                "Referer": `${origin}/`
                            }
                        }
                    }
                };
                return buildStremioDeepLink(streamObj, "movie", id);
            }

            throw new Error(`SHG: all hosts failed (${lastErr})`);
        }

        // ---------------------------------------------------------------
        // e_uprot.js — Uprot / Maxstream (browser-side, user IP)
        // ---------------------------------------------------------------
        function decodeUrlSafeB64(value) {
            let s = value.replace(/-/g, "+").replace(/_/g, "/");
            while (s.length % 4) s += "=";
            return atob(s);
        }

        function _uprotBypassUrl(url) {
            // /msf/<id> or /mse/<id> -> /msei/<id> (Maxstream / Uprot page with numeric captcha)
            return url.replace("/msf/", "/msei/").replace("/mse/", "/msei/");
        }

        function _uprotVariantUrls(url) {
            if (/\/(?:msfi|msei|msdi)\//i.test(url)) {
                return _uniqueUrls([
                    url.replace(/\/(?:msfi|msei|msdi)\//i, "/msfi/"),
                    url.replace(/\/(?:msfi|msei|msdi)\//i, "/msei/"),
                    url.replace(/\/(?:msfi|msei|msdi)\//i, "/msdi/")
                ]);
            }
            return [_uprotBypassUrl(url)];
        }

        function _uprotSubmitUrl(url) {
            return url
                .replace("/msdi/", "/msfi/")
                .replace("/msei/", "/msfi/")
                .replace("/mse/", "/msf/");
        }

        function _uniqueUrls(urls) {
            const out = [];
            const seen = new Set();
            for (const url of urls) {
                if (!url || seen.has(url)) continue;
                seen.add(url);
                out.push(url);
            }
            return out;
        }

        function _uprotCaptchaPostTargets(current, parsedForm) {
            if (parsedForm && parsedForm.hasExplicitAction) return [parsedForm.action];
            return _uniqueUrls([_uprotSubmitUrl(current), current]);
        }

        function _findM3u8(text) {
            const patterns = [
                /sources:\s*\[\s*\{\s*src:\s*["']([^"']+\.m3u8[^"']*)["']/i,
                /(?:file|src|url)\s*[:=]\s*["']([^"']+\.m3u8[^"']*)["']/i,
                /["'](https?:\/\/[^"']+\.m3u8[^"']*)["']/i,
                /(https?:\/\/[^\s"'<>]+\.m3u8[^\s"'<>]*)/i
            ];
            for (const re of patterns) {
                const m = text.match(re);
                if (m && m[1]) return m[1].replace(/\\/g, "");
            }
            return null;
        }

        function _findNextUprotUrl(text, baseUrl) {
            const anchors = [...text.matchAll(/<a\b[^>]*\bhref=(?:"([^"]+)"|'([^']+)'|([^\s>]+))[^>]*>([\s\S]*?)<\/a>/gi)];
            for (const a of anchors) {
                const href = _decodeEntities(a[1] || a[2] || a[3] || "");
                const label = (a[4] || "").replace(/<[^>]+>/g, " ").replace(/\s+/g, "").toUpperCase();
                if (href && label.includes("CONTINUE") && /(maxstream|clicka|uprots|adelta)/i.test(href)) {
                    return new URL(href, baseUrl).toString();
                }
            }
            const patterns = [
                /<a[^>]+href=["']([^"']+)["'][^>]*>[\s\S]*?C\s*O\s*N\s*T\s*I\s*N\s*U\s*E[\s\S]*?<\/a>/i,
                /https?:\/\/maxstream\.video\/uprots\/[A-Za-z0-9=]+/i,
                /https?:\/\/clicka\.cc\/adelta\/[A-Za-z0-9=]+/i,
                /https?:\/\/[^"'<>\s]*maxstream[^"'<>\s]*\/watchfree\/[^"'<>\s]+/i,
                /<iframe[^>]+src=["']([^"']*maxstream[^"']+)["']/i,
                /<meta[^>]+http-equiv=["']?refresh["']?[^>]+url=([^"'>\s]+)/i,
                /window\.open\(\s*["']([^"']+)["']/i,
                /(?:window\.|document\.)?location(?:\.href)?\s*=\s*["']([^"']+)["']/i
            ];
            for (const re of patterns) {
                const m = text.match(re);
                if (m) return new URL(_decodeEntities(m[1] || m[0]), baseUrl).toString();
            }
            for (const a of anchors) {
                const href = _decodeEntities(a[1] || a[2] || a[3] || "");
                const label = (a[4] || "").replace(/<[^>]+>/g, " ").replace(/\s+/g, "").toUpperCase();
                if (href && label.includes("CONTINUE")) {
                    return new URL(href, baseUrl).toString();
                }
            }
            return null;
        }

        function _findUprotFolderEpisodeUrl(text, season, episode, baseUrl) {
            const rows = text.match(/<tr[\s\S]*?<\/tr>/gi) || [];
            const ep = String(parseInt(episode, 10) || 0);
            const s = String(parseInt(season, 10) || 0);

            // Patterns in order of specificity
            const markers = [
                // S01E01 / S1E1
                new RegExp(`S0?${s}E0?${ep}\\b`, "i"),
                // SE01EP01 / S01EP01 / S1EP1
                new RegExp(`S(?:E)?0?${s}EP0?${ep}\\b`, "i"),
                // 01x01 / 1x1 / 1x01
                new RegExp(`\\b0?${s}x0?${ep}\\b`, "i"),
                // 1-1 / 01-01 / 1_1 / 01_01
                new RegExp(`\\b0?${s}[-_]0?${ep}\\b`, "i"),
                // Fallback for single-season shows: "Episodio 01", "Episodio 1", "01"
                new RegExp(`\\b(?:Episodio|Ep\\.?|Episodi|Episode)\\s*0?${ep}\\b`, "i"),
                new RegExp(`(?:\\b|_|\\s)0?${ep}(?:\\b|_|\\s)`, "i")
            ];

            for (const marker of markers) {
                for (const row of rows) {
                    const plain = _decodeEntities(row.replace(/<[^>]+>/g, " "));
                    if (marker.test(plain)) {
                        const links = [...row.matchAll(/href=["']([^"']+)["']/gi)].map(m => m[1]);
                        const watch = links.find(x => /\/msfi\//i.test(x)) || links.find(x => /\/msei\//i.test(x));
                        if (watch) return new URL(watch, baseUrl).toString();
                    }
                }
            }
            return null;
        }

        function _hasCaptcha(text) {
            // Detecta correttamente la pagina captcha attiva di Safego/Uprot.
            // L'iframe nascosto del Cloudflare challenge contiene comunque "data:image" tramite asset.
            // Quindi la pagina è captcha solo se mostra il form di input (label "Enter the code"/"name=capt").
            const hasImg = /data:image\/(?:png|jpe?g|webp);base64,/i.test(text);
            if (!hasImg) return false;
            if (/maxstream\.video\/uprots/i.test(text)) return false;
            if (/Incorrect\s+captch/i.test(text)) return true;
            const hasCaptchaForm = /<input[^>]+\bname=["']?capt(?:cha|ch5|ch6)?["']?/i.test(text) || /<form/i.test(text);
            return hasCaptchaForm;
        }

        function _isUprotStickyCaptcha(text) {
            return /Captcha\s+Verification/i.test(text)
                || /Security\s+Verification/i.test(text)
                || /code\s+can\s+only\s+be\s+requested\s+once\s+a\s+day/i.test(text);
        }

        function _uprotPageBlocked(text) {
            return _hasCaptcha(text) || _isUprotStickyCaptcha(text);
        }

        function _captchaImageSrc(text) {
            const m = text.match(/data:image\/(?:png|jpe?g|webp);base64,[A-Za-z0-9+/=]+/i);
            return m ? m[0] : null;
        }

        function _formDataFromInputs(text, guess) {
            const data = new URLSearchParams();
            let captchaField = null;
            for (const m of text.matchAll(/<input[^>]+>/gi)) {
                const tag = m[0];
                const nameM = tag.match(/\bname=(?:"([^"]+)"|'([^']+)'|([^\s>]+))/i);
                if (!nameM) continue;
                const valueM = tag.match(/\bvalue=(?:"([^"]*)"|'([^']*)'|([^\s>]*))/i);
                const name = _decodeEntities(nameM[1] || nameM[2] || nameM[3] || "");
                const value = _decodeEntities(valueM ? (valueM[1] || valueM[2] || valueM[3] || "") : "");
                const lowerName = name.toLowerCase();
                const isCaptchaInput = lowerName.startsWith("capt") || /captcha|insert\s+numbers/i.test(tag);
                if (name && isCaptchaInput) {
                    captchaField = name;
                    continue;
                }
                if (name) data.set(name, value);
            }
            data.set(captchaField || "captcha", guess);
            return data;
        }

        function _findCaptchaForm(text, baseUrl, guess) {
            const formRe = /<form\b[^>]*>([\s\S]*?)<\/form>/gi;
            let chosen = null;
            let m;
            while ((m = formRe.exec(text))) {
                const block = m[0];
                if (block.toLowerCase().includes("data:image") || /name=["']?capt(?:cha|ch5|ch6)?["']?/i.test(block)) {
                    chosen = block;
                    break;
                }
            }
            if (!chosen) return null;
            const actionM = chosen.match(/<form\b[^>]*\baction=(?:"([^"]*)"|'([^']*)'|([^\s>]+))/i);
            const methodM = chosen.match(/<form\b[^>]*\bmethod=(?:"([^"]*)"|'([^']*)'|([^\s>]+))/i);
            const rawAction = actionM ? _decodeEntities(actionM[1] || actionM[2] || actionM[3] || "").trim() : "";
            let action = baseUrl;
            if (rawAction) {
                try { action = new URL(rawAction, baseUrl).toString(); }
                catch (e) { action = baseUrl; }
            }
            const method = ((methodM && (methodM[1] || methodM[2] || methodM[3])) || "POST").toUpperCase();
            const data = new URLSearchParams();
            let captchaField = null;
            for (const im of chosen.matchAll(/<input[^>]+>/gi)) {
                const tag = im[0];
                const nameM = tag.match(/\bname=(?:"([^"]+)"|'([^']+)'|([^\s>]+))/i);
                if (!nameM) continue;
                const valueM = tag.match(/\bvalue=(?:"([^"]*)"|'([^']*)'|([^\s>]*))/i);
                const name = _decodeEntities(nameM[1] || nameM[2] || nameM[3] || "");
                const value = _decodeEntities(valueM ? (valueM[1] || valueM[2] || valueM[3] || "") : "");
                const lowerName = name.toLowerCase();
                const typeM = tag.match(/\btype=(?:"([^"]*)"|'([^']*)'|([^\s>]+))/i);
                const type = ((typeM && (typeM[1] || typeM[2] || typeM[3])) || "").toLowerCase();
                const isCaptchaInput = lowerName.startsWith("capt") || /captcha|insert\s+numbers/i.test(tag) || (type === "text" && !lowerName);
                if (name && isCaptchaInput) {
                    captchaField = name;
                    continue;
                }
                if (name) data.set(name, value);
            }
            data.set(captchaField || "captcha", guess);
            return { action, method, data, hasExplicitAction: !!rawAction };
        }

        function _safeFormKeys(formData) {
            return [...formData.keys()].map(k => k.toLowerCase() === "token" ? "token" : k).join(",");
        }

        function _setCaptchaLoading() {
            const box = document.getElementById("captcha-box");
            if (!box) return;
            const loaderContainer = document.getElementById("loader-container");
            const container = loaderContainer || box;
            container.innerHTML = `
            <style>
                @keyframes spin { 0% { transform: rotate(0deg); } 100% { transform: rotate(360deg); } }
            </style>
            <div class="spinner" style="border: 3px solid rgba(255,255,255,0.08); width: 40px; height: 40px; border-radius: 50%; border-left-color: #7c3aed; animation: spin 0.8s linear infinite; margin-bottom: 20px;"></div>
            <div style="font-size: 16px; color: #a78bfa; text-align: center;">Verifica in corso...</div>
        `;
        }

        function promptCaptcha(imageSrc, attempt) {
            return new Promise((resolve) => {
                let box = document.getElementById("captcha-box");
                if (box) box.remove();

                box = document.createElement("div");
                box.id = "captcha-box";

                box.innerHTML = `
            <div style="font-size: 20px; font-weight: bold; margin-bottom: 16px; text-align: center;">
                ${attempt ? `Captcha (tentativo ${attempt})` : "Captcha richiesto"}
            </div>
            <div style="text-align: center; margin-bottom: 20px;">
                <img src="${imageSrc}" style="display:inline-block;background:#fff;width:260px;height:auto;max-width:90vw;padding:8px;border-radius:8px;image-rendering:pixelated;image-rendering:crisp-edges;" />
            </div>
            <div style="font-size: 16px; margin-bottom: 16px; color: #999; text-align: center;">Inserisci il codice captcha</div>
            <div style="display: flex; gap: 12px; align-items: center; flex-wrap: wrap; justify-content: center;">
                <input id="captcha-input" type="tel" inputmode="numeric" pattern="[0-9]*" autocomplete="one-time-code" autofocus
                    style="font-size: 32px; width: 200px; padding: 14px; background: #111; color: #0f0; border: 2px solid #0f0; border-radius: 8px; text-align: center; letter-spacing: 6px;" />
                <button id="captcha-submit"
                    style="font-size: 24px; padding: 14px 28px; background: #0f0; color: #000; border: 0; border-radius: 8px; font-weight: bold; cursor: pointer;">OK</button>
            </div>
        `;

                // In production mode, replace loader so captcha is visible on screen
                const loaderContainer = document.getElementById("loader-container");
                if (loaderContainer) {
                    loaderContainer.innerHTML = '';
                    loaderContainer.style.cssText = "display: flex; flex-direction: column; align-items: center; justify-content: center; min-height: 100vh; font-family: 'Inter', sans-serif; color: #fff; padding: 24px; box-sizing: border-box;";
                    box.style.cssText = "display: flex; flex-direction: column; align-items: center; width: 100%; max-width: 480px;";
                    loaderContainer.appendChild(box);
                } else {
                    box.style.cssText = "margin: 24px auto; padding: 20px; background: #000; border: 1px solid #0f0; border-radius: 8px; max-width: 480px;";
                    document.body.appendChild(box);
                }

                const input = document.getElementById("captcha-input");
                const btn = document.getElementById("captcha-submit");

                const done = () => {
                    const value = (input.value || "").replace(/\D/g, "").trim();
                    if (value) {
                        _setCaptchaLoading();
                        resolve(value);
                    }
                };

                btn.addEventListener("click", done);
                input.addEventListener("keydown", e => { if (e.key === "Enter") done(); });
                
                const forceFocus = () => {
                    input.focus();
                    input.select();
                    try { input.click(); } catch (_) {}
                };

                // Focus immediately and via timeouts
                forceFocus();
                setTimeout(forceFocus, 100);
                setTimeout(forceFocus, 300);
                setTimeout(forceFocus, 500);

                // Workaround for Android/TV WebViews: if programmatic auto-focus is blocked,
                // tapping ANYWHERE on the screen/captcha container triggers a genuine user gesture
                // and programmatically forces the virtual keyboard open immediately.
                box.addEventListener("click", () => {
                    forceFocus();
                });
            });
        }

        function promptExternalCaptcha(absUrl) {
            return new Promise((resolve) => {
                let box = document.getElementById("captcha-box");
                if (box) box.remove();
                box = document.createElement("div");
                box.id = "captcha-box";
                box.innerHTML = `
            <div style="font-size:20px;font-weight:bold;margin-bottom:16px;text-align:center;">Captcha non risolto automaticamente</div>
            <div style="text-align:center;margin-bottom:16px;">
                <a id="captcha-open" href="${absUrl}" target="_blank" rel="noopener" style="display:inline-block;font-size:18px;padding:12px 20px;background:#7c3aed;color:#fff;text-decoration:none;border-radius:8px;margin-right:8px">Apri Uprot nel browser</a>
                <button id="captcha-retry" style="font-size:18px;padding:12px 20px;background:#333;color:#fff;border:1px solid #666;border-radius:8px;cursor:pointer">Riprova</button>
            </div>
            <div style="font-size:14px;margin-bottom:12px;color:#999;text-align:center;">Incolla qui l'URL finale o il link .m3u8 ottenuto:</div>
            <div style="display:flex;gap:8px;flex-wrap:wrap;justify-content:center;">
                <input id="captcha-url" autocomplete="off" spellcheck="false" style="flex:1;min-width:200px;font-size:16px;padding:12px;background:#111;color:#0f0;border:1px solid #0f0;border-radius:8px;" />
                <button id="captcha-use-url" style="font-size:18px;padding:12px 20px;background:#0f0;color:#000;border:0;border-radius:8px;font-weight:bold;cursor:pointer">Usa URL</button>
            </div>
        `;
                const loaderContainer = document.getElementById("loader-container");
                if (loaderContainer) {
                    loaderContainer.innerHTML = '';
                    loaderContainer.style.cssText = "display: flex; flex-direction: column; align-items: center; justify-content: center; min-height: 100vh; font-family: 'Inter', sans-serif; color: #fff; padding: 24px; box-sizing: border-box;";
                    box.style.cssText = "display: flex; flex-direction: column; width: 100%; max-width: 600px;";
                    loaderContainer.appendChild(box);
                } else {
                    box.style.cssText = "margin:24px auto;padding:20px;background:#000;border:1px solid #0f0;border-radius:8px;max-width:600px";
                    document.body.appendChild(box);
                }
                const retryBtn = document.getElementById("captcha-retry");
                const useBtn = document.getElementById("captcha-use-url");
                const input = document.getElementById("captcha-url");
                retryBtn.addEventListener("click", () => {
                    _setCaptchaLoading();
                    resolve("");
                });
                useBtn.addEventListener("click", () => {
                    const value = (input.value || "").trim();
                    if (!/^https?:\/\//i.test(value)) return;
                    _setCaptchaLoading();
                    resolve(value);
                });
                input.addEventListener("keydown", e => { if (e.key === "Enter") useBtn.click(); });
            });
        }

        function _buildUprotDeepLink(m3u8, useProxyStream, type, id, season, episode, source = "") {
            const prov = source || (type === "series" ? "EuroStreaming" : "CB01");
            const streamObj = {
                name: useProxyStream ? `${prov} Maxstream Proxy` : `${prov} Maxstream Plain`,
                url: m3u8,
            };
            if (useProxyStream) {
                streamObj.behaviorHints = {
                    notWebReady: true,
                    proxyHeaders: {
                        request: {
                            "User-Agent": HEADERS["User-Agent"],
                            "Accept": "*/*",
                            "Referer": "https://maxstream.video/"
                        }
                    }
                };
            }
            return buildStremioDeepLink(streamObj, type, id, parseInt(season) || 0, parseInt(episode) || 0);
        }

        async function _fetchHtmlAbs(absUrl, referer = "https://uprot.net/", folderSessionId = null) {
            const h = { ...HEADERS, "Referer": referer, "Accept": "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8", "Accept-Encoding": "identity" };
            try {
                log(`UPROT GET: provo via VPS Proxy`);
                let proxyUrl = `${HOST_URL}/uprot/proxy?url=${encodeURIComponent(absUrl)}&referer=${encodeURIComponent(referer)}`;
                if (folderSessionId && absUrl.includes("uprot.net")) {
                    proxyUrl += `&session_id=${folderSessionId}`;
                }
                const r = await fetch(proxyUrl, {
                    method: "GET",
                    headers: h,
                    credentials: "include"
                });
                const text = await r.text();
                log(`UPROT GET: response (status=${r.status})`);
                return { ok: r.ok, status: r.status, text, url: absUrl };
            } catch (e) {
                log(`UPROT GET: errore: ${e.message}`);
                throw e;
            }
        }

        async function _postHtmlAbs(absUrl, formData, referer = "https://uprot.net/", folderSessionId = null) {
            const h = {
                "User-Agent":
                    "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/144.0.0.0 Safari/537.36",
                "Accept":
                    "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8",
                "Accept-Language": "en-US,en;q=0.5",
                "Content-Type": "application/x-www-form-urlencoded",
                "Origin": "https://uprot.net",
                "Referer": referer,
                "Sec-GPC": "1",
                "Sec-Fetch-Dest": "document",
                "Sec-Fetch-Mode": "navigate",
                "Sec-Fetch-Site": "same-origin",
                "Sec-Fetch-User": "?1",
                "DNT": "1",
                "Accept-Encoding": "identity"
            };
            try {
                log(`UPROT POST: provo via VPS Proxy`);
                let proxyUrl = `${HOST_URL}/uprot/proxy?url=${encodeURIComponent(absUrl)}&referer=${encodeURIComponent(referer)}`;
                if (folderSessionId && absUrl.includes("uprot.net")) {
                    proxyUrl += `&session_id=${folderSessionId}`;
                }
                const r = await fetch(proxyUrl, {
                    method: "POST",
                    headers: h,
                    body: formData,
                    credentials: "include"
                });
                const text = await r.text();
                log(`UPROT POST: response (status=${r.status})`);
                return { ok: r.ok, status: r.status, text, url: absUrl };
            } catch (e) {
                log(`UPROT POST: errore: ${e.message}`);
                throw e;
            }
        }

        async function extractUprot({ u, id, type = "movie", season = 0, episode = 0, mode = "proxy", source = "" }) {
            let startUrl = decodeUrlSafeB64(u);
            startUrl = _uprotBypassUrl(startUrl);
            const useProxyStream = mode !== "plain";
            log(`UPROT: start ${startUrl}`);
            log(`UPROT: final stream mode=${useProxyStream ? "proxy" : "plain"}`);

            // Generate a sticky session ID if the starting URL is a folder
            let folderSessionId = null;
            if (startUrl.includes("/msfld/")) {
                folderSessionId = "uprot_folder_" + Math.random().toString(36).substring(2, 12);
                log(`UPROT: Folder flow detected. Sticky session ID: ${folderSessionId}`);
            }

            let current = startUrl;
            let referer = "https://uprot.net/";
            for (let i = 0; i < 6; i++) {
                log(`UPROT: GET ${current}`);
                const res = await _fetchHtmlAbs(current, referer, folderSessionId);
                log(`UPROT: status=${res.status} bytes=${res.text.length}`);

                if (_hasCaptcha(res.text)) {
                    let captchaSolved = false;
                    for (let attempt = 1; attempt <= 3; attempt++) {
                        const imageSrc = _captchaImageSrc(res.text);
                        if (!imageSrc) throw new Error("UPROT: captcha image not found");
                        const ocrGuess = attempt <= 2 ? await _ocrCaptcha(imageSrc) : null;
                        const guess = ocrGuess || await promptCaptcha(imageSrc, attempt);
                        const parsedForm = _findCaptchaForm(res.text, current, guess);
                        const captchaForm = parsedForm ? parsedForm.data : _formDataFromInputs(res.text, guess);
                        const postTarget = parsedForm
                            ? parsedForm.action
                            : current.replace("/msei/", "/msfi/").replace("/mse/", "/msf/");
                        log(`UPROT: captcha fields=${_safeFormKeys(captchaForm)}`);
                        log(`UPROT: POST captcha attempt=${attempt} url=${postTarget}`);
                        const postRes = await _postHtmlAbs(postTarget, captchaForm, current, folderSessionId);
                        log(`UPROT: captcha status=${postRes.status} bytes=${postRes.text.length}`);
                        res.text = postRes.text;
                        const postM3u8 = _findM3u8(res.text);
                        const postNext = _findNextUprotUrl(res.text, current);
                        const lower = res.text.toLowerCase();
                        const titleMatch = res.text.match(/<title>([^<]*)<\/title>/i);
                        const previewHead = res.text.slice(0, 220).replace(/\s+/g, " ");
                        const stripped = res.text
                            .replace(/<script[\s\S]*?<\/script>/gi, "")
                            .replace(/<style[\s\S]*?<\/style>/gi, "")
                            .replace(/<img[^>]*>/gi, "")
                            .replace(/<[^>]+>/g, " ")
                            .replace(/\s+/g, " ");
                        const pageTitle = (titleMatch ? titleMatch[1] : "").trim();
                        const captchaFailed = lower.includes("codice di sicurezza errato")
                            || lower.includes("captcha errato")
                            || lower.includes("invalid captcha");
                        log(`UPROT: html title="${pageTitle}" m3u8=${!!postM3u8} next=${!!postNext} head="${previewHead}"`);
                        if (postM3u8 || (postNext && postNext !== current)) {
                            captchaSolved = true;
                            break;
                        }
                        if (captchaFailed) {
                            log(`UPROT: captcha errato al tentativo ${attempt}/3, riprovo...`);
                            if (attempt < 3) await wait(1000);
                            continue;
                        }
                        log(`UPROT: captcha non risolto al tentativo ${attempt}/3, riprovo...`);
                        if (attempt < 3) await wait(1000);
                    }
                    if (!captchaSolved) {
                        log("UPROT: captcha ancora presente dopo 3 tentativi; fallback solve diretto");
                        const manualUrl = await promptExternalCaptcha(current);
                        if (manualUrl) {
                            log(`UPROT: manual url ${manualUrl}`);
                            return _buildUprotDeepLink(manualUrl, useProxyStream, type, id, season, episode, source);
                        }
                        log("UPROT: retry dopo solve diretto/manuale");
                        continue;
                    }
                }

                if (/\/msfld\//i.test(current)) {
                    let episodeUrl = _findUprotFolderEpisodeUrl(res.text, season, episode, current);
                    if (!episodeUrl) throw new Error(`UPROT: episodio S${season}E${String(parseInt(episode, 10) || 0).padStart(2, "0")} non trovato nella folder`);
                    if (episodeUrl.includes("/msfi/")) {
                        episodeUrl = episodeUrl.replace("/msfi/", "/msei/");
                    }
                    log(`UPROT: folder episode ${episodeUrl}`);
                    referer = current;
                    current = _uprotBypassUrl(episodeUrl);
                    continue;
                }

                const m3u8 = _findM3u8(res.text);
                if (m3u8) {
                    log(`UPROT: m3u8 ${m3u8}`);
                    return _buildUprotDeepLink(m3u8, useProxyStream, type, id, season, episode, source);
                }

                const next = _findNextUprotUrl(res.text, current);
                if (!next || next === current) break;
                referer = current;
                current = next;
            }
            throw new Error("UPROT: maxstream m3u8 not found");
        }

        // ---------------------------------------------------------------
        // e_au.js — AnimeUnity (animeunity.cx) -> vixcloud.cc
        // ---------------------------------------------------------------
        const AU_BASE = "https://animeunity.cx";
        const KITSU_META_MANIFEST = "https://anime-kitsu.strem.fun/manifest.json";

        function _splitUrl(absUrl) {
            const u = new URL(absUrl);
            return { origin: u.origin, pathAndQuery: u.pathname + u.search };
        }

        function _extractMasterPlaylist(html, embedUrlObj) {
            let token = null;
            let expires = null;
            let asn = null;
            let playlistUrl = null;

            // 1. Search in masterPlaylist scope (up to 3000 chars after masterPlaylist)
            const mpIdx = html.indexOf("masterPlaylist");
            const mpScope = mpIdx !== -1 ? html.slice(mpIdx, mpIdx + 3000) : html;

            // 1a. Extract url from masterPlaylist
            const uM = mpScope.match(/url\s*:\s*['"]([^'"]+)['"]/i);
            if (uM) playlistUrl = uM[1].replace(/\\/g, "");

            // 1b. Extract params: { ... }
            const paramsM = mpScope.match(/params\s*:\s*\{([\s\S]*?)\}/i);
            const searchScope = paramsM ? paramsM[1] : mpScope;

            const tM = searchScope.match(/['"]?token['"]?\s*:\s*['"]([^'"]+)['"]/i);
            if (tM) token = tM[1];

            const eM = searchScope.match(/['"]?expires['"]?\s*:\s*['"]?(\d+)['"]?/i);
            if (eM) expires = eM[1];

            const aM = searchScope.match(/['"]?asn['"]?\s*:\s*['"]([^'"]*)['"]/i);
            if (aM) asn = aM[1];

            // 2. Global fallbacks if not found in masterPlaylist
            if (!token) {
                const tFallback = html.match(/['"]token['"]\s*:\s*['"]([a-f0-9]{32})['"]/i)
                    || html.match(/['"]token['"]\s*:\s*['"]([^'"]+)['"]/i);
                if (tFallback) token = tFallback[1];
            }
            if (!expires) {
                const eFallback = html.match(/['"]expires['"]\s*:\s*['"]?(\d+)['"]?/i);
                if (eFallback) expires = eFallback[1];
            }
            if (!asn) {
                const aFallback = html.match(/['"]asn['"]\s*:\s*['"]([^'"]*)['"]/i);
                if (aFallback) asn = aFallback[1];
            }
            if (!playlistUrl) {
                const uFallback = html.match(/url\s*:\s*['"](https?:[^'"]*\/playlist\/[^'"]+)['"]/i)
                    || html.match(/url\s*:\s*['"](\/[^'"]*playlist\/[^'"]+)['"]/i);
                if (uFallback) playlistUrl = uFallback[1].replace(/\\/g, "");
            }
            if (!playlistUrl) {
                const vM = embedUrlObj.pathname.match(/\/embed\/(\d+)/);
                if (vM) playlistUrl = `${embedUrlObj.origin}/playlist/${vM[1]}`;
            }

            if (!expires) {
                expires = embedUrlObj.searchParams.get("expires") || "";
            }
            if (!asn) {
                asn = embedUrlObj.searchParams.get("asn") || "";
            }

            if (!token || !expires || !playlistUrl) {
                throw new Error(`AU: masterPlaylist extraction failed (token=${!!token} expires=${!!expires} url=${!!playlistUrl} htmlLen=${html.length})`);
            }

            if (playlistUrl.startsWith("//")) {
                playlistUrl = embedUrlObj.protocol + playlistUrl;
            } else if (playlistUrl.startsWith("/")) {
                playlistUrl = embedUrlObj.origin + playlistUrl;
            }

            const fhd = /canPlayFHD\s*=\s*true/i.test(html) || embedUrlObj.searchParams.get("canPlayFHD") === "1";

            let base = playlistUrl;
            const qIdx = base.indexOf("?");
            let queryPart = "";
            if (qIdx !== -1) {
                queryPart = base.slice(qIdx + 1);
                base = base.slice(0, qIdx);
            }
            if (!base.endsWith(".m3u8")) {
                base += ".m3u8";
            }

            const qParams = new URLSearchParams(queryPart);
            qParams.set("token", token);
            qParams.set("expires", expires);
            if (asn) qParams.set("asn", asn);
            if (fhd) qParams.set("h", "1");

            return `${base}?${qParams.toString()}`;
        }

        async function _fetchAuPage(pathOrUrl) {
            const abs = pathOrUrl.startsWith("http") ? pathOrUrl : (AU_BASE + pathOrUrl);
            const { origin, pathAndQuery } = _splitUrl(abs);
            const auHeaders = {
                ...HEADERS,
                "Referer": AU_BASE + "/",
                "Origin": AU_BASE
            };
            const r = await fetch(buildProxyUrl(origin, pathAndQuery, auHeaders));
            if (!r.ok) throw new Error(`AU page status ${r.status}`);
            return await r.text();
        }

        function _decodeEntities(s) {
            if (!s) return s;
            return s
                .replace(/&quot;/g, '"')
                .replace(/&#0?34;/g, '"')
                .replace(/&#0?39;/g, "'")
                .replace(/&apos;/g, "'")
                .replace(/&lt;/g, "<")
                .replace(/&gt;/g, ">")
                .replace(/&amp;/g, "&");
        }

        function _extractTagAttr(html, tag, attr) {
            const re = new RegExp(`<${tag}\\b[^>]*\\b${attr}=(?:"([^"]*)"|'([^']*)')`, "i");
            const m = html.match(re);
            if (!m) return null;
            return _decodeEntities(m[1] || m[2] || "");
        }

        function _parseDataPage(html) {
            if (!html) return null;
            const m = html.match(/data-page=(["'])([\s\S]*?)\1/);
            if (!m) return null;
            try {
                return JSON.parse(_decodeEntities(m[2]));
            } catch (e) {
                return null;
            }
        }

        async function extractAu({ path, ep, provider, ext_id }) {
            const params = getParams();
            const maxRes = params.max === "1" || params.max === "true";
            const episode = parseInt(ep) || 1;
            const prov = provider || "kitsu";
            const eid = ext_id || "";
            const animePath = path.startsWith("http") ? new URL(path).pathname + new URL(path).search : path;
            const isIta = /(?:^|[-_/])ita(?:[-_/]|$)/i.test(animePath);

            log(`AU: GET ${animePath}`);
            const html = await _fetchAuPage(animePath);
            log(`AU: page bytes=${html.length}`);

            let embedUrl = null;

            // Strategy 1: Modern AnimeUnity (Inertia data-page JSON with vixcloud player)
            const dataPage = _parseDataPage(html);
            if (dataPage && dataPage.props) {
                log(`AU: detected Inertia data-page`);
                const props = dataPage.props;
                const animeData = props.anime || {};
                const animeId = animeData.id;
                const animeSlug = animeData.slug || "";
                const loadedEpisodes = props.loadedEpisodes || {};
                let episodeList = Array.isArray(loadedEpisodes.episodes) ? loadedEpisodes.episodes : [];
                log(`AU: initial episodes count=${episodeList.length} (total=${loadedEpisodes.total})`);

                let targetEpObj = episodeList.find(e => parseFloat(String(e.number || "")) === episode);

                // If episode not in initial batch (e.g. series > 120 episodes), fetch from API pagination
                if (!targetEpObj && animeId && loadedEpisodes.total > 0) {
                    const tabSize = loadedEpisodes.tab_size || 120;
                    const offset = Math.floor((episode - 1) / tabSize) * tabSize + 1;
                    const apiPath = `/api/anime/${animeId}/episodes?start=${offset}`;
                    log(`AU: fetching episodes chunk: ${apiPath}`);
                    try {
                        const apiHeaders = {
                            ...HEADERS,
                            "Accept": "application/json",
                            "Referer": AU_BASE + animePath
                        };
                        const { origin, pathAndQuery } = _splitUrl(AU_BASE + apiPath);
                        const rChunk = await fetch(buildProxyUrl(origin, pathAndQuery, apiHeaders));
                        if (rChunk.ok) {
                            const chunkData = await rChunk.json();
                            const chunkList = Array.isArray(chunkData.episodes) ? chunkData.episodes : [];
                            log(`AU: fetched chunk episodes count=${chunkList.length}`);
                            targetEpObj = chunkList.find(e => parseFloat(String(e.number || "")) === episode);
                        } else {
                            log(`AU: chunk fetch status=${rChunk.status}`);
                        }
                    } catch (err) {
                        log(`AU: chunk fetch error: ${err.message}`);
                    }
                }

                if (!targetEpObj) {
                    throw new Error(`AU: episode ${episode} not found in anime ${animeId || animePath}`);
                }

                // Pick appropriate video based on language (ITA vs SUB/JPN)
                const videos = Array.isArray(targetEpObj.videos) ? targetEpObj.videos : [];
                let chosenVideo = null;
                if (isIta) {
                    chosenVideo = videos.find(v => String(v.language || "").toLowerCase() === "ita") || videos[0];
                } else {
                    chosenVideo = videos.find(v => String(v.language || "").toLowerCase() === "jpn" || String(v.language || "").toLowerCase() === "sub") || videos[0];
                }

                if (!chosenVideo) {
                    throw new Error(`AU: no video stream found for episode ${episode} (${isIta ? "ITA" : "SUB"})`);
                }

                log(`AU: chosen video id=${chosenVideo.id} lang=${chosenVideo.language} scws_id=${chosenVideo.scws_id}`);

                // Fetch episode page to get embedUrl: /anime/{id}-{slug}/{videoId}
                const slugPart = animeSlug ? `-${animeSlug}` : "";
                const epPagePath = `/anime/${animeId}${slugPart}/${chosenVideo.id}`;
                log(`AU: GET episode page ${epPagePath}`);
                const epHtml = await _fetchAuPage(epPagePath);

                const epDataPage = _parseDataPage(epHtml);
                if (epDataPage?.props?.embedUrl) {
                    embedUrl = epDataPage.props.embedUrl;
                }

                if (!embedUrl) {
                    const iframeM = epHtml.match(/<iframe[^>]*\bsrc=(?:"([^"]*vixcloud[^"]*)"|'([^']*vixcloud[^']*)')/i)
                        || epHtml.match(/<div[^>]*data-original-tag="iframe"[^>]*\bsrc=(?:"([^"]*vixcloud[^"]*)"|'([^']*vixcloud[^']*)')/i)
                        || epHtml.match(/\bsrc=(?:"([^"]*vixcloud\.[a-z]{2,4}\/embed\/[^"]*)"|'([^']*vixcloud\.[a-z]{2,4}\/embed\/[^']*)')/i);
                    embedUrl = iframeM ? _decodeEntities(iframeM[1] || iframeM[2] || "") : null;
                }

                if (!embedUrl) {
                    const directEmbedM = epHtml.match(/https?:\/\/[a-zA-Z0-9.-]*vixcloud\.[a-z]{2,4}\/embed\/[^\s"'<>]+/i);
                    if (directEmbedM) embedUrl = directEmbedM[0].replace(/&amp;/g, "&");
                }
            } else {
                // Strategy 2: Legacy fallback (<video-player> tag)
                const hasVp = /<video-player\b/i.test(html);
                log(`AU: has legacy video-player tag=${hasVp}`);
                if (!hasVp) {
                    const head = html.slice(0, 160).replace(/\s+/g, " ");
                    throw new Error(`AU: neither data-page nor video-player tag found in HTML (len=${html.length} head='${head}')`);
                }

                let target = null;
                const episodesAttr = _extractTagAttr(html, "video-player", "episodes") || "[]";
                let parsed = [];
                try {
                    parsed = JSON.parse(episodesAttr);
                } catch (e) {
                    log(`AU: episodes parse fail (attr len=${episodesAttr.length})`);
                }
                log(`AU: legacy parsed episodes count=${parsed.length}`);

                target = parsed.find(e => parseFloat(String(e.number || "")) === episode);
                if (!target && parsed.length === 1) {
                    embedUrl = parsed[0].embed_url || null;
                }

                if (!target && !embedUrl) {
                    let animeId = null;
                    const animeAttr = _extractTagAttr(html, "video-player", "anime");
                    if (animeAttr) {
                        try {
                            const animeData = JSON.parse(animeAttr);
                            if (animeData && animeData.id) animeId = String(animeData.id);
                        } catch (_) { }
                    }
                    if (!animeId) {
                        const m = (AU_BASE + animePath).match(/\/anime\/(\d+)/i);
                        if (m) animeId = m[1];
                    }
                    if (!animeId) throw new Error("AU: anime id not found");

                    const startRange = Math.floor((episode - 1) / 120) * 120 + 1;
                    const endRange = startRange + 119;
                    const infoPath = `/info_api/${animeId}/1?start_range=${startRange}&end_range=${endRange}`;
                    log(`AU: legacy info_api ${infoPath}`);
                    const infoHeaders = { ...HEADERS, "X-Requested-With": "XMLHttpRequest", "Accept": "application/json" };
                    const r2 = await fetch(buildProxyUrl(AU_BASE, infoPath, infoHeaders));
                    if (!r2.ok) throw new Error(`AU info_api status ${r2.status}`);
                    const info = await r2.json();
                    const rows = Array.isArray(info.episodes) ? info.episodes : [];
                    target = rows.find(e => parseFloat(String(e.number || "")) === episode);
                    if (!target || !target.id) throw new Error(`AU: ep ${episode} not in range ${startRange}-${endRange}`);
                }

                if (!embedUrl && target) {
                    const epPath = animePath + "/" + target.id;
                    log(`AU: GET ${epPath}`);
                    const epHtml = await _fetchAuPage(epPath);
                    embedUrl = _extractTagAttr(epHtml, "video-player", "embed_url");
                    if (!embedUrl) {
                        const iframeM = epHtml.match(/<iframe[^>]*\bsrc=(?:"([^"]*vixcloud[^"]*)"|'([^']*vixcloud[^']*)')/i);
                        embedUrl = iframeM ? _decodeEntities(iframeM[1] || iframeM[2] || "") : null;
                    }
                }
            }

            if (!embedUrl) throw new Error("AU: embed_url not found");
            if (!embedUrl.startsWith("http")) embedUrl = AU_BASE + embedUrl;

            log(`AU: embed ${embedUrl}`);
            const embedUrlObj = new URL(embedUrl);
            const auEmbedHeaders = {
                ...HEADERS,
                "Referer": AU_BASE + "/",
                "Origin": AU_BASE
            };
            const embedFetchUrl = buildProxyUrl(embedUrlObj.origin, embedUrlObj.pathname + embedUrlObj.search, auEmbedHeaders);
            const r3 = await fetch(embedFetchUrl);
            if (!r3.ok) throw new Error(`AU embed fetch status ${r3.status}`);
            const embedHtml = await r3.text();

            const finalUrl = _extractMasterPlaylist(embedHtml, embedUrlObj);
            log(`AU: m3u8 ${finalUrl}`);

            let streamObj;
            const auProxyHeaders = {
                request: {
                    "User-Agent": HEADERS["User-Agent"],
                    "Accept": "*/*",
                    "Accept-Language": "it-IT,it;q=0.9,en-US;q=0.8,en;q=0.7",
                    "Referer": embedUrlObj.origin + "/",
                    "Origin": embedUrlObj.origin
                }
            };
            if (maxRes) {
                const auReqHeaders = {
                    ...HEADERS,
                    "Referer": embedUrlObj.origin + "/",
                    "Origin": embedUrlObj.origin
                };
                const cachedUrl = await buildHighestVariantStreamUrl(finalUrl, "AU", auReqHeaders);
                streamObj = {
                    name: "AnimeUnity 1080",
                    url: cachedUrl,
                    behaviorHints: {
                        notWebReady: true,
                        proxyHeaders: auProxyHeaders
                    }
                };
            } else {
                streamObj = {
                    name: "AnimeUnity",
                    url: finalUrl,
                    behaviorHints: {
                        notWebReady: true,
                        proxyHeaders: auProxyHeaders
                    }
                };
            }
            let dlType = "series";
            let dlId, dlVideoId, dlOpts;
            if (prov === "kitsu") {
                dlId = `kitsu:${eid}`;
                dlVideoId = `${dlId}:${episode}`;
                dlOpts = { metaManifest: KITSU_META_MANIFEST, videoId: dlVideoId };
            } else {
                // imdb / tmdb → use the original meta ID (e.g. "tt1234567" or "tt1234567:1:5")
                dlId = eid;
                dlVideoId = `${dlId}:1:${episode}`;
                dlOpts = { videoId: dlVideoId };
            }
            return buildStremioDeepLink(streamObj, dlType, dlId, 1, episode, dlOpts);
        }

        // ---------------------------------------------------------------
        // e_clicka.js — Clicka.cc / Safego.cc -> Turbovid / Deltabit / MixDrop
        // Stesso modello di Uprot: tutto browser-side via Stremio local proxy.
        // ---------------------------------------------------------------
        const TURBOVID_HOSTS = [
            "turbovid.me", "turboviplay.com", "emturbovid.com", "tuborstb.co",
            "javggvideo.xyz", "stbturbo.xyz", "turbovidhls.com"
        ];

        const _DELTABIT_ID_BLACKLIST = /^(?:images|css|js|fonts|api|admin|login|signup|register|tos|privacy|contact|favicon)/i;

        function _findTurbovidUrl(text) {
            const hostRe = TURBOVID_HOSTS.map(h => h.replace(/\./g, "\\.")).join("|");
            const re = new RegExp(`https?://(?:[a-z0-9.-]+\\.)?(?:${hostRe})/([A-Za-z0-9]{6,})`, "gi");
            const matches = [...text.matchAll(re)];
            for (const m of matches) {
                const slug = m[1];
                if (_DELTABIT_ID_BLACKLIST.test(slug)) continue;
                if (/\.(?:png|jpg|jpeg|gif|webp|svg|ico|css|js|woff|ttf)$/i.test(m[0])) continue;
                return m[0];
            }
            const ifr = text.match(/<iframe[^>]+src=["']([^"']+)["']/i);
            if (ifr && TURBOVID_HOSTS.some(h => ifr[1].toLowerCase().includes(h))) return ifr[1];
            return null;
        }

        function _findClickaAdeltaUrl(text) {
            // Dopo la risoluzione del captcha, Safego ritorna una pagina contenente un <a href="...">Proceed to video</a>
            //   - clicka.cc/adelta/{id}  -> Deltabit (302 a deltabit.co)
            //   - clicka.cc/tva/{id}     -> Turbovid (302 a turbovid.me)
            //   - mixdrop.vip/emb/{id}   -> MixDrop diretto (no clicka intermediario)
            const m = text.match(/https?:\/\/clicka\.cc\/(?:adelta|tva|amix)\/[^"'<>\s]+/i);
            return m ? m[0] : null;
        }

        function _findDeltabitUrl(text) {
            const re = /https?:\/\/(?:[a-z0-9.-]+\.)?deltabit\.[a-z]+\/([A-Za-z0-9]{6,})/gi;
            const matches = [...text.matchAll(re)];
            for (const m of matches) {
                const slug = m[1];
                if (_DELTABIT_ID_BLACKLIST.test(slug)) continue;
                if (/\.(?:png|jpg|jpeg|gif|webp|svg|ico|css|js|woff|ttf)$/i.test(m[0])) continue;
                return m[0];
            }
            const ifr = text.match(/<iframe[^>]+src=["']([^"']+)["']/i);
            if (ifr && /deltabit/i.test(ifr[1]) && !/\.(?:png|jpg|jpeg|gif|webp|svg|ico|css|js)$/i.test(ifr[1])) {
                return ifr[1];
            }
            return null;
        }

        function _findMixdropFromText(text) {
            // Pattern moderno: mixdrop.vip/emb/{id} oppure /e/, /f/, /embed/
            const m = text.match(/https?:\/\/(?:[a-z0-9.-]+\.)?(?:mixdrop|m1?xdrop|miixdrop|mxdrop)[a-z0-9.\-]*\/(?:e|f|emb|embed)\/([A-Za-z0-9]+)/i);
            if (!m) return null;
            try {
                const u = new URL(m[0]);
                return { host: u.host, id: m[1] };
            } catch (e) { return null; }
        }

        let clickaCookies = {};
        let clickaSessionId = null;

        async function _clickaLoadCookies() {
            try {
                const r = await fetch(`${HOST_URL}/clicka-state`, { method: "GET" });
                if (r.ok) {
                    const data = await r.json();
                    if (data && data.cookies && typeof data.cookies === "object") {
                        clickaCookies = { ...data.cookies };
                        return;
                    }
                }
            } catch (e) { }
            clickaCookies = {};
        }

        async function _saveClickaCookies(cookies) {
            if (!cookies || typeof cookies !== "object") return;
            const incoming = {};
            for (const [k, v] of Object.entries(cookies)) {
                if (k && v) incoming[k] = v;
            }
            if (!Object.keys(incoming).length) return;
            clickaCookies = { ...clickaCookies, ...incoming };
            try {
                await fetch(`${HOST_URL}/clicka-state`, {
                    method: "POST",
                    headers: { "Content-Type": "application/json" },
                    body: JSON.stringify({ cookies: incoming })
                });
            } catch (e) { }
        }

        function _clickaCookieHeader() {
            return Object.entries(clickaCookies)
                .filter(([k, v]) => k && v)
                .map(([k, v]) => `${k}=${v}`)
                .join("; ");
        }

        async function callClickaProxy(url, method = "GET", headers = {}, data = null) {
            log(`CLICKA: -> POST /vps-proxy (session=${clickaSessionId}) with cookies=${JSON.stringify(clickaCookies)}`);
            const r = await fetch(`${HOST_URL}/vps-proxy`, {
                method: "POST",
                headers: { "Content-Type": "application/json" },
                body: JSON.stringify({ url, method, headers, cookies: clickaCookies, data, session_id: clickaSessionId })
            });
            if (!r.ok) throw new Error(`vps-proxy failed status=${r.status}`);
            const res = await r.json();
            log(`CLICKA: <- /vps-proxy resp status=${res.status} cookies=${JSON.stringify(res.cookies)}`);
            if (res.cookies) await _saveClickaCookies(res.cookies);
            return res;
        }

        async function _clickaFetchAbs(absUrl, referer = "https://eurostreamings.boats/") {
            const h = { ...HEADERS, "Referer": referer, "Accept": "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8" };
            log(`CLICKA: VPS-Proxy GET ${absUrl}`);
            const res = await callClickaProxy(absUrl, "GET", h, null);
            return { ok: res.status === 200, status: res.status, text: res.text, url: res.url || absUrl };
        }

        async function _clickaPostAbs(absUrl, formData, referer = "https://eurostreamings.boats/") {
            const h = {
                "User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/144.0.0.0 Safari/537.36",
                "Accept": "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8",
                "Accept-Language": "it-IT,it;q=0.9,en-US;q=0.8,en;q=0.7",
                "Content-Type": "application/x-www-form-urlencoded",
                "Origin": new URL(absUrl).origin,
                "Referer": referer
            };
            const dataObj = {};
            for (const [k, v] of formData.entries()) {
                dataObj[k] = v;
            }
            log(`CLICKA: VPS-Proxy POST ${absUrl}`);
            const res = await callClickaProxy(absUrl, "POST", h, dataObj);
            return { ok: res.status === 200, status: res.status, text: res.text, url: res.url || absUrl };
        }

        async function _ocrCaptcha(imageSrc) {
            try {
                const r = await fetch(`${HOST_URL}/captcha-ocr`, {
                    method: "POST",
                    headers: { "Content-Type": "application/json" },
                    body: JSON.stringify({ image: imageSrc })
                });
                if (!r.ok) {
                    log(`CAPTCHA-OCR: status=${r.status}`);
                    return null;
                }
                const data = await r.json();
                if (data && data.ok && data.guess) {
                    log(`CAPTCHA-OCR: guess=${data.guess} candidates=${(data.candidates || []).join(",")}`);
                    return String(data.guess).replace(/\D/g, "");
                }
                log(`CAPTCHA-OCR: failed ${data && data.error ? data.error : "unknown"}`);
            } catch (e) {
                log(`CAPTCHA-OCR: error ${e.message}`);
            }
            return null;
        }

        async function _clickaSolveCaptchas(initialText, initialUrl) {
            let current = initialUrl;
            let text = initialText;
            for (let attempt = 1; attempt <= 4; attempt++) {
                if (!_hasCaptcha(text)) {
                    _setCaptchaLoading();
                    return { text, url: current };
                }
                const imageSrc = _captchaImageSrc(text);
                if (!imageSrc) throw new Error("CLICKA: captcha image not found");
                const ocrGuess = attempt <= 2 ? await _ocrCaptcha(imageSrc) : null;
                const guess = ocrGuess || await promptCaptcha(imageSrc, attempt);
                log(`CLICKA: captcha source=${ocrGuess ? "ocr" : "manual"}`);
                const parsedForm = _findCaptchaForm(text, current, guess);
                const captchaForm = parsedForm ? parsedForm.data : _formDataFromInputs(text, guess);
                const postTarget = parsedForm ? parsedForm.action : current;
                log(`CLICKA: captcha fields=${_safeFormKeys(captchaForm)}`);
                log(`CLICKA: POST captcha attempt=${attempt} url=${postTarget}`);
                const postRes = await _clickaPostAbs(postTarget, captchaForm, current);
                log(`CLICKA: captcha status=${postRes.status} bytes=${postRes.text.length}`);
                text = postRes.text;
                current = postTarget;
            }
            throw new Error("CLICKA: captcha non risolto");
        }

        async function extractClicka({ u, kind = "tv", id, type = "series", season = 0, episode = 0, source = "EuroStreaming" }) {
            const startUrl = decodeUrlSafeB64(u).trim();
            const variant = (kind || "tv").toLowerCase();
            log(`CLICKA: start ${startUrl} kind=${variant}`);

            clickaSessionId = "clicka_" + Math.random().toString(36).substring(2) + "_" + Date.now();
            await _clickaLoadCookies();
            log(`CLICKA: cookie state keys=${Object.keys(clickaCookies).join(",") || "none"}`);

            let current = startUrl;
            let referer = "https://eurostreamings.boats/";
            for (let hop = 0; hop < 6; hop++) {
                // Host che NON devono mai passare dal VPS proxy: video CDN + redirector
                // che firmano la sessione sull'IP del primo hit (Deltabit, Turbovid,
                // clicka adelta/tva/amix). Su questi facciamo SOLO fetch client.
                const _curHost = (() => { try { return new URL(current).host.toLowerCase(); } catch (e) { return ""; } })();
                const _curPath = (() => { try { return new URL(current).pathname.toLowerCase(); } catch (e) { return ""; } })();
                const isDeltabit = /(^|\.)deltabit\./.test(_curHost);
                const isTurbovid = TURBOVID_HOSTS.some(h => _curHost.endsWith(h));
                const isClickaRedirector = _curHost === "clicka.cc" && /^\/(adelta|tva|amix)\//.test(_curPath);
                if (isClickaRedirector) {
                    log(`CLICKA: redirector ${current} -> client follow (no VPS)`);
                    let followed = null;
                    let success = false;
                    try {
                        followed = await _clientFollow(current, referer);
                        log(`CLICKA: client-followed -> ${followed.url} status=${followed.status}`);
                        if (followed.url && followed.url !== current) {
                            success = true;
                        } else {
                            log(`CLICKA: client follow non ha estratto URL upstream (probabile blocco SNI)`);
                        }
                    } catch (e) {
                        log(`CLICKA: client follow failed: ${e.message}`);
                    }
                    if (!success) {
                        log(`CLICKA: trying VPS fallback follow`);
                        try {
                            followed = await _vpsFollow(current, referer);
                            log(`CLICKA: VPS-followed -> ${followed.url}`);
                            if (followed.url && followed.url !== current) {
                                success = true;
                            }
                        } catch (vpsErr) {
                            log(`CLICKA: VPS follow failed: ${vpsErr.message}`);
                        }
                    }
                    if (success && followed && followed.url) {
                        referer = current;
                        current = followed.url;
                        continue;
                    } else {
                        break;
                    }
                }
                if (isDeltabit && variant === "delta") {
                    // Prova 1: Stremio Local Proxy (user IP)
                    if (stremioProxyOk) {
                        log(`CLICKA: deltabit page ${current} -> client extractor (Local Proxy)`);
                        try {
                            const finalVideo = await _extractDeltabitOrTurbovidClient(current, "Deltabit");
                            log(`CLICKA: deltabit final mp4 ${finalVideo.url}`);
                            const streamObj = {
                                name: `${source || "EuroStreaming"} Deltabit`,
                                url: finalVideo.url,
                                behaviorHints: {
                                    notWebReady: true,
                                    proxyHeaders: { request: finalVideo.headers }
                                }
                            };
                            return buildStremioDeepLink(streamObj, type, id, parseInt(season) || 0, parseInt(episode) || 0);
                        } catch (e) {
                            log(`CLICKA: deltabit Local Proxy failed: ${e.message}, fallback to Webshare`);
                        }
                    }
                    // Prova 2: VPS Proxy (Webshare)
                    log(`CLICKA: deltabit page ${current} -> client extractor (Webshare VPS)`);
                    try {
                        const finalVideo = await _extractDeltabitOrTurbovidClient(current, "Deltabit", true);
                        log(`CLICKA: deltabit final mp4 (Webshare) ${finalVideo.url}`);
                        const streamObj = {
                            name: `${source || "EuroStreaming"} Deltabit`,
                            url: finalVideo.url,
                            behaviorHints: {
                                notWebReady: true,
                                proxyHeaders: { request: finalVideo.headers }
                            }
                        };
                        return buildStremioDeepLink(streamObj, type, id, parseInt(season) || 0, parseInt(episode) || 0);
                    } catch (e2) {
                        log(`CLICKA: deltabit Webshare also failed: ${e2.message}`);
                        throw e2;
                    }
                }
                if (isTurbovid && variant === "tv") {
                    log(`CLICKA: turbovid page ${current} -> client extractor (user IP)`);
                    try {
                        const finalVideo = await _extractDeltabitOrTurbovidClient(current, "Turbovid");
                        log(`CLICKA: turbovid final m3u8/mp4 ${finalVideo.url}`);
                        const streamObj = {
                            name: `${source || "EuroStreaming"} Turbovid`,
                            url: finalVideo.url,
                            behaviorHints: {
                                notWebReady: true,
                                proxyHeaders: { request: finalVideo.headers }
                            }
                        };
                        return buildStremioDeepLink(streamObj, type, id, parseInt(season) || 0, parseInt(episode) || 0);
                    } catch (e) {
                        log(`CLICKA: turbovid extract failed: ${e.message}`);
                        throw e;
                    }
                }

                log(`CLICKA: GET ${current}`);
                const res = await _clickaFetchAbs(current, referer);
                log(`CLICKA: status=${res.status} bytes=${res.text.length} final-url=${res.url}`);
                let text = res.text;
                // Aggiorna current con l'URL finale post-redirect (curl_cffi follow 302).
                const finalUrl = res.url || current;

                if (_hasCaptcha(text)) {
                    const solved = await _clickaSolveCaptchas(text, res.url);
                    text = solved.text;
                    current = solved.url;
                } else {
                    current = finalUrl;
                }

                // PRIORITA' 1: se Safego appena sbloccato contiene un link "Proceed to video"
                // -> clicka.cc/adelta/{id} o /tva/{id} o mixdrop.vip/emb/{id} -> seguilo.
                // Questo controllo PRIMA di ogni altro pattern per evitare di prendere
                // il favicon o asset di deltabit dentro la pagina Safego.
                const adelta = _findClickaAdeltaUrl(text);
                if (adelta && adelta !== current) {
                    log(`CLICKA: proceed-to-video ${adelta}`);
                    referer = current;
                    current = adelta;
                    continue;
                }

                // PRIORITA' 2: variant mix puo' bypassare la fase adelta perche'
                // safego linka direttamente a mixdrop.vip/emb/{id}
                if (variant === "mix") {
                    const mx = _findMixdropFromText(text);
                    if (mx) {
                        return await extractMd({
                            md_id: mx.id,
                            md_host: mx.host,
                            id,
                            type,
                            season,
                            episode,
                            source: source || "EuroStreaming",
                        });
                    }
                }

                // PRIORITA' 3: pagine embed Deltabit/Turbovid ora vengono gestite
                // IN CIMA al loop (early branch) per evitare qualsiasi GET via VPS
                // sull'host video (Deltabit/Turbovid + clicka adelta/tva legano la
                // sessione/cookie al primo IP che fa hit; il VPS rovinerebbe la
                // sessione utente).

                // PRIORITA' 4: m3u8 inline (caso raro)
                const m3u8 = _findM3u8(text);
                if (m3u8) {
                    log(`CLICKA: m3u8 ${m3u8}`);
                    const streamObj = {
                        name: source || "EuroStreaming",
                        url: m3u8,
                        behaviorHints: {
                            notWebReady: true,
                            proxyHeaders: {
                                request: {
                                    "User-Agent": HEADERS["User-Agent"],
                                    "Accept": "*/*",
                                    "Referer": "https://safego.cc/"
                                }
                            }
                        }
                    };
                    return buildStremioDeepLink(streamObj, type, id, parseInt(season) || 0, parseInt(episode) || 0);
                }

                const next = _findNextUprotUrl(text, current);
                if (!next || next === current) break;
                referer = current;
                current = next;
            }
            throw new Error(`CLICKA: nessun link finale trovato (kind=${variant})`);
        }

        // ---------------------------------------------------------------
        // Regex unico per source mp4/m3u8 (Deltabit/Turbovid e fallback m3u8 inline)
        // ---------------------------------------------------------------
        function _findDeltabitOrTurbovidSource(text) {
            const patterns = [
                /sources\s*:\s*\[\s*["']([^"']+\.(?:mp4|m3u8)[^"']*)["']/i,
                /sources\s*:\s*\[\s*\{\s*(?:file|src|url)\s*:\s*["']([^"']+\.(?:mp4|m3u8)[^"']*)["']/i,
                /(?:file|src|url)\s*[:=]\s*["'](https?:\/\/[^"']+\.(?:mp4|m3u8)[^"']*)["']/i,
                /["'](https?:\/\/[^"']+\.(?:mp4|m3u8)[^"']*)["']/i
            ];
            for (const re of patterns) {
                const m = text.match(re);
                if (m && m[1]) return m[1].replace(/\\\//g, "/").replace(/\\/g, "");
            }
            return null;
        }

        // ---------------------------------------------------------------
        // _clientFollow(absUrl, referer)
        // GET via Stremio local proxy (IP utente). Il fetch ritorna r.url puntato al
        // local proxy, quindi NON possiamo usarlo per scoprire l'URL upstream finale
        // post-302. In compenso il local proxy segue i redirect e ci consegna il body
        // della pagina finale, da cui ricaviamo l'URL deltabit/turbovid reale.
        //
        // IMPORTANTE: il body di deltabit.co contiene MOLTI link tipo
        // https://deltabit.co/images/..., /css/..., /js/..., favicon, ecc.
        // Quindi NON possiamo fidarci della prima occorrenza generica:
        //   - cerchiamo SOLO link con id alfanumerico di 8+ caratteri (no /images,
        //     /css, /js, ...)
        //   - escludiamo path noti di asset
        // ---------------------------------------------------------------
        async function _vpsFollow(absUrl, referer) {
            const h = {
                "User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/144.0.0.0 Safari/537.36",
                "Accept": "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8",
                "Accept-Language": "it-IT,it;q=0.9,en-US;q=0.8,en;q=0.7",
                "Referer": referer || "https://safego.cc/"
            };
            log(`CLICKA: VPS-Proxy GET follow ${absUrl}`);
            const res = await callClickaProxy(absUrl, "GET", h, null);
            if (res.error) throw new Error(res.error);
            if (!res.url || res.url === absUrl) {
                const parsed = _findDeltabitUrl(res.text) || _findTurbovidUrl(res.text) || _findMixdropFromText(res.text);
                if (parsed) {
                    return { ok: true, url: typeof parsed === "string" ? parsed : `https://${parsed.host}/e/${parsed.id}` };
                }
            }
            return { ok: true, url: res.url };
        }

        async function _clientFollow(absUrl, referer) {
            const h = {
                "User-Agent": "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/136.0.0.0 Safari/537.36",
                "Accept": "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8",
                "Accept-Language": "en-US,en;q=0.8,it;q=0.7",
                "Accept-Encoding": "identity",
                "Referer": referer || "https://safego.cc/"
            };
            log(`CLICKA (Redirector): VPS-Proxy GET follow ${absUrl}`);
            const res = await callClickaProxy(absUrl, "GET", h, null);
            const text = res.text;
            const status = res.status;

            // Scopri l'URL upstream finale dal body o dal canonical/meta-refresh:
            //   - meta http-equiv="refresh" url=...
            //   - <link rel="canonical" href="https://deltabit.co/<id>">
            //   - form action="https://deltabit.co/<id>" (sempre presente in pagina deltabit)
            //   - iframe verso turbovid
            // Per deltabit accettiamo SOLO id alfanumerici 8+ caratteri (no /images, /css, ecc.)
            let finalUrl = null;
            const meta = text.match(/<meta[^>]+http-equiv=["']?refresh["']?[^>]+url=["']?([^"'>\s]+)/i);
            if (meta) finalUrl = meta[1];
            if (!finalUrl) {
                const can = text.match(/<link[^>]+rel=["']?canonical["']?[^>]+href=["']([^"']+)["']/i);
                if (can) finalUrl = can[1];
            }
            // Cerca form action che punta a deltabit.co/<id-alfanum> (la pagina embed
            // ha sempre un <form action="https://deltabit.co/<id>"> con op=download2)
            if (!finalUrl) {
                const fa = text.match(/<form[^>]+action=["'](https?:\/\/(?:[a-z0-9.-]+\.)?deltabit\.[a-z]+\/[A-Za-z0-9]{8,})["']/i);
                if (fa) {
                    const slug = fa[1].split("/").pop();
                    if (!_DELTABIT_ID_BLACKLIST.test(slug)) finalUrl = fa[1];
                }
            }
            // Pattern generico deltabit.co/<id> con filtro blacklist
            if (!finalUrl) {
                const matches = [...text.matchAll(/https?:\/\/(?:[a-z0-9.-]+\.)?deltabit\.[a-z]+\/([A-Za-z0-9]{8,})(?:[?#\s"'<>]|$)/gi)];
                for (const m of matches) {
                    if (_DELTABIT_ID_BLACKLIST.test(m[1])) continue;
                    // Esclude estensioni file statici
                    if (/\.(?:png|jpg|jpeg|gif|webp|svg|ico|css|js|woff|ttf)$/i.test(m[0])) continue;
                    finalUrl = m[0].replace(/[?#].*$/, "");
                    break;
                }
            }
            if (!finalUrl) {
                const hostRe = TURBOVID_HOSTS.map(h => h.replace(/\./g, "\\.")).join("|");
                const matches = [...text.matchAll(new RegExp(`https?://(?:[a-z0-9.-]+\\.)?(?:${hostRe})/([A-Za-z0-9]{6,})`, "gi"))];
                for (const m of matches) {
                    const slug = m[1];
                    if (_DELTABIT_ID_BLACKLIST.test(slug)) continue;
                    if (/\.(?:png|jpg|jpeg|gif|webp|svg|ico|css|js|woff|ttf)$/i.test(m[0])) continue;
                    finalUrl = m[0].replace(/[?#].*$/, "");
                    break;
                }
            }

            return { ok: status === 200, status: status, url: finalUrl || absUrl, text };
        }

        // ---------------------------------------------------------------
        // _extractDeltabitOrTurbovidClient(pageUrl, extractor)
        // MammaMia-style Deltabit/Turbovid extraction TUTTA BROWSER-SIDE,
        // via Stremio local proxy (IP utente, NON VPS). Niente Python, niente VPS.
        //
        // Flusso allineato a MammaMia/Src/API/extractors/deltabit.py:
        //  1) GET landing (Referer: safego.cc, UA Linux Chrome/136)
        //  2) Parse <input> form (op, fname, hash, id, usr_login, ...)
        //  3) imhuman = '' (Deltabit) / 'Proceed+to+video' (Turbovid)
        //  4) Sleep 2.5s (Deltabit) / 5s (Turbovid)
        //  5) POST form-encoded all'URL (Origin = scheme://host)
        //  6) Regex sources:["..."] o file:"..." o packed-eval unpack
        //
        // Restituisce: { url, headers } pronti per Stremio playback.
        // ---------------------------------------------------------------
        async function _fetchDeltabitClient(absUrl, headers, useVps = false) {
            if (useVps) {
                log(`CLICKA (Deltabit/Turbovid): VPS-Proxy GET landing ${absUrl}`);
                const res = await callClickaProxy(absUrl, "GET", headers, null);
                return { ok: res.status === 200, status: res.status, text: res.text, url: res.url || absUrl };
            } else {
                log(`CLICKA (Deltabit/Turbovid): GET landing via Stremio Local Proxy ${absUrl}`);
                const u = new URL(absUrl);
                const r = await fetch(buildProxyUrl(u.origin, u.pathname + u.search, headers), { credentials: "include" });
                const text = await r.text();
                return { ok: r.ok, status: r.status, text, url: absUrl };
            }
        }

        async function _postDeltabitClient(absUrl, formBody, headers, useVps = false) {
            if (useVps) {
                log(`CLICKA (Deltabit/Turbovid): VPS-Proxy POST form ${absUrl}`);
                const res = await callClickaProxy(absUrl, "POST", headers, formBody);
                return { ok: res.status === 200, status: res.status, text: res.text, url: res.url || absUrl };
            } else {
                log(`CLICKA (Deltabit/Turbovid): POST form via Stremio Local Proxy ${absUrl}`);
                const u = new URL(absUrl);
                const params = new URLSearchParams();
                for (const [k, v] of Object.entries(formBody)) {
                    params.set(k, v);
                }
                const r = await fetch(buildProxyUrl(u.origin, u.pathname + u.search, headers, "POST"), {
                    method: "POST",
                    headers: { "Content-Type": "application/x-www-form-urlencoded" },
                    body: params.toString(),
                    credentials: "include"
                });
                const text = await r.text();
                return { ok: r.ok, status: r.status, text, url: absUrl };
            }
        }

        async function _extractDeltabitOrTurbovidClient(pageUrl, extractor, forceVps = false) {
            const label = extractor.toUpperCase();
            const isTurbovid = extractor === "Turbovid";
            const useVps = forceVps || isTurbovid;
            const LINUX_UA = "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/136.0.0.0 Safari/537.36";

            const finalOrigin = new URL(pageUrl).origin;
            const playbackHeaders = () => {
                const h = {
                    "User-Agent": LINUX_UA,
                    "Accept": "*/*",
                    "Referer": pageUrl,
                    "Origin": finalOrigin
                };
                const cookieStr = _clickaCookieHeader();
                if (cookieStr) h["Cookie"] = cookieStr;
                return h;
            };

            const landingHeaders = {
                "User-Agent": LINUX_UA,
                "Accept": "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8",
                "Accept-Language": "en-US,en;q=0.8,it;q=0.7",
                "Accept-Encoding": "identity",
                "Referer": "https://safego.cc/"
            };

            // 1. Try extracting from the embed URL using the local proxy (runs on user's home IP)
            // This bypasses CORS and the POST request body stripping of Stremio local proxy,
            // generating a direct playback link that is not IP-locked.
            if (stremioProxyOk) {
                try {
                    const urlObj = new URL(pageUrl);
                    const pathParts = urlObj.pathname.split("/").filter(p => p);
                    if (pathParts.length > 0) {
                        const id = pathParts[pathParts.length - 1].replace(/\.html$/, "");
                        const embedPath = `/embed-${id}.html`;
                        log(`${label}: Trying local proxy GET embed URL: ${urlObj.origin}${embedPath}`);
                        const embedProxyUrl = buildProxyUrl(urlObj.origin, embedPath, landingHeaders);
                        const r = await fetch(embedProxyUrl, { credentials: "include" });
                        if (r.ok) {
                            const html = await r.text();
                            let source = _findDeltabitOrTurbovidSource(html);
                            if (!source) {
                                // Unpack packed JS if present (e.g. Turbovid)
                                const packerBlocks = html.match(/eval\(function\(p,a,c,k,e,d\)[\s\S]*?\}\([\s\S]*?\.split\(['"]\|['"]\)[\s\S]*?\)\s*\)/g) || [];
                                let combined = html;
                                for (const block of packerBlocks) {
                                    try {
                                        const unp = unpackPackedJs(block);
                                        if (unp) combined += "\n" + unp;
                                    } catch (e) {}
                                }
                                source = _findDeltabitOrTurbovidSource(combined);
                            }
                            if (source) {
                                log(`${label}: Extracted source via local proxy embed GET!`);
                                return { url: source, headers: playbackHeaders() };
                            } else {
                                log(`${label}: Source not found in embed HTML.`);
                            }
                        } else {
                            log(`${label}: Embed fetch returned status ${r.status}`);
                        }
                    }
                } catch (e) {
                    log(`${label}: Local proxy embed attempt failed: ${e.message}`);
                }
            }

            log(`${label}: GET landing ${pageUrl}`);
            const land = await _fetchDeltabitClient(pageUrl, landingHeaders, useVps);
            log(`${label}: landing status=${land.status} bytes=${land.text.length}`);
            if (land.status !== 200) throw new Error(`${label}: landing status ${land.status}`);

            let source = _findDeltabitOrTurbovidSource(land.text);
            if (source) {
                log(`${label}: inline source found`);
                return { url: source, headers: playbackHeaders() };
            }

            // Parse <input> form
            const formData = {};
            let im;
            const inputRe = /<input\b[^>]*>/gi;
            while ((im = inputRe.exec(land.text))) {
                const tag = im[0];
                const nameM = tag.match(/\bname=(?:"([^"]+)"|'([^']+)'|([^\s>]+))/i);
                if (!nameM) continue;
                const name = _decodeEntities(nameM[1] || nameM[2] || nameM[3] || "");
                const valueM = tag.match(/\bvalue=(?:"([^"]*)"|'([^']*)'|([^\s>]*))/i);
                const value = valueM ? _decodeEntities(valueM[1] || valueM[2] || valueM[3] || "") : "";
                if (name) formData[name] = value;
            }
            if (!formData.op) throw new Error(`${label}: form 'op' not found`);

            formData.imhuman = isTurbovid ? "Proceed+to+video" : "";
            formData.referer = pageUrl;
            const fname = formData.fname || "";
            log(`${label}: POST form fields=${Object.keys(formData).join(",")} fname=${fname}`);

            const sleepMs = 5000;
            log(`${label}: sleep ${sleepMs}ms before POST`);
            await new Promise(res => setTimeout(res, sleepMs));

            const postHeaders = {
                "User-Agent": LINUX_UA,
                "Accept": "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8",
                "Accept-Language": "en-US,en;q=0.8,it;q=0.7",
                "Accept-Encoding": "identity",
                "Content-Type": "application/x-www-form-urlencoded",
                "Origin": finalOrigin,
                "Referer": pageUrl
            };
            const post = await _postDeltabitClient(pageUrl, formData, postHeaders, useVps);
            log(`${label}: POST status=${post.status} bytes=${post.text.length}`);
            if (post.status !== 200) throw new Error(`${label}: POST status ${post.status}`);

            source = _findDeltabitOrTurbovidSource(post.text);
            if (!source) {
                // DEBUG: dump body markers per capire cosa torna realmente
                const markers = {
                    sources: post.text.indexOf("sources"),
                    file: post.text.indexOf("file:"),
                    mp4: post.text.indexOf(".mp4"),
                    m3u8: post.text.indexOf(".m3u8"),
                    clappr: post.text.indexOf("Clappr"),
                    cdn: post.text.indexOf("host-cdn"),
                    evalpacker: post.text.indexOf("eval(function")
                };
                log(`${label}: post-markers ${JSON.stringify(markers)}`);
                const around = (kw) => {
                    const i = post.text.indexOf(kw);
                    if (i < 0) return "";
                    return post.text.slice(Math.max(0, i - 80), i + 280).replace(/\s+/g, " ");
                };
                if (markers.sources >= 0) log(`${label}: snippet@sources ${around("sources")}`);
                else if (markers.mp4 >= 0) log(`${label}: snippet@mp4 ${around(".mp4")}`);
                else log(`${label}: head ${post.text.slice(0, 240).replace(/\s+/g, " ")}`);
                // Packed eval (Turbovid spesso, raramente Deltabit)
                const packerBlocks = post.text.match(/eval\(function\(p,a,c,k,e,d\)[\s\S]*?\}\([\s\S]*?\.split\(['"]\|['"]\)[\s\S]*?\)\s*\)/g) || [];
                let combined = post.text;
                for (const block of packerBlocks) {
                    try {
                        const unp = unpackPackedJs(block);
                        if (unp) combined += "\n" + unp;
                    } catch (e) { }
                }
                source = _findDeltabitOrTurbovidSource(combined);
            }
            if (!source) {
                // Retry GET dopo POST: alcuni mirror espongono il source solo dopo cookie set dal POST
                log(`${label}: source missing, retry GET landing`);
                const retry = await _fetchDeltabitClient(pageUrl, landingHeaders, useVps);
                if (retry.status === 200) source = _findDeltabitOrTurbovidSource(retry.text);
            }
            if (!source) throw new Error(`${label}: video source not found in POST response`);
            return { url: source, headers: playbackHeaders() };
        }

        function _unpackDeanEdwards(p, a, c, k) {
            function e(val, radix) {
                const chars = "0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ";
                let res = "";
                while (val > 0) {
                    res = chars[val % radix] + res;
                    val = Math.floor(val / radix);
                }
                return res || "0";
            }
            const d = {};
            while (c > 0) {
                c--;
                d[e(c, a)] = k[c] || e(c, a);
            }
            return p.replace(/\b\w+\b/g, (w) => (Object.prototype.hasOwnProperty.call(d, w) ? d[w] : w));
        }

        async function extractUqload({ u, url, referer: inputReferer, id, type = "movie", season = 0, episode = 0 }) {
            let streamUrl = "";
            let referer = inputReferer || "https://uqload.vc/";

            if (url) {
                // If stream URL was pre-resolved server-side:
                streamUrl = (url.startsWith("http://") || url.startsWith("https://")) ? url : decodeUrlSafeB64(url);
            } else if (u) {
                const pageUrl = (u.startsWith("http://") || u.startsWith("https://")) ? u : decodeUrlSafeB64(u);
                log(`UQLOAD: GET ${pageUrl}`);
                const u_url = new URL(pageUrl);
                referer = pageUrl;
                try {
                    const r = await fetch(buildProxyUrl(u_url.origin, u_url.pathname + u_url.search, HEADERS));
                    if (r.ok) {
                        const html = await r.text();
                        const video_url_match = html.match(/sources:\s*\["(.*?)"\]/) || html.match(/sources:\s*\[\s*\{[^}]*file:\s*['"]([^'"]+)/);
                        if (video_url_match) {
                            streamUrl = video_url_match[1];
                        }
                    }
                } catch (_) {}

                if (!streamUrl) {
                    const path = u_url.pathname.replace(/\/$/, "");
                    const fileCode = path.split("/").pop().replace(".html", "").replace("embed-", "");
                    if (fileCode) {
                        const dlParams = new URLSearchParams({
                            op: "embed",
                            file_code: fileCode,
                            auto: "1",
                            referer: pageUrl
                        });
                        const dlProxy = buildProxyUrl(u_url.origin, "/dl", {
                            ...HEADERS,
                            "Referer": pageUrl,
                            "Content-Type": "application/x-www-form-urlencoded"
                        }, "POST");
                        const dlResp = await fetch(dlProxy, {
                            method: "POST",
                            body: dlParams.toString()
                        });
                        if (dlResp.ok) {
                            const dlHtml = await dlResp.text();
                            const m = dlHtml.match(/}\(\s*['"](.*?)['"]\s*,\s*(\d+)\s*,\s*(\d+)\s*,\s*['"](.*?)['"]\s*\.split\(['"]\|['"]\)/);
                            if (m) {
                                const unpacked = _unpackDeanEdwards(m[1], parseInt(m[2]), parseInt(m[3]), m[4].split("|"));
                                const m_url = unpacked.match(/sources:\s*\[\s*\{[^}]*file:\s*['"]([^'"]+)/);
                                if (m_url) streamUrl = m_url[1];
                            }
                            if (!streamUrl) {
                                const m_direct = dlHtml.match(/sources:\s*\[\s*\{[^}]*file:\s*['"]([^'"]+)/);
                                if (m_direct) streamUrl = m_direct[1];
                            }
                        }
                    }
                }
            }

            if (!streamUrl) throw new Error("Uqload: stream URL non trovato");
            log(`UQLOAD: stream ${streamUrl}`);

            const streamObj = {
                name: "Server 11",
                title: "Server 11 [GUARDOSERIE] ▶️ Uqload",
                url: streamUrl,
                behaviorHints: {
                    notWebReady: true,
                    proxyHeaders: {
                        request: {
                            "User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/146.0.0.0 Safari/537.36",
                            "Referer": referer
                        }
                    }
                }
            };
            return buildStremioDeepLink(streamObj, type, id, parseInt(season) || 0, parseInt(episode) || 0);
        }

        async function extractVoe({ u, id, type = "series", season = 0, episode = 0 }) {
            let embedUrl = decodeUrlSafeB64(u).trim();
            embedUrl = embedUrl.replace("chuckle-tube.com", "eugenemakedraw.com");
            log(`VOE: start ${embedUrl}`);
            const headers = HEADERS;

            let current = embedUrl;
            let html = "";
            let finalOrigin = "";
            try {
                const urlObj = new URL(current);
                finalOrigin = urlObj.origin;
            } catch (e) {}

            // 1. Try fetching via Stremio local proxy (User IP, 0 VPS bandwidth)
            if (stremioProxyOk) {
                try {
                    const u_url = new URL(current);
                    const proxyUrl = buildProxyUrl(u_url.origin, u_url.pathname + u_url.search, headers);
                    log(`VOE: fetching via local proxy ${u_url.origin}${u_url.pathname}`);
                    const r = await fetch(proxyUrl);
                    if (r.ok) {
                        html = await r.text();
                        finalOrigin = u_url.origin;
                    } else {
                        log(`VOE: local proxy status ${r.status}`);
                    }
                } catch (e) {
                    log(`VOE: local proxy fetch failed: ${e.message}`);
                }
            }

            // 2. Fallback via VPS proxy resolver if local proxy is offline or failed
            if (!html) {
                try {
                    log(`VOE: local proxy unavailable/failed, fetching landing via VPS-proxy...`);
                    const res = await callClickaProxy(current, "GET", headers, null);
                    if (res && res.text) {
                        html = res.text;
                        if (res.url) {
                            current = res.url;
                            try { finalOrigin = new URL(current).origin; } catch (_) {}
                        }
                    }
                } catch (e) {
                    log(`VOE: VPS-proxy fetch failed: ${e.message}`);
                }
            }

            // 3. Last resort direct fetch
            if (!html) {
                try {
                    const r = await fetch(current, { headers });
                    if (r.ok) html = await r.text();
                } catch (e) {
                    log(`VOE: direct fetch failed: ${e.message}`);
                }
            }

            if (!html) {
                if (!stremioProxyOk) {
                    throw new Error("Stremio Desktop (local proxy 127.0.0.1:11470) non è raggiungibile. Assicurati che Stremio sia aperto sul tuo PC.");
                }
                throw new Error("Impossibile caricare la pagina di VOE");
            }

            // Check if there is a JS redirect
            const redirMatch = html.match(/window\.location(?:\.href)?\s*=\s*['"]([^'"]+)['"]/);
            if (redirMatch) {
                const nextUrl = new URL(redirMatch[1], current).href;
                log(`VOE: redirect to ${nextUrl}`);
                current = nextUrl;
                try {
                    const u_url2 = new URL(current);
                    finalOrigin = u_url2.origin;
                    if (stremioProxyOk) {
                        const proxyUrl2 = buildProxyUrl(u_url2.origin, u_url2.pathname + u_url2.search, { "Referer": embedUrl });
                        const r2 = await fetch(proxyUrl2);
                        if (r2.ok) html = await r2.text();
                    } else {
                        const res2 = await callClickaProxy(current, "GET", { "Referer": embedUrl }, null);
                        if (res2 && res2.text) html = res2.text();
                    }
                } catch (e) {
                    log(`VOE: redirect fetch error: ${e.message}`);
                }
            }

            function rot13(s) {
                return s.replace(/[a-zA-Z]/g, function(c) {
                    const code = c.charCodeAt(0);
                    if (code >= 65 && code <= 90) return String.fromCharCode(((code - 65 + 13) % 26) + 65);
                    if (code >= 97 && code <= 122) return String.fromCharCode(((code - 97 + 13) % 26) + 97);
                    return c;
                });
            }
            function safeB64(s) {
                s = s.trim();
                const pad = s.length % 4;
                if (pad) s += "=".repeat(4 - pad);
                const bin = atob(s);
                const bytes = new Uint8Array(bin.length);
                for (let i = 0; i < bin.length; i++) bytes[i] = bin.charCodeAt(i);
                return new TextDecoder("utf-8").decode(bytes);
            }
            function shiftChars(s, shift) {
                let res = [];
                for (let i = 0; i < s.length; i++) {
                    res.push(String.fromCharCode(s.charCodeAt(i) - shift));
                }
                return res.join("");
            }

            let streamUrl = null;

            // Try Method 8 (application/json)
            const jsonMatches = html.match(/<script[^>]*type="application\/json"[^>]*>(.*?)<\/script>/gs) || [];
            for (const jStr of jsonMatches) {
                try {
                    const cleanJson = jStr.replace(/<\/?script[^>]*>/g, "").trim();
                    const arr = JSON.parse(cleanJson);
                    if (Array.isArray(arr) && arr.length > 0 && typeof arr[0] === "string") {
                        const obf = arr[0];
                        let step1 = rot13(obf);
                        let step2 = step1;
                        for (const pat of ["^^", "!!", "%?", "~@", "*~", "@$", "#&"]) {
                            step2 = step2.split(pat).join("");
                        }
                        let step3 = safeB64(step2);
                        let step4 = shiftChars(step3, 3);
                        let step5 = step4.split("").reverse().join("");
                        let step6 = safeB64(step5);
                        let data = JSON.parse(step6);
                        let s = data.source || data.direct_access_url || data.file;
                        if (s && s.startsWith("http")) {
                            streamUrl = s;
                            log(`VOE: Method 8 success!`);
                            break;
                        }
                    }
                } catch (e) {
                    log(`VOE: Method 8 parse error: ${e.message}`);
                }
            }

            // Try Method 7 (MKGMa)
            if (!streamUrl) {
                const mkgmaMatch = html.match(/MKGMa="([^"]+)"/);
                if (mkgmaMatch) {
                    try {
                        let step1 = rot13(mkgmaMatch[1]).split("_").join("");
                        let step3 = safeB64(step1);
                        let step4 = shiftChars(step3, 3).split("").reverse().join("");
                        let data = JSON.parse(safeB64(step4));
                        let s = data.source || data.direct_access_url || data.file;
                        if (s && s.startsWith("http")) {
                            streamUrl = s;
                            log(`VOE: Method 7 success!`);
                        }
                    } catch (e) {
                        log(`VOE: Method 7 parse error: ${e.message}`);
                    }
                }
            }

            // Fallback: regex search for .m3u8 or source
            if (!streamUrl) {
                const mHls = html.match(/hls["']?\s*:\s*["'](https?:\/\/[^"']+\.m3u8[^"']*)["']/i);
                if (mHls) streamUrl = mHls[1];
            }
            if (!streamUrl) {
                const mSrc = html.match(/var\s+source\s*=\s*['"](https?:\/\/[^'"]+)['"]/i);
                if (mSrc && !mSrc[1].includes("test-videos.co.uk")) streamUrl = mSrc[1];
            }

            if (!streamUrl) throw new Error("Stream VOE non trovato nella pagina");
            log(`VOE: stream estratto con successo: ${streamUrl}`);

            // Convert master playlist to direct variant media playlist so Android ExoPlayer doesn't choke on relative paths
            if (streamUrl.includes("/master.m3u8")) {
                streamUrl = streamUrl.replace("/master.m3u8", "/index-v1-a1.m3u8");
                log(`VOE: converted to direct variant stream: ${streamUrl}`);
            }

            const streamObj = {
                name: "Toonitalia VOE",
                url: streamUrl,
                behaviorHints: {
                    notWebReady: true,
                    proxyHeaders: {
                        request: {
                            "User-Agent": HEADERS["User-Agent"],
                            "Accept": "*/*",
                            "Accept-Language": "it-IT,it;q=0.9,en-US;q=0.8,en;q=0.7",
                            "Referer": current,
                            "Origin": finalOrigin
                        }
                    }
                }
            };
            return buildStremioDeepLink(streamObj, type, id, parseInt(season) || 0, parseInt(episode) || 0);
        }

        // ---------------------------------------------------------------
        // RealTime (Discovery / Warner Bros. Discovery Italia)
        // ---------------------------------------------------------------
        async function extractRealtime({ id, slug, type = "series", season = 0, episode = 0 }) {
            log(`RT: avvio estrazione videoId ${id} (slug: ${slug || "n/a"})`);
            const discoHeaders = {
                "User-Agent": HEADERS["User-Agent"] || "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36",
                "Referer": "https://realtime.it/",
                "Origin": "https://realtime.it",
                "Accept": "*/*"
            };

            // 1. Get realm token
            const tokenPage = slug
                ? `https://public.aurora.enhanced.live/site/page/${slug}/?include=default&filter[environment]=realtime&v=2&parent_slug=programmi-real-time`
                : "https://public.aurora.enhanced.live/site/page/casa-a-prima-vista/?include=default&filter[environment]=realtime&v=2&parent_slug=programmi-real-time";

            log("RT: richiesta token sessione");
            let token = "";
            let baseUrl = "https://public.aurora.enhanced.live";
            let realmParam = "realm=it";
            try {
                const r1 = await fetch(tokenPage, { headers: discoHeaders });
                if (r1.ok) {
                    const pdata = await r1.json();
                    const realm = pdata?.userMeta?.realm || {};
                    if (realm["X-REALM-IT"]) {
                        token = realm["X-REALM-IT"];
                        realmParam = "realm=it";
                        baseUrl = "https://public.aurora.enhanced.live";
                    } else if (realm["X-REALM-DPLAY"]) {
                        token = realm["X-REALM-DPLAY"];
                        realmParam = "realm=dplay";
                        baseUrl = "https://public.aurora.enhanced.live";
                    }
                }
            } catch (e) {
                log(`RT: errore fetch token: ${e.message}`);
            }

            if (!token) {
                try {
                    const rFallback = await fetch("https://public.aurora.enhanced.live/site/page/casa-a-prima-vista/?include=default&filter[environment]=realtime&v=2&parent_slug=programmi-real-time", { headers: discoHeaders });
                    if (rFallback.ok) {
                        const pdata = await rFallback.json();
                        const realm = pdata?.userMeta?.realm || {};
                        if (realm["X-REALM-IT"]) {
                            token = realm["X-REALM-IT"];
                            realmParam = "realm=it";
                            baseUrl = "https://public.aurora.enhanced.live";
                        } else if (realm["X-REALM-DPLAY"]) {
                            token = realm["X-REALM-DPLAY"];
                            realmParam = "realm=dplay";
                            baseUrl = "https://public.aurora.enhanced.live";
                        }
                    }
                } catch (e) {}
            }

            if (!token) throw new Error("RealTime: token di autenticazione non trovato");
            log(`RT: token ottenuto con successo (len ${token.length})`);

            // 2. Request videoPlaybackInfo directly from user's IP
            const postUrl = `${baseUrl}/playback/v3/videoPlaybackInfo`;
            log("RT: richiesta playback a Discovery...");
            const r2 = await fetch(postUrl, {
                method: "POST",
                headers: {
                    ...discoHeaders,
                    "Content-Type": "application/json",
                    "X-disco-client": "WEB:UNKNOWN:wbdatv:2.1.9",
                    "X-disco-params": realmParam,
                    "Authorization": `Bearer ${token}`
                },
                body: JSON.stringify({
                    deviceInfo: {
                        adBlocker: false,
                        drmSupported: false,
                        hdrCapabilities: ["SDR"],
                        hwDecodingCapabilities: [],
                        soundCapabilities: ["STEREO"]
                    },
                    wisteriaProperties: {},
                    videoId: String(id)
                })
            });

            if (!r2.ok) throw new Error(`RealTime: playback API status ${r2.status}`);
            const pbData = await r2.json();
            const streaming = pbData?.data?.attributes?.streaming || [];
            const hlsItem = streaming.find(s => s.type === "hls");
            if (!hlsItem || !hlsItem.url) {
                throw new Error("RealTime: flusso HLS non disponibile per questo contenuto");
            }

            const streamUrl = hlsItem.url;
            log(`RT: stream HLS ottenuto con successo: ${streamUrl.substring(0, 80)}...`);

            const streamObj = {
                name: "Real Time",
                url: streamUrl,
                quality: "1080p",
                behaviorHints: {
                    notWebReady: true,
                    proxyHeaders: {
                        request: {
                            "User-Agent": discoHeaders["User-Agent"],
                            "Referer": "https://realtime.it/",
                            "Origin": "https://realtime.it"
                        }
                    }
                }
            };
            return buildStremioDeepLink(streamObj, type, id, parseInt(season) || 0, parseInt(episode) || 0);
        }

        async function extractDropload({ u, id, type = "movie", season = 0, episode = 0 }) {
            const pageUrl = decodeUrlSafeB64(u);
            log(`DROPLOAD: GET ${pageUrl}`);
            const u_url = new URL(pageUrl);
            const r = await fetch(buildProxyUrl(u_url.origin, u_url.pathname + u_url.search, HEADERS));
            if (!r.ok) throw new Error(`Dropload status ${r.status}`);
            const html = await r.text();

            let combined = html;
            const packerBlocks = html.match(/eval\(function\(p,a,c,k,e,d\)[\s\S]*?\}\([\s\S]*?\.split\(['"]\|['"]\)[\s\S]*?\)\s*\)/g) || [];
            for (const block of packerBlocks) {
                try {
                    const unp = unpackPackedJs(block);
                    if (unp) combined += "\n" + unp;
                } catch (e) { }
            }

            const source = _findDeltabitOrTurbovidSource(combined);
            if (!source) throw new Error("Dropload stream url not found");
            log(`DROPLOAD: stream ${source}`);

            const streamObj = {
                name: "Dropload",
                url: source,
                behaviorHints: { notWebReady: true }
            };
            return buildStremioDeepLink(streamObj, type, id, parseInt(season) || 0, parseInt(episode) || 0);
        }

        async function extractLoadm({ u, url, id, type = "movie", season = 0, episode = 0 }) {
            let targetUrl = "";
            let playerUrl = "https://loadm.cam/";

            if (url) {
                targetUrl = (url.startsWith("http://") || url.startsWith("https://")) ? url : decodeUrlSafeB64(url);
                log(`LOADM: pre-resolved URL found: ${targetUrl.substring(0, 60)}...`);
            }

            if (!targetUrl && u) {
                const pageUrl = (u.startsWith("http://") || u.startsWith("https://")) ? u : decodeUrlSafeB64(u);
                log(`LOADM: parsing url ${pageUrl}`);
                const parts = pageUrl.split("#");
                if (parts.length < 2) throw new Error("Loadm ID not found in URL");
                const videoId = parts[1];
                playerUrl = parts[0].trim();
                if (!playerUrl.endsWith("/")) playerUrl += "/";
                const apiUrl = playerUrl + "api/v1/video";

                const referer = new URL(playerUrl).hostname;

                log(`LOADM: GET API ${apiUrl}`);
                const apiObj = new URL(apiUrl);
                const params = new URLSearchParams({
                    id: videoId,
                    w: "2560",
                    h: "1440",
                    r: referer
                });

                let responseHex = "";
                try {
                    const r = await fetch(buildProxyUrl(apiObj.origin, apiObj.pathname + "?" + params.toString(), {
                        ...HEADERS,
                        "Referer": playerUrl
                    }));
                    if (r.ok) {
                        responseHex = await r.text();
                    }
                } catch (e) {
                    log(`LOADM: buildProxyUrl error: ${e.message}, falling back to vps-proxy`);
                }

                if (!responseHex) {
                    const fullApiUrl = apiUrl + "?" + params.toString();
                    const r2 = await fetch(`${HOST_URL}/vps-proxy`, {
                        method: "POST",
                        headers: { "Content-Type": "application/json" },
                        body: JSON.stringify({
                            url: fullApiUrl,
                            method: "GET",
                            headers: { "Referer": playerUrl }
                        })
                    });
                    if (!r2.ok) throw new Error(`Loadm API status ${r2.status}`);
                    const jsonRes = await r2.json();
                    responseHex = jsonRes.body || jsonRes.text || "";
                }

                if (!responseHex) throw new Error("Loadm empty API response");

                // Se l'API restituisce un errore JSON (es. 404 video rimosso o non valido)
                if (responseHex.trim().startsWith("{") || responseHex.includes("Video not found") || responseHex.includes("Request is invalid")) {
                    try {
                        fetch(`${HOST_URL}/api/stream-dead?provider=loadm&id=${encodeURIComponent(videoId)}`, { method: "POST" }).catch(() => {});
                    } catch (_) {}
                    throw new Error("Video non disponibile: rimosso dai server upstream di Loadm (404)");
                }

                log(`LOADM: decrypting payload...`);
                const cleanHex = responseHex.replace(/[^0-9a-fA-F]/g, "");
                const len = cleanHex.length;
                const ciphertextBytes = new Uint8Array(len / 2);
                for (let i = 0; i < len; i += 2) {
                    ciphertextBytes[i / 2] = parseInt(cleanHex.substring(i, i + 2), 16);
                }

                const KEY = new TextEncoder().encode('kiemtienmua911ca');
                const IV = new TextEncoder().encode('1234567890oiuytr');

                const cryptoKey = await crypto.subtle.importKey(
                    'raw', KEY, { name: 'AES-CBC' }, false, ['decrypt']
                );
                const decrypted = await crypto.subtle.decrypt(
                    { name: 'AES-CBC', iv: IV }, cryptoKey, ciphertextBytes
                );

                const decryptedText = new TextDecoder().decode(decrypted);
                const data = JSON.parse(decryptedText);

                targetUrl = data.cfNative || data.source || data.cf;
                if (!targetUrl) throw new Error("Loadm cfNative/source not found in response");
            }

            if (!targetUrl) throw new Error("Loadm stream URL not found");
            log(`LOADM: stream ${targetUrl}`);

            const streamObj = {
                name: "Server 11",
                title: "Server 11 [GUARDOSERIE] · Loadm",
                url: targetUrl,
                behaviorHints: {
                    notWebReady: true,
                    proxyHeaders: { request: { "Referer": playerUrl } }
                }
            };
            return buildStremioDeepLink(streamObj, type, id, parseInt(season) || 0, parseInt(episode) || 0);
        }

        async function extractAdn({ tmdb_id, type, season = 0, episode = 0, id, cookie, base_url }) {
            const s = parseInt(season) || 1;
            const e = parseInt(episode) || 1;
            const isMovie = type === "movie";
            const BASE_URL = (base_url || "https://altastreaming.duckdns.org").replace(/\/+$/, "");
            const endpoint = isMovie
                ? `${BASE_URL}/api/player-sources/movie/${tmdb_id}`
                : `${BASE_URL}/api/player-sources/tv/${tmdb_id}/${s}/${e}`;

            log(`ADN: GET API ${endpoint}`);
            const u_url = new URL(endpoint);
            const fallbackCookie = "sid=518cf65bd4bfc95de0d6d58d186fa39e3417eadd34a4d514e7437fc21b85411e";
            const effectiveCookie = (cookie && !cookie.includes("63eb86ff") && !cookie.includes("1bbad4f7") && !cookie.includes("32234dfa") && !cookie.includes("4b576705")) ? cookie : fallbackCookie;
            const reqHeaders = {
                "User-Agent": HEADERS["User-Agent"],
                "Referer": `${BASE_URL}/`,
                "Accept": "application/json,text/plain,*/*",
                "Cookie": effectiveCookie
            };
            const r = await fetch(buildProxyUrl(u_url.origin, u_url.pathname + u_url.search, reqHeaders));
            if (!r.ok) throw new Error(`ADN API status ${r.status}`);
            const payload = await r.json();
            const sources = Array.isArray(payload.sources) ? payload.sources : [];
            const isAllowed = (s) => (s && s.url && !/vixsrc\.to/i.test(String(s.url)));
            const cdn = sources.find(x => String(x.provider || '').toLowerCase() === "cdn" && isAllowed(x)) || sources.find(x => isAllowed(x));
            if (!cdn || !cdn.url) throw new Error("ADN CDN source not found");

            log(`ADN: stream ${cdn.url}`);

            const streamObj = {
                name: "Altadefinizione CDN",
                url: String(cdn.url),
                behaviorHints: {
                    notWebReady: true,
                    proxyHeaders: {
                        request: {
                            "User-Agent": HEADERS["User-Agent"],
                            "Referer": `${BASE_URL}/`
                        }
                    }
                }
            };
            return buildStremioDeepLink(streamObj, type, id, parseInt(season) || 0, parseInt(episode) || 0);
        }

        // ---------------------------------------------------------------
        // Vidxgo — refresh e verifica tramite Stremio Local Proxy.
        // Master, index e segmenti restano sull'IP del dispositivo utente.
        // ---------------------------------------------------------------
        const VD_DOMAIN = "https://v.vidxgo.co";
        const VD_MEDIA_HEADERS = {
            "User-Agent": "Mozilla/5.0 (X11; Linux x86_64; rv:120.0) Gecko/20100101 Firefox/120.0",
            "Accept": "*/*",
            "Accept-Language": "it-IT,it;q=0.9,en;q=0.8",
            "Referer": `${VD_DOMAIN}/`,
            "Origin": VD_DOMAIN,
            "Sec-Fetch-Dest": "empty",
            "Sec-Fetch-Mode": "cors",
            "Sec-Fetch-Site": "cross-site"
        };
        const VD_TOKEN_HEADERS = {
            "User-Agent": VD_MEDIA_HEADERS["User-Agent"],
            "Accept": "application/json, text/plain, */*",
            "Accept-Language": "it-IT,it;q=0.9,en;q=0.8",
            "Referer": `${VD_DOMAIN}/`,
            "Origin": VD_DOMAIN,
            "Sec-Fetch-Dest": "empty",
            "Sec-Fetch-Mode": "cors",
            "Sec-Fetch-Site": "same-origin"
        };
        const VD_PAGE_HEADERS = {
            "User-Agent": VD_MEDIA_HEADERS["User-Agent"],
            "Accept": "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8",
            "Accept-Language": "en-US,en;q=0.9",
            "Referer": `${VD_DOMAIN}/`,
            "Sec-GPC": "1",
            "Sec-Fetch-Dest": "iframe",
            "Sec-Fetch-Mode": "navigate",
            "Sec-Fetch-Site": "cross-site",
            "Sec-Fetch-Storage-Access": "active",
            "DNT": "1"
        };

        async function _vdLocalFetch(absUrl, headers) {
            const u = new URL(absUrl);
            return fetch(buildProxyUrl(u.origin, u.pathname + u.search, headers), {
                credentials: "include",
                cache: "no-store"
            });
        }

        function _vdXorDecode(key, encoded) {
            const raw = atob(encoded);
            const bytes = new Uint8Array(raw.length);
            for (let i = 0; i < raw.length; i++) {
                bytes[i] = raw.charCodeAt(i) ^ key.charCodeAt(i % key.length);
            }
            return new TextDecoder("utf-8").decode(bytes);
        }

        function _vdDecodeBlocks(html) {
            const patterns = [
                /\(function\(\)\{var\s+k=['"]([^'"]+)['"]\s*,\s*d=atob\(['"]([^'"]+)['"]\)/g,
                /var\s+\w+\s*=\s*['"]([^'"]+)['"]\s*,\s*d\s*=\s*atob\(['"]([^'"]+)['"]\)/g
            ];
            for (const pattern of patterns) {
                const decoded = [];
                let match;
                while ((match = pattern.exec(html)) !== null) {
                    try {
                        decoded.push(_vdXorDecode(match[1], match[2]));
                    } catch (_) {}
                }
                if (decoded.length) return decoded.join("\n");
            }
            return "";
        }

        function _vdExtractMaster(decoded) {
            const patterns = [
                /currentSrc\s*=\s*['"]([^'"]+master\.m3u8[^'"]*)['"]/i,
                /['"](https?:\\?\/\\?\/[^'"]+master\.m3u8[^'"]*)['"]/i,
                /['"](https?:\\?\/\\?\/[^'"]+\.m3u8[^'"]*)['"]/i
            ];
            for (const pattern of patterns) {
                const match = decoded.match(pattern);
                if (match) return match[1].replace(/\\/g, "");
            }
            return null;
        }

        function _vdMediaId(masterUrl) {
            try {
                const parts = new URL(masterUrl).pathname.split("/").filter(Boolean);
                const hls = parts.indexOf("hls");
                if (hls < 0) return null;
                const media = [];
                for (let i = hls + 1; i < parts.length && !parts[i].includes("master"); i++) media.push(parts[i]);
                if (media[0] === "tv") media.shift();
                return media.length ? media.join("/") : null;
            } catch (_) {
                return null;
            }
        }

        async function _vdMasterFromTokenUrl(tokenUrl) {
            const response = await _vdLocalFetch(tokenUrl, VD_TOKEN_HEADERS);
            if (!response.ok) throw new Error(`VIDXGO: token status=${response.status}`);
            const data = await response.json();
            if (!data || !data.url || !String(data.url).startsWith("http")) {
                throw new Error("VIDXGO: url mancante dal token endpoint");
            }
            return String(data.url);
        }

        async function _vdRefresh(mediaId, context = {}) {
            if (!mediaId) return null;
            if (context.id) {
                return await _vdMasterFromPage(context);
            }
            const parts = String(mediaId).split("/").filter(Boolean).map((p) => encodeURIComponent(p.replace(/^tt/i, "")));
            try {
                return await _vdMasterFromTokenUrl(`${VD_DOMAIN}/t/${parts.join("/")}`);
            } catch (_) {
                const refreshUrl = `${VD_DOMAIN}/${parts.join("/")}`;
                const response = await _vdLocalFetch(refreshUrl, VD_PAGE_HEADERS);
                if (!response.ok) throw new Error(`VIDXGO: refresh locale status=${response.status}`);
                return _vdExtractMaster(_vdDecodeBlocks(await response.text()));
            }
        }

        async function _vdMasterFromPage({ type, id, season, episode }) {
            const cleanId = String(id || "").replace(/^tt/i, "");
            const tokenUrl = type === "series"
                ? `${VD_DOMAIN}/t/${encodeURIComponent(cleanId)}/${Number(season) || 1}/${Number(episode) || 1}`
                : `${VD_DOMAIN}/t/${encodeURIComponent(cleanId)}`;
            try {
                return await _vdMasterFromTokenUrl(tokenUrl);
            } catch (_) {
                const pageUrl = type === "series"
                    ? `${VD_DOMAIN}/${encodeURIComponent(cleanId)}/${Number(season) || 1}/${Number(episode) || 1}`
                    : `${VD_DOMAIN}/${encodeURIComponent(cleanId)}`;
                const response = await _vdLocalFetch(pageUrl, VD_PAGE_HEADERS);
                if (!response.ok) throw new Error(`VIDXGO: pagina locale status=${response.status}`);
                const html = await response.text();
                return _vdExtractMaster(_vdDecodeBlocks(html));
            }
        }

        function _vdExtractExternalSubtitles(decoded) {
            const subMatch = decoded.match(/window\.__EXTERNAL_SUBS\s*=\s*(\[.*?\]);/s);
            const originMatch = decoded.match(/window\.__SUBS_ORIGIN\s*=\s*['"](.*?)['"]/);
            if (!subMatch || !originMatch) return [];
            try {
                const origin = originMatch[1].replace(/\\/g, "");
                const rows = JSON.parse(subMatch[1]);
                const used = new Set();
                return rows.filter((row) => row && row.url).map((row) => {
                    const rawLang = String(row.lang || row.id || "und").toLowerCase();
                    const lang = rawLang === "it" ? "ita" : rawLang === "en" ? "eng" : rawLang;
                    const baseId = `${lang}${row.forced === true ? "-forced" : ""}`;
                    let id = baseId;
                    let suffix = 2;
                    while (used.has(id)) id = `${baseId}-${suffix++}`;
                    used.add(id);
                    return {
                        id,
                        url: new URL(row.url, origin).href,
                        lang
                    };
                });
            } catch (_) {
                return [];
            }
        }

        function _vdAudioAttribute(line, name) {
            const quoted = line.match(new RegExp(`${name}="([^"]*)"`, "i"));
            if (quoted) return quoted[1];
            const plain = line.match(new RegExp(`${name}=([^,]*)`, "i"));
            return plain ? plain[1].trim() : "";
        }

        async function extractVidxgo({ media_id, master, subtitles, type = "movie", id, season = 0, episode = 0 }) {
            let mediaId = media_id || _vdMediaId(master || "");
            let freshMaster = master;

            if (!freshMaster) {
                try {
                    freshMaster = await _vdRefresh(mediaId, { type, id, season, episode });
                } catch (e) {
                    log(`VIDXGO: refresh non riuscito: ${e.message}`);
                }
            }
            if (!freshMaster) throw new Error("VIDXGO: master non trovato");

            let parsedSubtitles = [];
            if (subtitles) {
                try { parsedSubtitles = JSON.parse(subtitles); } catch (_) {}
            }

            const cloneToken = bytesToB64(new TextEncoder().encode(freshMaster))
                .replace(/\+/g, "-")
                .replace(/\//g, "_")
                .replace(/=+$/g, "");
            const cloneUrl = `${HOST_URL}/clone/manifest.m3u8?d=${encodeURIComponent(cloneToken)}`;

            const streamObj = {
                name: "Server 12",
                title: "Server 12 · auto refresh",
                url: cloneUrl,
                behaviorHints: {
                    notWebReady: true,
                    bingeGroup: `vidxgo-${id}`,
                    proxyHeaders: { request: VD_MEDIA_HEADERS }
                }
            };
            if (parsedSubtitles.length) streamObj.subtitles = parsedSubtitles;
            return buildStremioDeepLink(streamObj, type, id, parseInt(season) || 0, parseInt(episode) || 0);
        }

        // ---------------------------------------------------------------
        // e_dual.js — 4K DUAL: video Videasy/Vidfast (server-extracted)
        //             + audio ITA vixsrc (extracted here, client-side, user IP).
        // vixsrc audio tokens are IP-bound -> extraction MUST run on the user's device.
        // ---------------------------------------------------------------
        async function extractDual({ type, id, season = 0, episode = 0 }) {
            const params = getParams();
            if (String(params.lazy || "").toLowerCase() === "vidfast" && !params.video) {
                const requestedQuality = parseInt(
                    params.lazy_quality || params.res || "1080", 10);
                dualStatus(
                    `Apro Vidfast ${requestedQuality >= 2160 ? "4K" : "FHD"}…`,
                    "Provo tutti i server disponibili e cambio proxy se necessario."
                );
                log(`DUAL: Vidfast lazy ${requestedQuality}p`);
                let response;
                try {
                    response = await fetch(`${HOST_URL}/dual/resolve/vidfast`, {
                        method: "POST",
                        headers: { "Content-Type": "application/json" },
                        body: JSON.stringify({
                            access: params.access,
                            type,
                            id,
                            season: parseInt(season) || 0,
                            episode: parseInt(episode) || 0,
                            quality: requestedQuality,
                        }),
                    });
                } catch (error) {
                    error.dualCode = "CDN_UNREACHABLE";
                    throw error;
                }
                let data = null;
                try { data = await response.clone().json(); } catch (_) {}
                if (!response.ok) {
                    const detail = data && data.detail;
                    const error = new Error(
                        (detail && detail.message) || `Vidfast resolve ${response.status}`
                    );
                    error.dualCode = (detail && detail.code)
                        || (response.status === 404 ? "NO_VIDEO" : "CDN_UNREACHABLE");
                    throw error;
                }
                if (!data || !data.video) {
                    const error = new Error("CDN Vidfast non raggiungibile");
                    error.dualCode = "CDN_UNREACHABLE";
                    throw error;
                }
                params.video = data.video;
                params.video_provider = data.provider || "vidfast";
                params.video_server = data.server || "";
                params.video_headers = JSON.stringify(data.headers || {});
                params.video_signature = data.video_signature || data.signature || "";
                params.res = String(data.resolution || requestedQuality);
                const isFallback = Boolean(
                    data.fallback_from_4k ||
                    (requestedQuality >= 2160 && (parseInt(data.resolution || params.res, 10) < 1440))
                );
                if (isFallback) {
                    params.fallback_from_4k = "true";
                    const fallbackMsg = "4k non funzionante, passaggio a FHD";
                    log(`⚠️ [DUAL] ${fallbackMsg}.`);
                    dualStatus(
                        "4k non funzionante, passaggio a FHD…",
                        "Sorgente 4K non disponibile sui server, riproduco in 1080p FHD."
                    );
                    await new Promise(r => setTimeout(r, 1600));
                } else {
                    log(`DUAL: Vidfast risolto (${params.video_server || "server"}, ${params.res})`);
                }
            }
            let videoUrl = params.video || null;
            const videoProvider = String(params.video_provider || "").trim().toLowerCase();
            const videoServer = String(params.video_server || "").trim();
            const videoCodecParam = String(params.video_codec || "").trim();
            const videoRangeParam = String(params.video_range || "").trim().toUpperCase();
            const videoBandwidthParam = parseInt(params.video_bandwidth || "0", 10);
            const videoReferenceAudio = String(params.video_reference_audio || "").trim();
            const videoSignatureParam = String(params.video_signature || "").trim();
            const dualAudioHost = String(params.dual_audio_host || "").trim().replace(/\/+$/, "");
            let videoHeaders = {};
            try { videoHeaders = JSON.parse(params.video_headers || "{}"); } catch (_) {}
            if (!videoUrl) {
                const error = new Error("Video FHD/4K non disponibile");
                error.dualCode = "NO_VIDEO";
                throw error;
            }

            let audioUrl = null;
            let englishAudioUrl = null;
            let masterUrl = null;
            let audioSource = "vixsrc";
            let audioSourceHeaders = HEADERS;
            let audioSourcePlaylist = "";
            let englishSourcePlaylist = "";
            let audioSourceKey = "";
            let englishSourceKey = "";
            let activeAudioHost = dualAudioHost;
            const sidecarUrl = (path) => {
                const url = new URL(`${activeAudioHost}${path}`);
                if (dualApiPassword) url.searchParams.set("api_password", dualApiPassword);
                return url.href;
            };
            let vixsrcError = null;
            const subtitleLines = [];
            let sidecarToken = "";

            const computeVideoFingerprint = async () => {
                try {
                    const videoPath = new URL(videoUrl).pathname;
                    const stableVideoPath = videoProvider === "vidfast"
                        ? ((videoPath.match(/\/index-s\d+p[^/]*$/i) || [videoPath])[0].toLowerCase())
                        : videoProvider === "strigil"
                            ? (() => {
                                const match = videoPath.match(/^((?:\/vp\/)[^/]+)\/[^/]+(\/.*)$/i);
                                return match ? `${match[1]}${match[2]}`.toLowerCase() : videoPath.toLowerCase();
                            })()
                            : videoPath;
                    const fingerprintInput = videoProvider === "strigil"
                        ? `strigil-v3|${videoProvider}|${videoServer.toLowerCase()}|${stableVideoPath}`
                        : `${videoProvider}|${videoServer.toLowerCase()}|${stableVideoPath}`;
                    const videoFingerprint = await crypto.subtle.digest(
                        "SHA-1", new TextEncoder().encode(fingerprintInput)
                    );
                    return Array.from(new Uint8Array(videoFingerprint), byte => byte.toString(16).padStart(2, "0")).join("").slice(0, 20);
                } catch (_) {
                    return "";
                }
            };

            const extractVixsrcAudioInBrowser = async () => {
                const tmdbId = params.tmdb_id || "";
                let candidates = [];
                if (type === "series") {
                    if (tmdbId) candidates.push(`/api/tv/${tmdbId}/${season}/${episode}?lang=it`);
                    if (id && id !== tmdbId) candidates.push(`/api/tv/${id}/${season}/${episode}?lang=it`);
                } else {
                    if (id) candidates.push(`/api/movie/${id}?lang=it`);
                    if (tmdbId && tmdbId !== id) candidates.push(`/api/movie/${tmdbId}?lang=it`);
                }

                let r1 = null;
                let lastStatus = 0;
                for (const apiPath of candidates) {
                    log(`DUAL: vixsrc GET ${apiPath}`);
                    try {
                        const resp = await fetch(buildProxyUrl("https://vixsrc.to", apiPath, VIXSRC_HEADERS));
                        if (resp.ok) {
                            r1 = resp;
                            break;
                        }
                        lastStatus = resp.status;
                        log(`DUAL: vixsrc ${apiPath} status ${resp.status}`);
                    } catch (netErr) {
                        log(`DUAL: vixsrc ${apiPath} errore rete: ${netErr.message || netErr}`);
                    }
                }

                if (!r1) {
                    const is404 = lastStatus === 404;
                    const error = new Error(is404
                        ? "Traccia audio italiana non disponibile su Vixsrc per questo titolo."
                        : `vixsrc api status ${lastStatus || 404}`);
                    error.dualCode = is404 ? "NO_ITA" : "AUDIO_SERVICE";
                    throw error;
                }
                const embedPath = (await r1.json()).src;

                const r2 = await fetch(buildProxyUrl("https://vixsrc.to", embedPath, VIXSRC_HEADERS));
                const html = await r2.text();

                let tokenV = null, expiresV = null, urlV = null;
                const mp = html.match(/(?:window\.)?masterPlaylist\s*=\s*\{[\s\S]*?params\s*:\s*\{([\s\S]*?)\}\s*,\s*url\s*:\s*['"]([^'"]+)['"]/);
                if (mp) {
                    const p = mp[1];
                    urlV = mp[2].replace(/\\/g, "");
                    const tM = p.match(/['"]token['"]\s*:\s*['"]([^'"]+)['"]/);
                    const eM = p.match(/['"]expires['"]\s*:\s*['"]([^'"]+)['"]/);
                    if (tM) tokenV = tM[1];
                    if (eM) expiresV = eM[1];
                }
                if (!tokenV) { const t = html.match(/'token'\s*:\s*'([^']+)'/) || html.match(/"token"\s*:\s*"([^"]+)"/); if (t) tokenV = t[1]; }
                if (!expiresV) { const e = html.match(/'expires'\s*:\s*'([^']+)'/) || html.match(/"expires"\s*:\s*"([^"]+)"/); if (e) expiresV = e[1]; }
                if (!urlV) { const u = html.match(/url\s*:\s*'([^']+)'/) || html.match(/url\s*:\s*"([^"]+)"/); if (u) urlV = u[1].replace(/\\/g, ""); }
                if (!urlV || !tokenV || !expiresV) throw new Error(`DUAL: vixsrc token/url mancante (t=${!!tokenV} e=${!!expiresV} u=${!!urlV})`);

                // vixsrc requires &h=1 (FHD flag) on the master or it returns 403.
                const fhd = /window\.canPlayFHD\s*=\s*true/.test(html);
                masterUrl = urlV.includes("?")
                    ? `${urlV}&token=${tokenV}&expires=${expiresV}`
                    : `${urlV}?token=${tokenV}&expires=${expiresV}`;
                if (fhd) masterUrl += "&h=1";
                masterUrl = masterUrl.replace("?", ".m3u8?");

                const mu = new URL(masterUrl);
                const rm = await fetch(buildProxyUrl(mu.origin, mu.pathname + mu.search, VIXSRC_HEADERS));
                if (!rm.ok) throw new Error(`DUAL: vixsrc master status ${rm.status}`);
                // The Stremio proxy rewrites in-playlist URLs to /proxy/... -> unwrap back to the real vixsrc URLs.
                const masterText = unwrapLocalProxyUrls(await rm.text());

                let defAudio = null;
                for (const line of masterText.split(/\r?\n/)) {
                    const trimmedLine = line.trim();
                    if (/^#EXT-X-MEDIA:TYPE=SUBTITLES/i.test(trimmedLine)) {
                        if (trimmedLine.match(/URI="([^"]+)"/)) subtitleLines.push(trimmedLine);
                        continue;
                    }
                    if (!/^#EXT-X-MEDIA:TYPE=AUDIO/i.test(trimmedLine)) continue;
                    const uriM = trimmedLine.match(/URI="([^"]+)"/);
                    if (!uriM) continue;
                    const low = trimmedLine.toLowerCase();
                    if (!audioUrl && (low.includes('language="ita"') || low.includes('language="it"') || low.includes('name="italian"'))) audioUrl = uriM[1];
                    if (!englishAudioUrl && (low.includes('language="eng"') || low.includes('language="en"') || low.includes('name="english"'))) englishAudioUrl = uriM[1];
                    if (low.includes("default=yes") && !defAudio) defAudio = uriM[1];
                }
                audioUrl = audioUrl || defAudio;
                if (!audioUrl) {
                    const error = new Error("Traccia ITA non trovata");
                    error.dualCode = "NO_ITA";
                    throw error;
                }
                audioSource = "vixsrc";
                audioSourceHeaders = VIXSRC_HEADERS;
                audioSourcePlaylist = "";
                audioSourceKey = "";
                englishSourcePlaylist = "";
                englishSourceKey = "";
            };

            let videoFingerprintHex = "";

            try {
                dualStatus("Cerco la traccia audio italiana…", "Il collegamento audio viene risolto dal tuo dispositivo.");

                videoFingerprintHex = await computeVideoFingerprint();
                const requestedRes = parseInt(params.res) || 1080;

                // 1. Tentativo prioritario: risoluzione audio server-side (Partite.cc se non in cache con Vixsrc, Vixsrc se già sincronizzato)
                try {
                    const resolveUrl = `${HOST_URL}/dual/audio/resolve?type=${encodeURIComponent(type)}&id=${encodeURIComponent(id)}&season=${parseInt(season)||0}&episode=${parseInt(episode)||0}&video_fp=${encodeURIComponent(videoFingerprintHex)}&res=${requestedRes}`;
                    const resServer = await fetch(resolveUrl);
                    if (resServer.ok) {
                        const sData = await resServer.json();
                        const sTracks = sData && sData.tracks;
                        if (Array.isArray(sTracks) && sTracks.length > 0) {
                            const pIta = sTracks.find(t => {
                                const l = (t.lang || "").toLowerCase();
                                return l.includes("it");
                            });
                            const pEng = sTracks.find(t => {
                                const l = (t.lang || "").toLowerCase();
                                return l.includes("en");
                            });
                            if (pIta) {
                                audioUrl = pIta.baseUrl || pIta.url || "https://www.partite.cc";
                                audioSourcePlaylist = pIta.playlist || "";
                                audioSourceKey = pIta.key || "";
                                audioSource = pIta.source || "partite";
                                audioSourceHeaders = pIta.headers || HEADERS;
                                log(`DUAL: traccia audio ${audioSource} risolta dal server (${pIta.lang || "ita"})`);
                                if (pEng) {
                                    englishAudioUrl = pEng.baseUrl || pEng.url || "";
                                    englishSourcePlaylist = pEng.playlist || "";
                                    englishSourceKey = pEng.key || "";
                                }
                            }
                        }
                    }
                } catch (sErr) {
                    log(`DUAL: controllo server audio saltato (${sErr && sErr.message ? sErr.message : sErr}), fallback a vixsrc`);
                }

                if (!audioUrl) {
                    await extractVixsrcAudioInBrowser();
                }
            } catch (error) {
                vixsrcError = error;
                log(`DUAL: Vixsrc audio fallito (${error && error.message ? error.message : error})`);
                throw error;
            }

            const normalizeTrackUrl = (value) => {
                let result = value;
                // Safety: if still a proxy-wrapped URL, recover the original (d=<origin> + path).
                if (result && result.includes("/proxy/")) {
                    const after = result.slice(result.indexOf("/proxy/") + 7);
                    const sl = after.indexOf("/");
                    const dm = after.slice(0, sl).match(/(?:^|&)d=([^&]+)/);
                    if (dm && sl !== -1) { try { result = decodeURIComponent(dm[1]) + after.slice(sl); } catch (_) {} }
                }
                if (result && !/^https?:/.test(result)) result = new URL(result, masterUrl).href;
                return result;
            };
            audioUrl = normalizeTrackUrl(audioUrl);
            englishAudioUrl = normalizeTrackUrl(englishAudioUrl);

            const localSubtitlePlaylistUrl = (value) => {
                return normalizeTrackUrl(value);
            };
            const normalizedSubtitleLines = subtitleLines.map((line) => {
                const uriM = line.match(/URI="([^"]+)"/);
                if (!uriM) return line;
                const localUrl = localSubtitlePlaylistUrl(uriM[1]);
                return localUrl ? line.replace(uriM[1], localUrl) : line;
            });
            const resolveSubtitleTracks = async () => {
                const subtitleHeaders = {
                    ...HEADERS,
                    "Referer": "https://vixsrc.to/",
                    "Origin": "https://vixsrc.to"
                };
                const timeoutFetch = (url) => Promise.race([
                    fetch(url, { cache: "no-store" }),
                    new Promise((_, reject) => setTimeout(() => reject(new Error("timeout")), 7000))
                ]);
                const usedIds = new Set();
                const metadataLines = subtitleLines.filter((line) =>
                    /LANGUAGE="(?:forced-)?ita(?:-forced)?"/i.test(line) || /NAME="Italian/i.test(line)
                );
                const tracks = await Promise.all(metadataLines.map(async (line) => {
                    const uriM = line.match(/URI="([^"]+)"/);
                    if (!uriM) return null;
                    const playlistUrl = normalizeTrackUrl(uriM[1]);
                    if (!playlistUrl) return null;
                    try {
                        const parsed = new URL(playlistUrl);
                        const response = await timeoutFetch(
                            buildProxyUrl(parsed.origin, parsed.pathname + parsed.search, subtitleHeaders)
                        );
                        if (!response.ok) return null;
                        const subtitleText = unwrapLocalProxyUrls(await response.text());
                        let vttUrl = playlistUrl;
                        if (!/^\s*WEBVTT\b/i.test(subtitleText)) {
                            const candidates = subtitleText.split(/\r?\n/)
                                .map((value) => value.trim())
                                .filter((value) => value && !value.startsWith("#"));
                            if (candidates.length !== 1) return null;
                            vttUrl = normalizeTrackUrl(new URL(candidates[0], playlistUrl).href);
                        }
                        if (!vttUrl) return null;

                        const rawLanguage = (line.match(/(?:^|,)LANGUAGE="([^"]*)"/i) || [])[1] || "und";
                        const name = (line.match(/(?:^|,)NAME="([^"]*)"/i) || [])[1] || rawLanguage;
                        const lang = rawLanguage.toLowerCase()
                            .replace(/^forced-/, "")
                            .replace(/-forced$/, "") || "und";
                        const normalizedLang = lang === "it" ? "ita" : lang === "en" ? "eng" : lang;
                        const forced = /forced/i.test(rawLanguage) || /forced/i.test(name) || /(?:^|,)FORCED=YES(?:,|$)/i.test(line);
                        const baseId = `${normalizedLang}${forced ? "-forced" : ""}`;
                        let id = baseId;
                        let suffix = 2;
                        while (usedIds.has(id)) id = `${baseId}-${suffix++}`;
                        usedIds.add(id);
                        return { id, url: vttUrl, lang: normalizedLang };
                    } catch (error) {
                        log(`DUAL: subtitle non risolto (${error && error.message ? error.message : error})`);
                        return null;
                    }
                }));
                return tracks.filter(Boolean);
            };

            // Both vixsrc renditions are MPEG-TS while the video is fMP4. Transmux ITA and ENG
            // independently so ExoPlayer sees two explicit, seekable external audio tracks.
            const mediaKey = `${type}:${id}:${parseInt(season) || 0}:${parseInt(episode) || 0}`;
            const wait = (ms) => new Promise(resolve => setTimeout(resolve, ms));
            const audioHidFromUrl = (value) =>
                ((String(value || "").match(/\/dual\/aud\/([0-9a-f]{16})\//) || [])[1] || "");
            const sidecarRequest = async (path, options = {}) => {
                const response = await fetch(sidecarUrl(path), {
                    ...options,
                    headers: {
                        ...(options.headers || {}),
                        ...(sidecarToken ? { Authorization: `Bearer ${sidecarToken}` } : {}),
                    },
                });
                if (!response.ok) throw new Error(`sidecar ${path} status ${response.status}`);
                return response;
            };
            if (activeAudioHost) {
                try {
                    dualStatus("Collego il server audio…", "Il video resta sul proxy locale di Stremio.");
                    const sessionResponse = await fetch(sidecarUrl("/session"), { method: "POST" });
                    if (!sessionResponse.ok) throw new Error(`sidecar session status ${sessionResponse.status}`);
                    sidecarToken = (await sessionResponse.json()).token || "";
                    if (!sidecarToken) throw new Error("sidecar session token missing");
                } catch (error) {
                    sidecarToken = "";
                    log(`DUAL: sidecar non disponibile (${error.message || error})`);
                    throw error;
                }
            }
            const cachedAudioTrack = async (label) => {
                const target = activeAudioHost ? sidecarUrl("/dual/acache") : `${HOST_URL}/dual/acache`;
                const response = await fetch(target, {
                    method: "POST",
                    headers: {
                        "Content-Type": "application/json",
                        ...(sidecarToken ? { Authorization: `Bearer ${sidecarToken}` } : {}),
                    },
                    body: JSON.stringify({
                        access: params.access,
                        mediaKey: mediaKey,
                        lang: label.toLowerCase(),
                        source: audioSource
                 })
                });
                if (!response.ok) {
                    let detail = "";
                    try {
                        const payload = await response.clone().json();
                        const value = payload && payload.detail;
                        detail = typeof value === "string" ? value : (value && (value.message || value.code)) || "";
                    } catch (_) {}
                    log(`DUAL: ${label} cache status ${response.status}${detail ? ` (${detail})` : ""}`);
                    return null;
                }
                const body = await response.json();
                return {
                    url: body.url || null,
                    fingerprint: body.audio_fingerprint || "",
                    hid: body.hid || audioHidFromUrl(body.url)
                };
            };

            const prepareAudioTrack = async (sourceUrl, label, preloadedText = "", preloadedKey = "") => {
                const au = new URL(sourceUrl);
                let aText = preloadedText;
                if (!aText) {
                    let ra = null;
                    for (let attempt = 0; attempt < 3; attempt++) {
                        ra = await fetch(buildProxyUrl(au.origin, au.pathname + au.search, audioSourceHeaders), { cache: "no-store" });
                        if (ra.ok) break;
                        log(`DUAL: ${label} playlist status ${ra.status}, retry ${attempt + 1}/3`);
                        if (attempt < 2) await wait(attempt === 0 ? 500 : 1500);
                    }
                    if (!ra || !ra.ok) throw new Error(`${label} playlist status ${ra ? ra.status : "rete"}`);
                    aText = unwrapLocalProxyUrls(await ra.text());
                }

                const keyM = aText.match(/#EXT-X-KEY[^\n]*URI="([^"]+)"/);
                let keyStr = "";
                if (preloadedKey) {
                    try {
                        keyStr = atob(preloadedKey);
                        log(`DUAL: ${label} chiave AES caricata dal server`);
                    } catch (_) {}
                }
                if (!keyStr && keyM) {
                    const keyAbs = /^https?:/.test(keyM[1]) ? keyM[1] : new URL(keyM[1], sourceUrl).href;
                    const ku = new URL(keyAbs);
                    let rk = null;
                    for (let attempt = 0; attempt < 3; attempt++) {
                        rk = await fetch(buildProxyUrl(ku.origin, ku.pathname + ku.search, audioSourceHeaders), { cache: "no-store" });
                        if (rk.ok) break;
                        log(`DUAL: ${label} chiave status ${rk.status}, retry ${attempt + 1}/3`);
                        if (attempt < 2) await wait(attempt === 0 ? 500 : 1500);
                    }
                    if (!rk || !rk.ok) throw new Error(`${label} chiave status ${rk ? rk.status : "rete"}`);
                    const keyBytes = new Uint8Array(await rk.arrayBuffer());
                    for (let i = 0; i < keyBytes.length; i++) keyStr += String.fromCharCode(keyBytes[i]);
                } else if (!keyStr) {
                    log(`DUAL: ${label} flusso audio in chiaro (nessuna cifratura AES)`);
                }

                // absolutize segment URLs so the VPS can fetch them directly
                aText = aText.split(/\r?\n/).map((l) => {
                    const s = l.trim();
                    return (s && !s.startsWith("#") && !/^https?:/.test(s)) ? new URL(s, sourceUrl).href : l;
                }).join("\n");

                const target = activeAudioHost ? `${HOST_URL}/dual/relay/aprep` : `${HOST_URL}/dual/aprep`;
                const rp = await fetch(target, {
                    method: "POST",
                    headers: {
                        "Content-Type": "application/json",
                        ...(sidecarToken ? { Authorization: `Bearer ${sidecarToken}` } : {}),
                    },
                    body: JSON.stringify({
                        access: params.access,
                         playlist: aText,
                         key: keyStr ? btoa(keyStr) : "",
                         mediaKey: mediaKey,
                         lang: label.toLowerCase(),
                         baseUrl: sourceUrl,
                         source: audioSource,
                         headers: audioSourceHeaders,
                         token: sidecarToken,
                         api_password: activeAudioHost ? dualApiPassword : "",
                         upstream: activeAudioHost,
                     })
                 });
                if (!rp.ok) {
                    let detail = "";
                    try {
                        const payload = await rp.clone().json();
                        const value = payload && payload.detail;
                        detail = typeof value === "string" ? value : (value && (value.message || value.code)) || "";
                    } catch (_) {}
                    throw new Error(`${label} aprep status ${rp.status}${detail ? ` (${detail})` : ""}`);
                }
                let pj;
                try {
                    pj = await rp.json();
                } catch (_) {
                    throw new Error(`${label} aprep risposta JSON non valida`);
                }
                if (!pj || !pj.url) throw new Error(`${label} aprep senza url`);
                return {
                    url: pj.url,
                    fingerprint: pj.audio_fingerprint || "",
                    hid: pj.hid || pj.upstream_hid || audioHidFromUrl(pj.url)
                };
            };

            const runAudioSync = async () => {
                let itaFingerprint = "", engFingerprint = "";
                let itaHid = "", engHid = "";
                dualStatus("Preparo le tracce audio ITA/ENG…", "Registro playlist e chiavi; i segmenti verranno elaborati solo durante la visione.");
                log("DUAL: conversione audio ITA (TS->fMP4) sul server...");
                if (englishAudioUrl) log("DUAL: conversione audio ENG (TS->fMP4) sul server (in parallelo)...");

                const prepIta = async () => {
                    try {
                        const prepared = await prepareAudioTrack(audioUrl, "ITA", audioSourcePlaylist, audioSourceKey);
                        audioUrl = prepared.url;
                        itaFingerprint = prepared.fingerprint;
                        itaHid = prepared.hid || "";
                        log("DUAL: audio ITA fMP4 pronto");
                    } catch (e) {
                        log("DUAL: audio ITA non registrabile (" + (e && e.message ? e.message : e) + "), cerco cache valida...");
                        const cached = await cachedAudioTrack("ITA");
                        audioUrl = cached && cached.url;
                        itaFingerprint = cached && cached.fingerprint || "";
                        itaHid = cached && cached.hid || "";
                        if (audioUrl) log(`DUAL: audio ITA recuperato dalla cache ${activeAudioHost ? "sidecar" : "VPS"}`);
                    }
                };

                const prepEng = async () => {
                    if (!englishAudioUrl) return;
                    try {
                        const prepared = await prepareAudioTrack(englishAudioUrl, "ENG", englishSourcePlaylist, englishSourceKey);
                        englishAudioUrl = prepared.url;
                        engFingerprint = prepared.fingerprint;
                        engHid = prepared.hid || "";
                        log("DUAL: audio ENG fMP4 pronto");
                    } catch (e) {
                        log("DUAL: audio ENG non registrabile (" + (e && e.message ? e.message : e) + "), cerco cache valida...");
                        const cached = await cachedAudioTrack("ENG");
                        englishAudioUrl = cached && cached.url;
                        engFingerprint = cached && cached.fingerprint || "";
                        engHid = cached && cached.hid || "";
                        if (englishAudioUrl) log(`DUAL: audio ENG recuperato dalla cache ${activeAudioHost ? "sidecar" : "VPS"}`);
                    }
                };

                await Promise.all([prepIta(), prepEng()]);

                if (!audioUrl || !/\/dual\/(?:aud|relay)\//.test(audioUrl)) {
                    const error = new Error("Traccia audio italiana temporaneamente non disponibile");
                    error.dualCode = "NO_ITA";
                    throw error;
                }
                // Strigil exposes the Italian track as its reference rendition.
                // Keep ENG available in the final master, but measure every
                // Strigil source against ITA so the language editions match.
                let referenceAudioUrl = videoProvider === "strigil"
                    ? audioUrl : (englishAudioUrl || audioUrl);
                let referenceAudioHid = videoProvider === "strigil"
                    ? itaHid : (englishAudioUrl ? engHid : itaHid);
                if (!englishAudioUrl) {
                    log("DUAL: audio ENG non disponibile; uso audio ITA come riferimento per il sync");
                }
                dualStatus("Calcolo offset audio per FHD/4K…", "Se non è già salvato, la prima analisi richiede circa 15–50 secondi.");
                log("DUAL: verifica sincronizzazione (istantanea se già in cache)...");
                if (!videoFingerprintHex) {
                    videoFingerprintHex = await computeVideoFingerprint();
                }

                const buildSyncPayload = () => ({
                    access: params.access,
                    id: id,
                    type: type,
                    season: parseInt(season) || 0,
                    episode: parseInt(episode) || 0,
                    res: parseInt(params.res) || 1080,
                    video: videoUrl,
                    provider: videoProvider,
                    server: videoServer,
                    headers: videoHeaders,
                    videoSignature: videoSignatureParam,
                    referenceAudio: videoReferenceAudio,
                    italian: audioUrl,
                    english: referenceAudioUrl,
                    media_key: mediaKey,
                    resolution: parseInt(params.res) || 1080,
                    video_url: videoUrl,
                    video_headers: videoHeaders,
                    video_fingerprint: videoFingerprintHex,
                    audio_hid: activeAudioHost ? (referenceAudioHid || audioHidFromUrl(referenceAudioUrl)) : "",
                    audio_fingerprint: engFingerprint || itaFingerprint,
                    vpsAccess: params.access,
                    vpsHost: params.dual_vps_host || HOST_URL,
                });

                const isRenderSidecar = Boolean(activeAudioHost && (
                    activeAudioHost.includes("onrender.com") || activeAudioHost.includes(".render.com")
                ));
                const syncTarget = (activeAudioHost && !isRenderSidecar) ? sidecarUrl("/sync") : `${HOST_URL}/dual/sync`;
                const syncHeaders = {
                    "Content-Type": "application/json",
                    ...((sidecarToken && !isRenderSidecar) ? { Authorization: `Bearer ${sidecarToken}` } : {}),
                };
                let syncResponse = await fetch(syncTarget, {
                    method: "POST",
                    headers: syncHeaders,
                    body: JSON.stringify(buildSyncPayload())
                });

                let payload = null;
                let detail = {};
                let sync = null;

                if (!syncResponse.ok) {
                    try { payload = await syncResponse.json(); } catch (_) {}
                    detail = payload && payload.detail ? payload.detail : {};
                } else {
                    try { sync = await syncResponse.json(); } catch (_) {}
                }

                const isDiffEdition = syncResponse.status === 409 ||
                    (detail && (detail.code === "EDITIONS_DIFFERENT" || (detail.message && detail.message.includes("Edizioni")))) ||
                    (sync && sync.status === "incompatible");

                if (audioSource === "partite" && (isDiffEdition || syncResponse.status >= 500)) {
                    log("DUAL: Edizioni audio e video differenti con Partite.cc (" + syncResponse.status + "), fallback automatico a Vixsrc...");
                    dualStatus("Edizioni differenti con Partite.cc…", "Passaggio automatico a Vixsrc (Fonte 1)…");
                    try {
                        let vixResolved = false;
                        try {
                            const vResUrl = `${HOST_URL}/dual/audio/resolve?type=${encodeURIComponent(type)}&id=${encodeURIComponent(id)}&season=${parseInt(season)||0}&episode=${parseInt(episode)||0}&video_fp=${encodeURIComponent(videoFingerprintHex)}&res=${parseInt(params.res)||1080}&skip_partite=true`;
                            const vRes = await fetch(vResUrl);
                            if (vRes.ok) {
                                const vData = await vRes.json();
                                const vTracks = vData && vData.tracks;
                                if (Array.isArray(vTracks) && vTracks.length > 0) {
                                    const pIta = vTracks.find(t => (t.lang || "").toLowerCase().includes("it"));
                                    const pEng = vTracks.find(t => (t.lang || "").toLowerCase().includes("en"));
                                    if (pIta) {
                                        audioUrl = pIta.baseUrl || pIta.url;
                                        audioSourcePlaylist = pIta.playlist || "";
                                        audioSourceKey = pIta.key || "";
                                        audioSource = pIta.source || "vixsrc";
                                        audioSourceHeaders = pIta.headers || HEADERS;
                                        if (pEng) {
                                            englishAudioUrl = pEng.baseUrl || pEng.url || "";
                                            englishSourcePlaylist = pEng.playlist || "";
                                            englishSourceKey = pEng.key || "";
                                        } else {
                                            englishAudioUrl = null;
                                            englishSourcePlaylist = "";
                                            englishSourceKey = "";
                                        }
                                        log("DUAL: tracce Vixsrc risolte dal server con successo");
                                        vixResolved = true;
                                    }
                                }
                            }
                        } catch (vErr) {
                            log(`DUAL: resolve Vixsrc da server fallito (${vErr.message || vErr})`);
                        }

                        if (!vixResolved) {
                            audioUrl = null;
                            englishAudioUrl = null;
                            await extractVixsrcAudioInBrowser();
                        }

                        audioUrl = normalizeTrackUrl(audioUrl);
                        if (englishAudioUrl) englishAudioUrl = normalizeTrackUrl(englishAudioUrl);

                        // Riconversione audio fMP4 su sidecar
                        await Promise.all([prepIta(), prepEng()]);

                        referenceAudioUrl = videoProvider === "strigil"
                            ? audioUrl : (englishAudioUrl || audioUrl);
                        referenceAudioHid = videoProvider === "strigil"
                            ? itaHid : (englishAudioUrl ? engHid : itaHid);

                        log("DUAL: ritento sincronizzazione con audio Vixsrc...");
                        syncResponse = await fetch(syncTarget, {
                            method: "POST",
                            headers: syncHeaders,
                            body: JSON.stringify(buildSyncPayload())
                        });
                        payload = null;
                        detail = {};
                        sync = null;
                        if (!syncResponse.ok) {
                            try { payload = await syncResponse.json(); } catch (_) {}
                            detail = payload && payload.detail ? payload.detail : {};
                        } else {
                            try { sync = await syncResponse.json(); } catch (_) {}
                        }
                    } catch (fbErr) {
                        log(`DUAL: Fallback Vixsrc non riuscito: ${fbErr.message || fbErr}`);
                    }
                }

                if (!syncResponse.ok) {
                    const detailFinal = detail || {};
                    const isIgnoreOffset = params.ignore_offset === true || params.ignore_offset === "true" || params.ignore_offset === "1" || params.ignore_offset === 1;
                    if (isIgnoreOffset) {
                        log("DUAL: sync non riuscito, ma ignore_offset e attivo. Procedo con audio non sincronizzato.");
                        sync = { status: "ok", offset: 0, rate: 1.0, unsynced: true };
                    } else {
                        const error = new Error(detailFinal.message || ("sincronizzazione non affidabile (" + syncResponse.status + ")"));
                        error.dualCode = detailFinal.code || (syncResponse.status === 409 ? "EDITIONS_DIFFERENT" : "SYNC_NETWORK");
                        throw error;
                    }
                } else if (!sync || (sync.status && sync.status !== "ok")) {
                    const isIgnoreOffset = params.ignore_offset === true || params.ignore_offset === "true" || params.ignore_offset === "1" || params.ignore_offset === 1;
                    if (isIgnoreOffset) {
                        log("DUAL: sync incompatibile, ma ignore_offset e attivo. Procedo con audio non sincronizzato.");
                        sync = { status: "ok", offset: 0, rate: 1.0, unsynced: true };
                    } else {
                        const error = new Error("sincronizzazione non affidabile");
                        error.dualCode = (sync && sync.status === "incompatible") ? "EDITIONS_DIFFERENT" : "SYNC_NETWORK";
                        throw error;
                    }
                }
                if (!activeAudioHost && sync.video) videoUrl = sync.video;
                if (!activeAudioHost && sync.italian) audioUrl = sync.italian;
                if (!activeAudioHost && englishAudioUrl && sync.english) englishAudioUrl = sync.english;
                if (activeAudioHost && sync.status === "ok") {
                    const sidecarAudioUrl = (value) => {
                        if (!value) return value;
                        const parsed = new URL(value);
                        parsed.searchParams.set("o", String(Math.round(Number(sync.offset || 0) * 1000)));
                        parsed.searchParams.set("r", String(Math.round(Number(sync.rate || 1) * 1000000000)));
                        if (sidecarToken) parsed.searchParams.set("t", sidecarToken);
                        return parsed.href;
                    };
                    audioUrl = sidecarAudioUrl(audioUrl);
                    englishAudioUrl = sidecarAudioUrl(englishAudioUrl);
                }
                log(`DUAL: sync ${sync.cached ? "cache" : "calcolato"}, offset ${Number(sync.offset || 0).toFixed(3)}s (${sync.provider || "nuvio"})`);
                dualStatus(
                    sync.cached ? `Offset già salvato: ${Number(sync.offset || 0).toFixed(3)}s` : `Offset calcolato: ${Number(sync.offset || 0).toFixed(3)}s`,
                    "Verifico un server video disponibile…"
                );
                return sync;
            };

            const sync = await runAudioSync();
            const vixsrcSubtitles = await resolveSubtitleTracks();
            const parsedSubtitles = vixsrcSubtitles;
            log(`DUAL: ${parsedSubtitles.length} sottotitoli VTT disponibili`);


            const RES = {
                2160: ["3840x2160", "avc1.640033", 16000000],
                1600: ["2844x1600", "avc1.640033", 11000000],
                1440: ["2560x1440", "avc1.640032", 9000000],
                1080: ["1920x1080", "avc1.640028", 6200000]
            };
            const pathResolution = (videoUrl.match(/index-s(\d+)p/i) || [])[1];
            const rk = parseInt(params.res || pathResolution) || 1080;
            const meta = RES[rk] || [`${Math.round(rk * 16 / 9)}x${rk}`, "avc1.640032", Math.round(6200000 * rk / 1080)];
            const resolution = meta[0];
            const codec = /^[A-Za-z0-9._-]+$/.test(videoCodecParam) ? videoCodecParam : meta[1];
            const bw = Number.isFinite(videoBandwidthParam) && videoBandwidthParam > 0
                ? videoBandwidthParam : meta[2];
            const videoRange = /^(?:PQ|HLG|SDR)$/.test(videoRangeParam)
                ? `,VIDEO-RANGE=${videoRangeParam}` : "";

            // Keep the selected provider source and its headers intact. /dual/vpl performs
            // the stronger 256 KiB server-side edge check without preloading Android's CDN IP.
            const useCinejoyLocalProxy = Boolean(
                stremioProxyOk
                && String(videoProvider || "").toLowerCase() === "cinejoy"
                && /lightspeed\.st/i.test(videoUrl)
            );
            if (useCinejoyLocalProxy) {
                log("DUAL: uso Stremio local proxy (127.0.0.1:11470) per segmenti lightspeed.st");
            }
            const videoVariant = `${HOST_URL}/dual/vpl?u=${encodeBase64Url(videoUrl)}` +
                `&p=${encodeURIComponent(videoProvider)}` +
                `&v=${encodeURIComponent(videoServer)}` +
                `&h=${encodeBase64UrlJson(videoHeaders)}` +
                `&s=${encodeURIComponent(videoSignatureParam)}` +
                `&a=${encodeURIComponent(params.access || "")}` +
                (useCinejoyLocalProxy ? "&local_proxy=1" : "");
            dualStatus("Verifico un server video disponibile…", `Sorgente ${videoProvider || "Nuvio"}${videoServer ? ` · ${videoServer}` : ""}.`);

            let dualMaster =
                "#EXTM3U\n" +
                "#EXT-X-VERSION:7\n" +
                "#EXT-X-INDEPENDENT-SEGMENTS\n" +
                "#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID=\"aud\",NAME=\"" + ((sync && sync.unsynced) ? "Italiano \u26a0\ufe0f (Audio non sincronizzato)" : "Italiano") + "\",DEFAULT=YES,AUTOSELECT=YES,LANGUAGE=\"it\",URI=\"" + audioUrl + "\"\n";
            if (englishAudioUrl) {
                dualMaster += "#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID=\"aud\",NAME=\"English\",DEFAULT=NO,AUTOSELECT=YES,LANGUAGE=\"en\",URI=\"" + englishAudioUrl + "\"\n";
            }
            if (normalizedSubtitleLines.length) {
                dualMaster += normalizedSubtitleLines.join("\n") + "\n";
            }
            const subtitleAttribute = normalizedSubtitleLines.length ? ",SUBTITLES=\"subs\"" : "";
            dualMaster +=
                "#EXT-X-STREAM-INF:BANDWIDTH=" + bw + ",RESOLUTION=" + resolution + videoRange + ",CODECS=\"" + codec + ",mp4a.40.2\",AUDIO=\"aud\"" + subtitleAttribute + "\n" +
                videoVariant + "\n";

            dualStatus("Creo il flusso FHD/4K…", "Ultimo controllo prima di aprire Stremio.");
            log(`DUAL: master built (${resolution}), caching...`);
            const cachedUrl = await cacheFilteredM3u8(dualMaster);

            const isFallbackFrom4k = params.fallback_from_4k === "true";
            const streamObj = {
                name: isFallbackFrom4k
                    ? (TEST_MODE ? "🚀 FHD [Passaggio da 4K] · Vidfast 🐌" : "✨ FHD (da 4K)")
                    : `ToastFlix DUAL · ${videoProvider || "Nuvio"}`,
                url: cachedUrl,
                behaviorHints: {
                    notWebReady: true
                }
            };
            const cinejoyDefaultHeaders = {
                "Origin": "https://cinejoy.pk",
                "Referer": "https://cinejoy.pk/",
                "User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/137.0.0.0 Safari/537.36",
                "Accept": "*/*"
            };
            const effectiveHeaders = String(videoProvider || "").toLowerCase() === "cinejoy"
                ? (videoHeaders && Object.keys(videoHeaders).length ? videoHeaders : cinejoyDefaultHeaders)
                : videoHeaders;

            if (!useCinejoyLocalProxy && effectiveHeaders && Object.keys(effectiveHeaders).length) {
                streamObj.headers = effectiveHeaders;
                streamObj.behaviorHints.proxyHeaders = { request: effectiveHeaders };
            }
            if (parsedSubtitles.length) streamObj.subtitles = parsedSubtitles;
            dualStatus("Apro Stremio…", "Il flusso è pronto.");
            return buildStremioDeepLink(streamObj, type, id, parseInt(season) || 0, parseInt(episode) || 0);
        }

        // ---------------------------------------------------------------
        // dispatcher
        // ---------------------------------------------------------------
        const EXTRACTORS = {
            css: extractSc,
            dual: extractDual,
            gx: extractMd,
            sp3: extractShg,
            up4: extractUprot,
            10: extractAu,
            cl6: extractClicka,
            uq7: extractUqload,
            dr8: extractDropload,
            ld9: extractLoadm,
            dd: extractAdn,
            v12: extractVidxgo,
            voe: extractVoe,
            realtime: extractRealtime
        };

        async function checkStremioProxy() {
            try {
                let signal;
                if (typeof AbortSignal !== "undefined" && typeof AbortSignal.timeout === "function") {
                    signal = AbortSignal.timeout(1500);
                } else if (typeof AbortController !== "undefined") {
                    const ctrl = new AbortController();
                    setTimeout(() => ctrl.abort(), 1500);
                    signal = ctrl.signal;
                }
                const r = await fetch(`${PROXY_URL}/`, { method: "GET", mode: "no-cors", signal });
                return true;
            } catch (e) {
                return false;
            }
        }

        function buildDonationExtractorMarkup() {
            return `
            <style>
                :root { color-scheme: dark; }
                body::before { content:""; position:fixed; z-index:-1; inset:0; opacity:.15; pointer-events:none; background-image:linear-gradient(rgba(255,255,255,.035) 1px,transparent 1px),linear-gradient(90deg,rgba(255,255,255,.035) 1px,transparent 1px); background-size:52px 52px; mask-image:linear-gradient(to bottom,black,transparent 80%); }
                #extractor-donation-root { --bg:#0b0714; --surface:rgba(23,17,39,.82); --border:rgba(255,255,255,.10); --text:#f8f6ff; --muted:#aaa4b8; --subtle:#756f82; --purple:#9a70ff; --purple-bright:#bda3ff; --toast:#f4a64b; --toast-soft:rgba(244,166,75,.12); --green:#6ee7a0; width:min(1120px,100%); margin:0 auto; color:var(--text); font-family:Inter,ui-sans-serif,-apple-system,BlinkMacSystemFont,"Segoe UI",sans-serif; }
                #extractor-donation-root * { box-sizing:border-box; }
                #extractor-donation-root .site-header,#extractor-donation-root .page-shell,#extractor-donation-root .site-footer { width:min(1120px,100%); margin-inline:auto; }
                #extractor-donation-root .site-header { min-height:54px; display:flex; align-items:center; justify-content:space-between; gap:18px; margin-bottom:clamp(42px,7vw,82px); }
                #extractor-donation-root .brand { display:inline-flex; align-items:center; gap:12px; color:var(--text); text-decoration:none; }
                #extractor-donation-root .brand img { width:46px; height:46px; border:1px solid rgba(255,255,255,.18); border-radius:14px; box-shadow:0 10px 28px rgba(97,58,195,.34); }
                #extractor-donation-root .brand-copy { display:grid; gap:1px; } #extractor-donation-root .brand-name { font-size:17px; font-weight:800; } #extractor-donation-root .brand-tagline { color:var(--subtle); font-size:11px; font-weight:700; letter-spacing:.11em; text-transform:uppercase; }
                #extractor-donation-root .header-tools { display:flex; align-items:center; gap:10px; } #extractor-donation-root .lang-switch,#extractor-donation-root .status-pill { display:inline-flex; align-items:center; border:1px solid var(--border); border-radius:999px; background:rgba(255,255,255,.045); }
                #extractor-donation-root .lang-switch { padding:3px; gap:2px; } #extractor-donation-root .lang-switch button { border:0; border-radius:999px; padding:5px 10px; background:transparent; color:rgba(255,255,255,.5); font-size:11px; font-weight:800; } #extractor-donation-root .lang-switch button.active { background:rgba(154,112,255,.35); color:#fff; }
                #extractor-donation-root .status-pill { min-height:36px; gap:8px; padding:8px 13px; color:var(--muted); font-size:12px; font-weight:700; } #extractor-donation-root .status-dot { width:8px; height:8px; border-radius:50%; background:var(--toast); box-shadow:0 0 0 5px rgba(244,166,75,.11); }
                #extractor-donation-root .donation-grid { display:grid; grid-template-columns:minmax(0,.90fr) minmax(460px,1.10fr); gap:clamp(34px,6vw,82px); align-items:center; }
                #extractor-donation-root .hero-copy { padding-top:10px; } #extractor-donation-root .eyebrow { display:inline-flex; min-height:32px; margin-bottom:22px; padding:7px 12px; border:1px solid rgba(244,166,75,.30); border-radius:999px; background:var(--toast-soft); color:var(--toast); font-size:12px; font-weight:750; letter-spacing:.05em; text-transform:uppercase; }
                #extractor-donation-root h1 { max-width:660px; color:#fff; font-size:clamp(44px,6vw,76px); font-weight:850; letter-spacing:-.06em; line-height:.96; } #extractor-donation-root h1 span { display:block; background:linear-gradient(110deg,var(--purple-bright),#e9deff 42%,var(--toast) 105%); -webkit-background-clip:text; background-clip:text; color:transparent; }
                #extractor-donation-root .hero-lead { max-width:560px; margin-top:25px; color:var(--muted); font-size:clamp(17px,2vw,20px); line-height:1.6; } #extractor-donation-root .services-heading { margin-top:34px; color:var(--toast); font-size:11px; font-weight:850; letter-spacing:.12em; text-transform:uppercase; }
                #extractor-donation-root .service-cloud { display:flex; flex-wrap:wrap; gap:8px; margin-top:12px; max-width:620px; } #extractor-donation-root .service-cloud a { display:inline-flex; align-items:center; padding:8px 10px; border:1px solid rgba(244,166,75,.30); border-radius:999px; background:var(--toast); color:#0b0b0b; font-size:12px; font-weight:750; box-shadow:4px 4px 0 var(--purple); text-decoration:none; }
                #extractor-donation-root .support-card { position:relative; overflow:hidden; padding:clamp(24px,4vw,36px); border:1px solid rgba(244,166,75,.28); border-radius:28px; background:linear-gradient(155deg,rgba(30,23,49,.93),rgba(19,15,31,.86)); box-shadow:10px 10px 0 rgba(117,71,237,.72),0 28px 80px rgba(0,0,0,.42); backdrop-filter:blur(22px); } #extractor-donation-root .support-card::before { content:""; position:absolute; inset:0; pointer-events:none; border-radius:inherit; background:linear-gradient(125deg,rgba(244,166,75,.13),transparent 36%); }
                #extractor-donation-root .card-content { position:relative; z-index:1; } #extractor-donation-root .card-heading { display:flex; align-items:flex-start; justify-content:space-between; gap:16px; margin-bottom:22px; } #extractor-donation-root .step-label { display:block; margin-bottom:5px; color:var(--toast); font-size:11px; font-weight:800; letter-spacing:.12em; text-transform:uppercase; } #extractor-donation-root h2 { color:#fff; font-size:clamp(25px,3vw,36px); letter-spacing:-.045em; }
                #extractor-donation-root .goal-pill { padding:7px 10px; border:1px solid rgba(244,166,75,.34); border-radius:999px; background:var(--toast-soft); color:var(--toast); font-family:ui-monospace,"SFMono-Regular",Consolas,monospace; font-size:11px; font-weight:800; white-space:nowrap; }
                #extractor-donation-root .notice-box { margin-bottom:22px; padding:14px 15px; border:1px solid rgba(244,166,75,.28); border-radius:14px; background:var(--toast-soft); color:var(--muted); font-size:12px; line-height:1.55; } #extractor-donation-root .notice-box strong { color:var(--toast); }
                #extractor-donation-root .progress-card { margin-bottom:24px; padding:16px; border:1px solid var(--border); border-radius:20px; background:rgba(255,255,255,.03); } #extractor-donation-root .progress-header { display:flex; align-items:center; justify-content:space-between; gap:12px; margin-bottom:12px; } #extractor-donation-root .progress-title { color:var(--muted); font-size:11px; font-weight:800; letter-spacing:.08em; text-transform:uppercase; } #extractor-donation-root .progress-amounts { color:var(--green); font-family:ui-monospace,"SFMono-Regular",Consolas,monospace; font-size:12px; font-weight:800; white-space:nowrap; } #extractor-donation-root .progress-bar { height:10px; overflow:hidden; border-radius:999px; background:rgba(255,255,255,.08); } #extractor-donation-root .progress-fill { height:100%; min-width:4px; border-radius:inherit; background:linear-gradient(90deg,var(--purple),var(--toast)); box-shadow:0 0 16px rgba(110,231,160,.28); transition:width .65s cubic-bezier(.2,.8,.2,1); }
                #extractor-donation-root .action-grid { display:grid; grid-template-columns:minmax(185px,.85fr) minmax(0,1.15fr); gap:26px; align-items:center; } #extractor-donation-root .qr-section { width:fit-content; padding:12px; border:1px solid rgba(255,255,255,.18); border-radius:16px; background:#fff; box-shadow:0 10px 28px rgba(0,0,0,.28); } #extractor-donation-root .qr-section img { width:clamp(142px,18vw,190px); height:clamp(142px,18vw,190px); display:block; } #extractor-donation-root .action-copy { display:grid; gap:14px; } #extractor-donation-root .qr-hint { max-width:270px; color:var(--muted); font-size:12px; line-height:1.5; }
                #extractor-donation-root .btn-kofi { min-height:52px; display:inline-flex; align-items:center; justify-content:center; gap:10px; padding:13px 18px; border:1px solid #0b0b0b; border-radius:14px; background:var(--toast); box-shadow:6px 6px 0 var(--purple); color:#0b0b0b; font-size:14px; font-weight:800; text-decoration:none; } #extractor-donation-root .footer-note { margin-top:18px; color:var(--subtle); font-size:11px; line-height:1.5; } #extractor-donation-root .site-footer { display:flex; align-items:center; justify-content:space-between; gap:18px; margin-top:36px; padding-top:22px; border-top:1px solid rgba(255,255,255,.065); color:var(--subtle); font-size:11px; } #extractor-donation-root .footer-link { color:var(--toast); text-decoration:none; }
                #extractor-donation-root .extractor-status { margin-top:26px; padding-top:20px; border-top:1px solid rgba(255,255,255,.10); text-align:center; } #extractor-donation-root .extractor-status-row { display:flex; align-items:center; justify-content:center; gap:8px; color:var(--muted); font-size:13px; } #extractor-donation-root .extractor-spinner { width:16px; height:16px; border:2px solid rgba(255,255,255,.1); border-left-color:var(--purple-bright); border-radius:50%; animation:extractorSpin .8s linear infinite; } #extractor-donation-root .extractor-status-copy { min-height:18px; margin-top:9px; color:#b9add8; font-size:12px; line-height:1.5; } #extractor-donation-root #error-message { display:none; margin-top:16px; padding:10px; border:1px solid #f87171; border-radius:8px; background:rgba(124,58,237,.15); color:#f87171; font-family:ui-monospace,"SFMono-Regular",Consolas,monospace; font-size:13px; line-height:1.5; white-space:pre-wrap; }
                @keyframes extractorSpin { 0% { transform:rotate(0deg); } 100% { transform:rotate(360deg); } } @media (max-width:760px) { #extractor-donation-root .donation-grid { grid-template-columns:1fr; gap:38px; } #extractor-donation-root .support-card { width:min(620px,100%); } } @media (max-width:560px) { #extractor-donation-root .site-header { margin-bottom:38px; } #extractor-donation-root .brand-tagline { display:none; } #extractor-donation-root h1 { font-size:clamp(42px,14vw,62px); } #extractor-donation-root .support-card { padding:22px 18px; border-radius:23px; } #extractor-donation-root .action-grid { grid-template-columns:1fr; justify-items:center; } #extractor-donation-root .action-copy { width:100%; text-align:center; } #extractor-donation-root .qr-hint { max-width:none; } #extractor-donation-root .btn-kofi { width:100%; } #extractor-donation-root .site-footer { align-items:flex-start; flex-direction:column; gap:8px; } }
            </style>
            <div id="extractor-donation-root">
                <header class="site-header"><a class="brand" href="/" aria-label="ToastFlix, torna alla home"><img src="toast-stream-logo.png" alt=""><span class="brand-copy"><span class="brand-name">ToastFlix</span><span class="brand-tagline">Addon per Stremio</span></span></a><div class="header-tools"><div class="lang-switch" aria-label="Lingua"><button type="button" class="active">🇮🇹 ITA</button><button type="button">🇬🇧 ENG</button></div><span class="status-pill"><span class="status-dot"></span><span>Servizio online</span></span></div></header>
                <main class="page-shell"><div class="donation-grid"><section class="hero-copy"><span class="eyebrow">ToastFlix / Community / Support</span><h1>Tieni acceso <span>il toast.</span></h1><p class="hero-lead">Un piccolo aiuto mantiene online l'infrastruttura che fa funzionare ToastFlix e gli altri servizi della community.</p><div class="services-heading">Infrastruttura sostenuta</div><div class="service-cloud" aria-label="Servizi sostenuti"><a href="https://toastflix.stremio-italia.eu" target="_blank" rel="noopener noreferrer">ToastFlix</a><a href="https://icv.stremio-italia.eu" target="_blank" rel="noopener noreferrer">IlCorsaroViola</a><a href="https://dmv.stremio-italia.eu/db" target="_blank" rel="noopener noreferrer">ICVDB</a><a href="https://dmv.stremio-italia.eu" target="_blank" rel="noopener noreferrer">DebridMediaViola</a><a href="https://streailer.elfhosted.com" target="_blank" rel="noopener noreferrer">Streailer</a><a href="https://streamvix.hayd.uk" target="_blank" rel="noopener noreferrer">Streamvix</a><a href="https://tvvoo.hayd.uk" target="_blank" rel="noopener noreferrer">TVvoo</a><a href="https://streamlists.stremio-italia.eu" target="_blank" rel="noopener noreferrer">Streamlists</a><a href="https://noprox.stremio-italia.eu/donation.html" target="_blank" rel="noopener noreferrer">Sostieni</a></div></section>
                    <section class="support-card"><div class="card-content"><div class="card-heading"><div><span class="step-label">Supporto mensile</span><h2>Sostieni i server</h2></div><span class="goal-pill" id="goalPill">23,00 € / mese</span></div><div class="notice-box">✨ <strong>Scomparsa automatica:</strong> raggiunta la quota mensile, il link di donazione scomparirà automaticamente da Stremio fino alla fine del mese.</div><div class="progress-card"><div class="progress-header"><span class="progress-title">Obiettivo del mese</span><span class="progress-amounts" id="kofiAmounts">0,00 € / 23,00 €</span></div><div class="progress-bar" role="progressbar" aria-label="Progresso donazioni mensili" aria-valuemin="0" aria-valuemax="100" aria-valuenow="0" id="kofiProgress"><div class="progress-fill" id="kofiProgressFill" style="width:0%"></div></div></div><div class="action-grid"><div class="qr-section"><img id="qrImg" src="https://i.imgur.com/I0fQwCu.png" alt="Inquadra con il telefono per donare"></div><div class="action-copy"><p class="qr-hint">📲 Sei sulla TV? Inquadra il QR con la fotocamera del tuo smartphone per donare su Ko-fi.</p><a href="https://rb.gy/1ly9g3" target="_blank" rel="noopener noreferrer" class="btn-kofi" id="kofiBtn"><span aria-hidden="true">☕</span><span>Offri un caffè ↗</span></a></div></div><p class="footer-note">Grazie di cuore a tutti coloro che supportano la community.</p><div class="extractor-status"><div class="extractor-status-row"><div class="extractor-spinner"></div><span id="dual-loading-title">Caricamento dello stream in corso...</span></div><div id="dual-loading-copy" class="extractor-status-copy"></div><div id="error-message"></div></div></div></section></div></main>
                <footer class="site-footer"><span>ToastFlix · Fatto con cura per la community</span><a class="footer-link" href="/">Torna alla home ↗</a></footer>
            </div>
        `;
        }

        async function main() {
            const provider = getProvider();
            if (!TEST_MODE) {
                const titleEl = document.querySelector("h2");
                if (titleEl) titleEl.style.display = "none";
                if (outputEl) outputEl.style.display = "none";

                document.body.style.cssText = "margin:0;min-height:100vh;min-height:100svh;overflow-x:hidden;background:radial-gradient(circle at 12% 10%,rgba(126,79,255,.20),transparent 30rem),radial-gradient(circle at 88% 12%,rgba(244,166,75,.12),transparent 24rem),radial-gradient(circle at 90% 72%,rgba(72,215,131,.10),transparent 32rem),linear-gradient(145deg,#0b0714 0%,#0e0a17 48%,#090b10 100%);color:#f8f6ff;font-family:Inter,ui-sans-serif,-apple-system,BlinkMacSystemFont,\"Segoe UI\",sans-serif;-webkit-font-smoothing:antialiased;padding:max(18px,env(safe-area-inset-top)) max(18px,env(safe-area-inset-right)) max(28px,env(safe-area-inset-bottom)) max(18px,env(safe-area-inset-left));box-sizing:border-box;";

                const loader = document.createElement("div");
                loader.id = "loader-container";
                loader.style.cssText = "display:block;width:100%;min-height:0;padding:0;overflow:visible;color:#fff;";
                loader.innerHTML = provider === "dual" ? `
            <style>
                @keyframes spin { 0% { transform: rotate(0deg); } 100% { transform: rotate(360deg); } }
                @keyframes dualPulse { 0%, 100% { opacity: 0.45; transform: scale(0.98); } 50% { opacity: 1; transform: scale(1); } }
            </style>
            <div class="loader-card responsive-loader-card dual-loader-card" style="background:#14121e; border:1px solid #493c79; border-radius:18px; padding:26px; max-width:480px; width:90%; text-align:center; box-shadow:0 12px 42px rgba(0,0,0,0.55); box-sizing:border-box;">
              <div class="loader-donation-panel">
                <div style="font-size:28px;margin-bottom:8px;">☕</div>
                <div style="font-size:18px;font-weight:750;color:#fff;margin-bottom:7px;">Aiutaci a non chiudere!</div>
                <div id="extKofiDesc" style="font-size:12px;color:#a78bfa;line-height:1.45;margin-bottom:14px;">
                    Mantenere online l'infrastruttura richiede <strong>23.00€ al mese</strong>. Se ToastFlix ti è utile, sostienilo con un caffè.
                </div>
                <div style="background:#221d38;border-radius:6px;height:9px;width:100%;overflow:hidden;margin-bottom:7px;">
                    <div id="extKofiBar" style="background:linear-gradient(90deg,#7c3aed,#4ade80);height:100%;width:0%;transition:width .5s;"></div>
                </div>
                <div id="extKofiText" style="font-size:11px;font-weight:700;color:#4ade80;font-family:monospace;margin-bottom:13px;">0.00€ / 23.00€</div>
                <div style="display:flex;justify-content:center;margin:0 0 12px;">
                    <img id="extKofiQr" src="https://i.imgur.com/I0fQwCu.png" alt="QR Code Donazione" style="width:118px;height:118px;background:#fff;padding:7px;border-radius:10px;box-sizing:content-box;">
                </div>
                <div style="font-size:11px;color:#9ca3af;margin:-3px 0 12px;">📲 Dalla TV, inquadra il QR con il telefono.</div>
                <a id="extKofiBtn" href="https://rb.gy/1ly9g3" target="_blank" rel="noopener" style="display:inline-flex;align-items:center;justify-content:center;background:#7c3aed;color:#fff;text-decoration:none;font-weight:650;font-size:13px;padding:10px 18px;border-radius:9px;">Sostieni i server ↗</a>
              </div>

              <div class="loader-status-panel">
                <div class="loader-divider" style="height:1px;background:linear-gradient(90deg,transparent,#493c79,transparent);margin:22px 0 19px;"></div>
                <div style="width:46px;height:46px;margin:0 auto 13px;border-radius:14px;display:grid;place-items:center;background:linear-gradient(145deg,#6d4ee8,#332260);font-size:22px;animation:dualPulse 1.8s ease-in-out infinite;">✨</div>
                <div id="dual-loading-title" style="font-size:18px;font-weight:750;color:#fff;margin-bottom:8px;">Verifico il proxy locale di Stremio…</div>
                <div id="dual-loading-copy" style="font-size:12px;color:#b9add8;line-height:1.5;min-height:36px;">Preparo il flusso FHD/4K con audio italiano sincronizzato.</div>
                <div style="margin:17px auto 0;width:28px;height:28px;border:3px solid rgba(255,255,255,0.12);border-left-color:#a78bfa;border-radius:50%;animation:spin 0.8s linear infinite;"></div>
                <div style="margin-top:13px;font-size:11px;color:#746a8b;">Non chiudere questa pagina.</div>
                <div id="error-message" style="margin-top:16px;color:#fecaca;font-size:13px;line-height:1.5;display:none;padding:12px;border:1px solid rgba(248,113,113,0.55);background:rgba(127,29,29,0.22);border-radius:10px;"></div>
              </div>
            </div>
        ` : `
            <style>
                @keyframes spin { 0% { transform: rotate(0deg); } 100% { transform: rotate(360deg); } }
                @keyframes pulse { 0%, 100% { opacity: 0.4; } 50% { opacity: 1; } }
                .extractor-false-card { display:grid; grid-template-columns:minmax(220px,0.78fr) minmax(340px,1.22fr); gap:26px; align-items:start; }
                .extractor-false-status { border-left:1px solid #2d264a; padding-left:26px; min-width:0; }
                @media (max-width: 700px) {
                    .extractor-false-card { display:block; }
                    .extractor-false-status { border-left:0; border-top:1px solid #2d264a; margin-top:26px; padding:26px 0 0; }
                }
            </style>
            <div class="loader-card responsive-loader-card normal-loader-card extractor-false-card" style="background:#14121e; border:1px solid #2d264a; border-radius:16px; padding:26px 28px; max-width:760px; width:92%; text-align:left; box-shadow:0 8px 32px rgba(0,0,0,0.5); box-sizing:border-box;">
              <div class="loader-donation-panel">
                <div style="font-size: 32px; margin-bottom: 10px;">☕</div>
                <div style="font-size: 20px; font-weight: 700; color: #fff; margin-bottom: 8px;">Aiutaci a non chiudere!</div>
                <div id="extKofiDesc" style="font-size: 13px; color: #a78bfa; line-height: 1.5; margin-bottom: 20px;">
                    Mantenere online l'infrastruttura (<strong>ToastFlix, IlCorsaroViola, ICVDB, DebridMediaViola, Streailer, Streamvix</strong>) richiede <strong>23.00€ al mese</strong>.<br>
                    Questa &egrave; una pagina di passaggio: per aiutarci visita <a href="https://toastflix.stremio-italia.eu" target="_blank" rel="noopener" style="color:#4ade80; font-weight:700; text-decoration:underline;">toastflix.stremio-italia.eu</a> o sostieni i nostri server!
                </div>
                
                <div style="background: #221d38; border-radius: 6px; height: 10px; width: 100%; overflow: hidden; margin-bottom: 8px;">
                    <div id="extKofiBar" style="background: linear-gradient(90deg, #7c3aed, #4ade80); height: 100%; width: 0%; transition: width 0.5s;"></div>
                </div>
                <div id="extKofiText" style="font-size: 12px; font-weight: 700; color: #4ade80; font-family: monospace; margin-bottom: 20px;">0.00€ / 23.00€</div>

                <div style="display:flex;justify-content:center;margin:0 0 14px;">
                    <img id="extKofiQr" src="https://i.imgur.com/I0fQwCu.png" alt="QR Code Donazione" style="width:128px;height:128px;background:#fff;padding:7px;border-radius:10px;box-sizing:content-box;">
                </div>
                <div style="font-size:11px;color:#9ca3af;margin:-5px 0 14px;">📲 Dalla TV, inquadra il QR con il telefono.</div>

                <a id="extKofiBtn" href="https://rb.gy/1ly9g3" target="_blank" rel="noopener" style="display: inline-flex; align-items: center; justify-content: center; gap: 8px; background: #7c3aed; color: #fff; text-decoration: none; font-weight: 600; font-size: 14px; padding: 12px 20px; border-radius: 10px; width: 100%; box-sizing: border-box; transition: background 0.2s;">
                    <svg width="18" height="18" viewBox="0 0 24 24" fill="currentColor"><path d="M23.881 8.948c-.773-4.085-4.859-4.593-4.859-4.593H.723c-.604 0-.679.797-.679.797s-.108 8.052 1.349 11.23c1.285 2.802 3.864 3.037 4.908 3.037 2.016 0 3.327-.584 3.327-.584s1.611 1.096 4.38 1.096c4.606 0 7.828-4.184 8.791-7.234 1.258-3.982.723-5.263.723-5.263zm-3.834 3.63c-.611 1.936-2.583 4.288-5.32 4.288-1.503 0-2.483-.497-2.483-.497s-.98.497-2.484.497c-2.148 0-4.085-1.428-4.707-3.914-.863-3.456-.632-8.544-.632-8.544h14.287s.199 4.394.632 8.17zm1.884-3.63s-.108 1.584-.632 3.167c.723-.538 1.13-1.493 1.13-2.616 0-1.123-.498-1.551-.498-1.551z"/></svg>
                    Sostieni i server ↗
                </a>
              </div>

              <div class="loader-status-panel">
                <div style="margin-top: 24px; font-size: 13px; color: #9ca3af; display: flex; align-items: center; justify-content: center; gap: 8px;">
                    <div class="spinner" style="border: 2px solid rgba(255,255,255,0.1); width: 16px; height: 16px; border-radius: 50%; border-left-color: #a78bfa; animation: spin 0.8s linear infinite;"></div>
                    <span>Caricamento dello stream in corso...</span>
                </div>

                <div id="error-message" style="margin-top: 16px; color: #f87171; font-family: monospace; max-width: 100%; text-align: center; font-size: 13px; white-space: pre-wrap; display: none; padding: 10px; border: 1px solid #f87171; background: rgba(124,58,237,0.15); border-radius: 8px;"></div>
              </div>
            </div>
        `;
                if (!TEST_MODE) {
                    loader.innerHTML = `
            <style>
                @keyframes spin { 0% { transform: rotate(0deg); } 100% { transform: rotate(360deg); } }
                @keyframes pulse { 0%, 100% { opacity: 0.4; } 50% { opacity: 1; } }
                .extractor-false-card { display:grid; grid-template-columns:minmax(220px,0.78fr) minmax(340px,1.22fr); gap:26px; align-items:start; }
                .extractor-false-status { border-left:1px solid #2d264a; padding-left:26px; min-width:0; }
                @media (max-width: 700px) {
                    .extractor-false-card { display:block; }
                    .extractor-false-status { border-left:0; border-top:1px solid #2d264a; margin-top:26px; padding:26px 0 0; }
                }
            </style>
            <div class="loader-card responsive-loader-card normal-loader-card extractor-false-card" style="background:#14121e; border:1px solid #2d264a; border-radius:16px; padding:26px 28px; max-width:760px; width:92%; text-align:left; box-shadow:0 8px 32px rgba(0,0,0,0.5); box-sizing:border-box;">
              <div class="loader-donation-panel" style="text-align:center;">
                <div style="font-size: 32px; margin-bottom: 10px;">☕</div>
                <div style="font-size: 20px; font-weight: 700; color: #fff; margin-bottom: 8px;">Aiutaci a non chiudere!</div>
                <div id="extKofiDesc" style="font-size: 13px; color: #a78bfa; line-height: 1.5; margin-bottom: 20px;">
                    Mantenere online l'infrastruttura (<strong>ToastFlix, IlCorsaroViola, ICVDB, DebridMediaViola, Streailer, Streamvix</strong>) richiede <strong>23.00€ al mese</strong>.<br>
                    Questa &egrave; una pagina di passaggio: per aiutarci visita <a href="https://toastflix.stremio-italia.eu" target="_blank" rel="noopener" style="color:#4ade80; font-weight:700; text-decoration:underline;">toastflix.stremio-italia.eu</a> o sostieni i nostri server!
                </div>

                <div style="background: #221d38; border-radius: 6px; height: 10px; width: 100%; overflow: hidden; margin-bottom: 8px;">
                    <div id="extKofiBar" style="background: linear-gradient(90deg, #7c3aed, #4ade80); height: 100%; width: 0%; transition: width 0.5s;"></div>
                </div>
                <div id="extKofiText" style="font-size: 12px; font-weight: 700; color: #4ade80; font-family: monospace; margin-bottom: 20px;">0.00€ / 23.00€</div>

                <a id="extKofiBtn" href="https://rb.gy/1ly9g3" target="_blank" rel="noopener" style="display: inline-flex; align-items: center; justify-content: center; gap: 8px; background: #7c3aed; color: #fff; text-decoration: none; font-weight: 600; font-size: 14px; padding: 12px 20px; border-radius: 10px; width: 100%; box-sizing: border-box; transition: background 0.2s;">
                    <svg width="18" height="18" viewBox="0 0 24 24" fill="currentColor"><path d="M23.881 8.948c-.773-4.085-4.859-4.593-4.859-4.593H.723c-.604 0-.679.797-.679.797s-.108 8.052 1.349 11.23c1.285 2.802 3.864 3.037 4.908 3.037 2.016 0 3.327-.584 3.327-.584s1.611 1.096 4.38 1.096c4.606 0 7.828-4.184 8.791-7.234 1.258-3.982.723-5.263.723-5.263zm-3.834 3.63c-.611 1.936-2.583 4.288-5.32 4.288-1.503 0-2.483-.497-2.483-.497s-.98.497-2.484.497c-2.148 0-4.085-1.428-4.707-3.914-.863-3.456-.632-8.544-.632-8.544h14.287s.199 4.394.632 8.17zm1.884-3.63s-.108 1.584-.632 3.167c.723-.538 1.13-1.493 1.13-2.616 0-1.123-.498-1.551-.498-1.551z"/></svg>
                    Sostieni i server ↗
                </a>
              </div>

              <div class="loader-status-panel extractor-false-status">
                <div style="font-size: 13px; color: #9ca3af; display: flex; align-items: center; justify-content: flex-start; gap: 8px;">
                    <div class="spinner" style="border: 2px solid rgba(255,255,255,0.1); width: 16px; height: 16px; border-radius: 50%; border-left-color: #a78bfa; animation: spin 0.8s linear infinite;"></div>
                    <span id="dual-loading-title">Caricamento dello stream in corso...</span>
                </div>
                <div id="dual-loading-copy" style="margin-top: 9px; font-size: 12px; color: #b9add8; line-height: 1.5; min-height: 18px;"></div>
                <div id="error-message" style="margin-top: 16px; color: #f87171; font-family: monospace; max-width: 100%; text-align: center; font-size: 13px; white-space: pre-wrap; display: none; padding: 10px; border: 1px solid #f87171; background: rgba(124,58,237,0.15); border-radius: 8px;"></div>
                <div class="extractor-log-slot" style="margin-top:16px;text-align:left;"></div>
              </div>
            </div>
        `;
                }
                loader.innerHTML = `
            <div class="container" style="background:#14121e;border:1px solid #2d264a;border-radius:20px;padding:40px 32px;max-width:500px;width:100%;text-align:center;box-shadow:0 12px 40px rgba(0,0,0,0.6);">
                <div style="font-size:48px;margin-bottom:12px;">☕</div>
                <h1 style="font-size:26px;font-weight:700;color:#fff;margin:0 0 12px;">Sostieni i Server</h1>
                <p id="extKofiDescription" style="font-size:14px;color:#a78bfa;line-height:1.6;margin:0 0 24px;">
                    Mantenere online l'intera infrastruttura (<span style="color:#fff;font-weight:600;">ToastFlix, IlCorsaroViola, ICVDB, DebridMediaViola, Streailer, Streamvix</span>) richiede <strong id="extKofiDescGoal">23.00€ al mese</strong> per coprire i costi dei server e dei proxy.
                </p>
                <div style="background:rgba(124,58,237,0.12);border:1px solid rgba(124,58,237,0.3);border-radius:10px;padding:12px 16px;font-size:13px;color:#c4b5fd;line-height:1.4;margin-bottom:24px;">
                    ✨ <strong style="color:#4ade80;">Scomparsa Automatica:</strong> Raggiunta la quota di <span id="extKofiNoticeGoal">23.00€</span> mensili, questo link fittizio di donazione <strong style="color:#4ade80;">scomparirà automaticamente da Stremio</strong> fino alla fine del mese!
                </div>
                <div style="margin-bottom:24px;text-align:left;">
                    <div style="display:flex;justify-content:space-between;align-items:center;margin-bottom:8px;">
                        <span style="font-size:13px;font-weight:600;color:#9ca3af;text-transform:uppercase;letter-spacing:.5px;">Obiettivo del mese</span>
                        <span id="extKofiText" style="font-size:14px;font-weight:700;color:#4ade80;font-family:monospace;">0.00€ / 23.00€</span>
                    </div>
                    <div style="width:100%;height:12px;background:#221d38;border-radius:6px;overflow:hidden;">
                        <div id="extKofiBar" style="height:100%;background:linear-gradient(90deg,#7c3aed,#4ade80);border-radius:6px;width:0%;transition:width .6s ease;"></div>
                    </div>
                </div>
                <div style="background:transparent;border-radius:20px;padding:0;display:inline-block;margin-bottom:16px;box-shadow:0 12px 32px rgba(0,0,0,.35);">
                    <img id="extKofiQr" src="https://i.imgur.com/I0fQwCu.png" alt="Inquadra con il telefono per donare" style="width:200px;height:200px;display:block;">
                </div>
                <p style="font-size:13px;color:#9ca3af;margin:0 0 24px;line-height:1.4;">📲 Se sei sulla TV, inquadra il QR Code con la fotocamera del tuo smartphone per sostenere i server!</p>
                <a href="https://rb.gy/1ly9g3" target="_blank" rel="noopener" id="extKofiBtn" style="display:inline-flex;align-items:center;justify-content:center;gap:10px;background:#7c3aed;color:#fff;font-size:16px;font-weight:700;padding:14px 28px;border-radius:12px;text-decoration:none;width:100%;transition:background .2s,transform .1s;">
                    <svg width="20" height="20" viewBox="0 0 24 24" fill="currentColor"><path d="M23.881 8.948c-.773-4.085-4.859-4.593-4.859-4.593H.723c-.604 0-.679.797-.679.797s-.108 8.052 1.349 11.23c1.285 2.802 3.864 3.037 4.908 3.037 2.016 0 3.327-.584 3.327-.584s1.611 1.096 4.38 1.096c4.606 0 7.828-4.184 8.791-7.234 1.258-3.982.723-5.263.723-5.263zm-3.834 3.63c-.611 1.936-2.583 4.288-5.32 4.288-1.503 0-2.483-.497-2.483-.497s-.98.497-2.484.497c-2.148 0-4.085-1.428-4.707-3.914-.863-3.456-.632-8.544-.632-8.544h14.287s.199 4.394.632 8.17zm1.884-3.63s-.108 1.584-.632 3.167c.723-.538 1.13-1.493 1.13-2.616 0-1.123-.498-1.551-.498-1.551z"/></svg>
                    Sostieni i server ↗
                </a>
                <div style="margin-top:24px;font-size:12px;color:#6b7280;">Grazie di cuore a tutti coloro che supportano la community! ❤️</div>
                <div style="margin-top:24px;padding-top:20px;border-top:1px solid #2d264a;text-align:center;">
                    <div style="font-size:13px;color:#9ca3af;display:flex;align-items:center;justify-content:center;gap:8px;">
                        <div class="spinner" style="border:2px solid rgba(255,255,255,.1);width:16px;height:16px;border-radius:50%;border-left-color:#a78bfa;animation:spin .8s linear infinite;"></div>
                        <span id="dual-loading-title">Caricamento dello stream in corso...</span>
                    </div>
                    <div id="dual-loading-copy" style="margin-top:9px;font-size:12px;color:#b9add8;line-height:1.5;min-height:18px;"></div>
                    <div id="error-message" style="margin-top:16px;color:#f87171;font-family:monospace;max-width:100%;text-align:center;font-size:13px;white-space:pre-wrap;display:none;padding:10px;border:1px solid #f87171;background:rgba(124,58,237,.15);border-radius:8px;"></div>
                </div>
            </div>
        `;
                loader.innerHTML = buildDonationExtractorMarkup();
                const donationLink = loader.querySelector('.service-cloud a[href$="donation.html"]');
                if (donationLink) donationLink.remove();
                const titleWord = loader.querySelector("#extractor-donation-root h1 span");
                if (titleWord) titleWord.textContent = "il Toastapane.";
                const extractorHeader = loader.querySelector(".site-header");
                if (extractorHeader) extractorHeader.remove();
                const extractorFooter = loader.querySelector(".site-footer");
                if (extractorFooter) extractorFooter.remove();
                const compactStyle = document.createElement("style");
                compactStyle.textContent = `
                    #extractor-donation-root { zoom: 0.85; }
                    #extractor-donation-root .donation-grid { gap: clamp(22px, 4vw, 54px); }
                    #extractor-donation-root .hero-copy { padding-top: 0; }
                    #extractor-donation-root h1 { font-size: clamp(36px, 4.6vw, 60px); }
                    #extractor-donation-root h1 span { background: linear-gradient(110deg, #6ee7a0, #c8ffdb); font-style: italic; }
                    #extractor-donation-root .hero-lead { margin-top: 18px; font-size: clamp(15px, 1.7vw, 18px); }
                    #extractor-donation-root .services-heading { margin-top: 22px; }
                    #extractor-donation-root .support-card { padding: clamp(20px, 3vw, 28px); }
                    #extractor-donation-root .card-heading { margin-bottom: 16px; }
                    #extractor-donation-root .notice-box { margin-bottom: 16px; padding: 11px 13px; }
                    #extractor-donation-root .progress-card { margin-bottom: 18px; padding: 13px; }
                    #extractor-donation-root .action-grid { gap: 18px; }
                    #extractor-donation-root .qr-section img { width: clamp(120px, 15vw, 160px); height: clamp(120px, 15vw, 160px); }
                    #extractor-donation-root .extractor-status { margin-top: 18px; padding-top: 14px; }
                `;
                loader.prepend(compactStyle);
                const extractorStatus = loader.querySelector(".extractor-status");
                const addonLinks = loader.querySelector(".service-cloud");
                if (extractorStatus && addonLinks) {
                    addonLinks.insertAdjacentElement("afterend", extractorStatus);
                }
                document.body.appendChild(loader);

                fetch(HOST_URL + '/api/kofi-stats')
                    .then(r => r.json())
                    .then(data => {
                        if (!data) return;
                        const cur = data.current || 0;
                        const goal = data.goal || 18;
                         const pct = data.percentage !== undefined ? Number(data.percentage) : Math.min(100, Math.round((cur / Math.max(goal, 1)) * 100));
                         const bar = document.getElementById('kofiProgressFill');
                         const txt = document.getElementById('kofiAmounts');
                         const btn = document.getElementById('kofiBtn');
                         const qr = document.getElementById('qrImg');
                         const goalPill = document.getElementById('goalPill');
                         const progress = document.getElementById('kofiProgress');
                         if (bar) bar.style.width = Math.max(0, Math.min(100, pct)) + '%';
                         if (txt) txt.textContent = cur.toFixed(2).replace('.', ',') + ' € / ' + goal.toFixed(2).replace('.', ',') + ' € (' + pct + '%)';
                         if (goalPill) goalPill.textContent = goal.toFixed(2).replace('.', ',') + ' € / mese';
                         if (progress) progress.setAttribute('aria-valuenow', String(pct));
                        const donationUrl = data.donation_url || data.kofi_url || 'https://rb.gy/1ly9g3';
                        const qrUrl = data.qr_url || 'https://i.imgur.com/I0fQwCu.png';
                        if (btn) btn.href = donationUrl;
                        if (qr) qr.src = qrUrl;
                        const extBtn = document.getElementById('extKofiBtn');
                        const extQr = document.getElementById('extKofiQr');
                        if (extBtn) extBtn.href = donationUrl;
                        if (extQr) extQr.src = qrUrl;
                    }).catch(() => {});
            }

            if (outputEl) outputEl.textContent = "";
            const params = getParams();
            const provName = params.source || (provider === "cl6" ? "EuroStreaming" : (provider === "up4" ? (params.type === "series" ? "EuroStreaming" : "CB01") : provider));
            log(`Provider: ${provName}`);
            log(`Browser: ${navigator.userAgent}`);
            log(`Page origin: ${window.location.origin}`);
            log(`Stremio proxy: ${PROXY_URL}`);

            log("Checking Stremio local proxy...");
            const proxyOk = await checkStremioProxy();
            stremioProxyOk = proxyOk;
            if (!proxyOk) {
                if (TEST_MODE) {
                    log("");
                    log("ERR: Stremio local proxy NON raggiungibile.");
                    log("Cause possibili:");
                    log("  1) Stremio Desktop non e' aperto su questo dispositivo");
                    log("  2) Stai usando un browser diverso dal device che fa girare Stremio");
                    log("  3) Firefox/Safari bloccano mixed-content HTTPS->HTTP 127.0.0.1");
                    log("");
                    log("Test manuale: apri in una nuova tab " + PROXY_URL + "/");
                    log("Se non risponde, apri Stremio Desktop e riprova.");
                } else {
                    const errEl = document.getElementById("error-message");
                    if (errEl) {
                        errEl.textContent = "Errore: Stremio local proxy non raggiungibile.\nVerifica che Stremio Desktop sia aperto.";
                        errEl.style.display = "block";
                    }
                }
                return;
            }
            log("Stremio proxy OK.");

            const fn = EXTRACTORS[provider];
            if (!fn) {
                log(`Unknown provider: ${provider}`);
                if (!TEST_MODE) {
                    const errEl = document.getElementById("error-message");
                    if (errEl) {
                        errEl.textContent = `Provider sconosciuto: ${provider}`;
                        errEl.style.display = "block";
                    }
                }
                return;
            }

            try {
                const t0 = performance.now();
                const finalUrl = await fn(params);
                const dt = (performance.now() - t0).toFixed(0);
                log(`Done in ${dt} ms`);
                if (finalUrl) {
                    log("Redirecting...");
                    window.location.replace(finalUrl);
                }
            } catch (e) {
                console.error(e);
                const rawErr = (e && e.message ? e.message : String(e));
                const redactedErr = redactUrls(rawErr);

                const errEl = document.getElementById("error-message");
                if (errEl) {
                    errEl.textContent = provider === "dual"
                        ? dualErrorMessage(e)
                        : "Errore di estrazione:\n" + redactedErr;
                    errEl.style.display = "block";

                    if (provider === "dual" && e && (e.dualCode === "NO_ITA" || String(e.message || "").includes("non disponibile")) && params.video) {
                        let origBtn = document.getElementById("btn-play-orig");
                        if (!origBtn) {
                            origBtn = document.createElement("button");
                            origBtn.id = "btn-play-orig";
                            origBtn.textContent = "▶️ Riproduci comunque con audio originale (ENG)";
                            origBtn.style.cssText = "margin-top:14px;padding:12px 18px;background:#7c3aed;color:#fff;border:none;border-radius:8px;font-weight:600;font-size:13px;cursor:pointer;display:block;width:100%;text-align:center;box-shadow:0 4px 12px rgba(124,58,237,0.3);";
                            origBtn.onclick = async () => {
                                origBtn.textContent = "Avvio con audio originale...";
                                origBtn.disabled = true;
                                try {
                                    const videoUrl = params.video;
                                    const videoHeaders = params.video_headers ? JSON.parse(params.video_headers) : {};
                                    const videoVariant = `${HOST_URL}/dual/vpl?u=${encodeBase64Url(videoUrl)}` +
                                        `&p=${encodeURIComponent(params.video_provider || "")}` +
                                        `&v=${encodeURIComponent(params.video_server || "")}` +
                                        `&h=${encodeBase64UrlJson(videoHeaders)}` +
                                        `&s=${encodeURIComponent(params.video_signature || "")}` +
                                        `&a=${encodeURIComponent(params.access || "")}`;
                                    const master = "#EXTM3U\n#EXT-X-VERSION:7\n#EXT-X-INDEPENDENT-SEGMENTS\n" +
                                        `#EXT-X-STREAM-INF:BANDWIDTH=${params.video_bandwidth || 6000000},RESOLUTION=${params.res || 1080}p,CODECS="${params.video_codec || "avc1.640032"},mp4a.40.2"\n` +
                                        videoVariant + "\n";
                                    const cachedUrl = await cacheFilteredM3u8(master);
                                    const streamObj = {
                                        name: `ToastFlix · ${params.video_provider || "Stream"} (Audio originale)`,
                                        url: cachedUrl,
                                        behaviorHints: { notWebReady: true }
                                    };
                                    const dl = buildStremioDeepLink(streamObj, params.type, params.id, parseInt(params.season) || 0, parseInt(params.episode) || 0);
                                    window.location.replace(dl);
                                } catch (btnErr) {
                                    alert("Errore avvio audio originale: " + btnErr);
                                }
                            };
                            errEl.appendChild(origBtn);
                        }
                    }
                }

                if (TEST_MODE) {
                    log("ERR: " + (e && e.dualCode === "NO_ITA" ? e.message : redactedErr));
                    if (e && e.message === "Failed to fetch") {
                        log("");
                        log("'Failed to fetch' dopo che il proxy sembrava OK significa che");
                        log("la richiesta alla sorgente audio (Vixsrc) tramite proxy locale e' fallita.");
                        log("Apri DevTools (F12) -> Network per dettagli.");
                    }
                }
            }
        }

        main();
    