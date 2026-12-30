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

page = get('https://m1xdrop.net/e/r66x33k3hl0ojm', {'Referer': 'https://m1xdrop.net/'})
unpacked, n = unpack_all(page)
with open('_unpacked.js', 'w', encoding='utf-8') as f:
    f.write(unpacked)
print('len unpacked:', len(unpacked), 'blocchi:', n)
