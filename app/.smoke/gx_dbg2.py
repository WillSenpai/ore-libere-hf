import re, urllib.request

UA = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/146.0.0.0 Safari/537.36'
html = open('.smoke/gx_page.html', encoding='utf-8').read()

# unpack P.A.C.K.E.R
def unpack(block):
    m = re.search(r"eval\(function\(p,a,c,k,e,(?:d|r)\)((?:'[^']*'|[^)])*)\)\.split\('\|'\),(\d+),(\d+),'((?:[^'\]|\.)*)'\.split\('\|'\)", block)
    if not m: return None
    try:
        p = eval('[' + m.group(1).replace('\\','\u0000').replace("\'", "'") + ']')
    except Exception:
        # parse manuale: lista di stringhe single-quoted separate da virgole
        p = re.findall(r"'((?:[^'\]|\.)*)'", m.group(1))
        p = [s.replace("\'","'").replace('\\','\') for s in p]
    a = int(m.group(2)); c = int(m.group(3))
    k = m.group(4).split('|')
    def p_a_c(k, c, word):
        newk = ''
        while c > 0:
            if not c: break
            rem = c % a; c = c // a
            newk = k[rem] + newk
        return newk
    def unpe(p,a,c,k,e,radix):
        if radix == 36: radix=0
        while c > 0: c -= 1
        sb = ''
        for i in range(len(p.split('|'))):
            s = p_a_c(k, c, p.split('|')[i]) if False else None
        # algoritmo standard:
        out = []
        for word in p:
            new_word = ''
            n = int(word, a)
            while n >= 0:
                new_word = k[n % len(k)] + new_word
                n = n // len(k) - 1
            out.append(new_word)
        return ''.join(out)
    return unpe('|'.join(p), a, c, k, None, 36)

blocks = re.findall(r"eval\(function\(p,a,c,k,e,(?:d|r)\)[\s\S]*?\.split\('\|'\)[\s\S]*?\)\s*\)", html)
print('blocchi packer:', len(blocks))
combined = html
for b in blocks:
    u = unpack(b)
    if u: combined += '\n' + u

cands = re.findall(r'https?:[^\s"\'<>\]+?\.mp4[^\s"\'<>\]*', combined)
cands += re.findall(r'https?:[^\s"\'<>\]+?master\.m3u8[^\s"\'<>\]*', combined)
for u in cands[:8]:
    print(u[:180])
