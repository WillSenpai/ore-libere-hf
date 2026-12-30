import urllib.request, re, sys
sys.stdout.reconfigure(encoding='utf-8', errors='replace')
UA = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0 Safari/537.36'

def get(url, headers=None):
    req = urllib.request.Request(url, headers=headers or {'User-Agent': UA})
    r = urllib.request.urlopen(req, timeout=15)
    return r.read().decode('utf-8', errors='replace'), r.status, dict(r.headers)

# 1) Il path usato da Dart: /d/<id>.html
for u in ['https://m1xdrop.net/d/r66x33k3hl0ojm.html',
          'https://m1xdrop.net/e/r66x33k3hl0ojm',
          'https://m1xdrop.net/e/r66x33k3hl0ojm/']:
    try:
        html, st, hh = get(u)
        has_packer = 'eval(function(p,a,c,k,e,d)' in html
        has_wurl = bool(re.search(r"""wurl\s*[:=]\s*["'][^"']+["']""", html))
        print(f'{u} -> {st} len={len(html)} packer={has_packer} wurl_nello_raw={has_wurl}')
    except Exception as e:
        print(f'{u} -> ERR {type(e).__name__}: {str(e)[:60]}')

# 2) wurl senza cookie (richiesta nuova, senza opener con cookiejar)
import urllib.request as ur
html, st, hh = get('https://m1xdrop.net/e/r66x33k3hl0ojm')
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
print('wurl trovato:', bool(m))
if m:
    u = m.group(1)
    if u.startswith('//'): u = 'https:' + u
    # richiesta SENZA cookie
    try:
        req = ur.Request(u, headers={'User-Agent': UA})
        r = ur.urlopen(req, timeout=12)
        data = r.read(256)
        print(f'senza cookie -> {r.status} type={r.headers.get("content-type")} primi={data[:8]}')
    except Exception as e:
        print(f'senza cookie -> ERR {type(e).__name__}: {str(e)[:80]}')
