import urllib.request, re, sys, json
sys.stdout.reconfigure(encoding='utf-8', errors='replace')
H = {'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36'}

def get(url, headers=None):
    hh = dict(H); hh.update(headers or {})
    req = urllib.request.Request(url, headers=hh)
    return urllib.request.urlopen(req, timeout=15).read().decode('utf-8', errors='replace')

def unpack_all(html):
    out = html
    pat = re.compile(r"""\}\(\s*'((?:\\.|[^'\\\\])*)'\s*,\s*(\d+|\[\])\s*,\s*(\d+)\s*,\s*'((?:\\.|[^'\\\\])*)'\s*\.split\(['\"]\|['\"]\)""")
    blocks = pat.findall(html)
    alpha = '0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ'
    for mm in blocks:
        p = mm[0].replace(chr(92)+chr(39), chr(39)).replace(chr(92)+chr(92), chr(92))
        a = 62 if mm[1] == '[]' else int(mm[1])
        c = int(mm[2]); k = mm[3].split('|')
        def toBaseN(n, a=a):
            if n < a: return alpha[n]
            return toBaseN(n // a, a) + alpha[n % a]
        d = {}
        for i in range(c):
            key2 = toBaseN(i)
            d[key2] = k[i] if i < len(k) and k[i] else key2
        dec = re.sub(r'\b(\w+)\b', lambda x: d.get(x.group(1), x.group(1)), p)
        out += '\n' + dec
    return out, len(blocks)

data = json.loads(get('https://toastflix.stremio-italia.eu/stream/movie/tt29623480.json'))
streams = data.get('streams', [])
print(f'Streams trovati: {len(streams)}')
for s in streams:
    print(' -', s.get('name'), '|', (s.get('externalUrl') or s.get('url') or '')[:95])

fhd = None
for s in streams:
    if 'FHD' in s.get('name', '') and s.get('externalUrl'):
        fhd = s; break
if not fhd:
    print('NESSUN FHD externalUrl'); sys.exit()
print()
print('FHD:', fhd['name'], fhd['externalUrl'])

page = get(fhd['externalUrl'])
m = re.search(r'EXTRACTOR_PARAMS\s*[:=]\s*(\{[\s\S]*?\})\s*[;<]', page)
params = {}
if m:
    try: params = json.loads(m.group(1))
    except Exception:
        params = dict(re.findall(r'"(\w+)"\s*:\s*"([^"]*)"', m.group(1)))
print('EXTRACTOR_PARAMS:', json.dumps(params, ensure_ascii=False)[:300])

key = fhd['externalUrl'].split('/extractor/')[-1].split('?')[0]
print('chiave estrattore:', key)

if key == 'gx':
    md_id = params.get('md_id') or params.get('id')
    md_host = params.get('md_host') or 'm1xdrop.net'
    for path in [f'/e/{md_id}', f'/e/{md_id}.html', f'/d/{md_id}.html']:
        try:
            html = get(f'https://{md_host}{path}', {'Referer': f'https://{md_host}/'})
            has_pack = 'eval(function(p,a,c,k,e,d)' in html
            print(f'  {md_host}{path} -> len={len(html)} packer={has_pack}')
            if has_pack or 'wurl' in html or '.m3u8' in html:
                unpacked, n = unpack_all(html)
                print(f'  blocchi packer unpackati: {n}')
                pats = [re.compile(r"""["']((?:https?:)?//[^"']+\.m3u8[^"']*)["']"""),
                        re.compile(r"""wurl\s*[:=]\s*["'](https?://[^"']+)["']"""),
                        re.compile(r"""["']hls2["']\s*:\s*["']([^"']+)["']"""),
                        re.compile(r"""["']src["']\s*:\s*["']([^"']+\.m3u8[^"']*)["']""")]
                for pat in pats:
                    mm2 = pat.search(unpacked)
                    if mm2:
                        u = mm2.group(1)
                        if u.startswith('//'): u = 'https:' + u
                        print(f'  URL TROVATO: {u[:150]}')
                        try:
                            req = urllib.request.Request(u, headers={**H, 'Referer': f'https://{md_host}/'}, method='HEAD')
                            r = urllib.request.urlopen(req, timeout=10)
                            print(f'  HEAD -> {r.status} content-type={r.headers.get("content-type")} len={r.headers.get("content-length")}')
                        except Exception as e:
                            print(f'  HEAD -> ERR {type(e).__name__}: {str(e)[:80]}')
                        break
                else:
                    urls = re.findall(r'https?://[^\s"\'<>]{10,80}', unpacked)
                    print('  NESSUN pattern. URL di esempio:', urls[:6])
                break
        except Exception as e:
            print(f'  {md_host}{path} -> ERR {type(e).__name__}: {str(e)[:60]}')
