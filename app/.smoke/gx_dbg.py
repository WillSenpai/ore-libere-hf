import urllib.request, re, json

UA = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/146.0.0.0 Safari/537.36'
host = 'm1xdrop.net'
md_id = 'wln63peoh0xqvqe'

# 1. scarica la pagina /e/<id> e capture cookies
import http.client, ssl
ctx = ssl.create_default_context()
req = urllib.request.Request(f'https://{host}/e/{md_id}', headers={
    'User-Agent': UA, 'Referer': f'https://{host}/',
    'Accept': 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
    'Accept-Language': 'en-US,en;q=0.9',
})
try:
    with urllib.request.urlopen(req, timeout=20, context=ctx) as r:
        html = r.read().decode('utf-8', 'replace')
        cookies = r.headers.get_all('Set-Cookie') or []
        print('page len:', len(html), 'cookies:', cookies)
except Exception as e:
    print('page ERR:', e); raise SystemExit

# cerca URL mxcontent/m3u8/mp4
urls = set(re.findall(r'https?:\?/\?/[^\s"\'<>]+?(?:mxcontent|mxcdn|fembed)[^\s"\'<>]*', html))
urls |= set(re.findall(r'https?:[^\s"\'<>]+\.mp4[^\s"\'<>]*', html))
# packer unpack?
if 'eval(function(p,a,c,k,e,d)' in html:
    print('Packer presente!')
for u in list(urls)[:5]:
    u2 = u.replace('\/','/')
    print('candidato:', u2[:150])

# salva html per debug
open('.smoke/gx_page.html','w',encoding='utf-8').write(html)
