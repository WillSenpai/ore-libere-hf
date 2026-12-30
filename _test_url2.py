import urllib.request, re, sys, json, http.cookiejar
sys.stdout.reconfigure(encoding='utf-8', errors='replace')
UA = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0 Safari/537.36'
cj = http.cookiejar.CookieJar()
op = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(cj))
op.addheaders = [('User-Agent', UA)]

page = op.open('https://m1xdrop.net/e/r66x33k3hl0ojm', timeout=15)
html = page.read().decode('utf-8', errors='replace')
print('cookie dopo pagina:', [c.name + '=' + c.value[:20] for c in cj])

def unpack_all(html):
    out = html
    pat = re.compile(r"""\}\(\s*'((?:\\.|[^'\\\\])*)'\s*,\s*(\d+|\[\])\s*,\s*(\d+)\s*,\s*'((?:\\.|[^'\\\\])*)'\s*\.split\(['\"]\|['\"]\)""")
    alpha = '0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ'
    for mm in pat.findall(html):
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
    return out

unpacked = unpack_all(html)
m = re.search(r"""wurl\s*[:=]\s*["']([^"']+)["']""", unpacked)
print('wurl:', m.group(1) if m else None)
if m:
    u = m.group(1)
    if u.startswith('//'): u = 'https:' + u
    # prova vari header
    for name, hdr in [
        ('solo UA', {}),
        ('UA+Referer pagina', {'Referer': 'https://m1xdrop.net/e/r66x33k3hl0ojm'}),
        ('UA+Referer home', {'Referer': 'https://m1xdrop.net/'}),
        ('UA+Origin', {'Origin': 'https://m1xdrop.net'}),
        ('UA+Referer+sec-fetch', {'Referer': 'https://m1xdrop.net/e/r66x33k3hl0ojm', 'Sec-Fetch-Dest': 'video', 'Sec-Fetch-Mode': 'no-cors', 'Sec-Fetch-Site': 'cross-site', 'Range': 'bytes=0-1023'}),
    ]:
        try:
            req = urllib.request.Request(u, headers=hdr)
            r = op.open(req, timeout=12)
            data = r.read(1024)
            print(f'{name} -> {r.status} type={r.headers.get("content-type")} len={r.headers.get("content-length")} primi={data[:8]}')
        except Exception as e:
            print(f'{name} -> ERR {type(e).__name__}: {str(e)[:80]}')
