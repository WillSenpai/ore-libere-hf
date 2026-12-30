import urllib.request, sys
sys.stdout.reconfigure(encoding='utf-8', errors='replace')
u = 'https://ebij8ni1d.mxcontent.net/v2/r66x33k3hl0ojm.mp4?s=ct70-wRhV4jcCBkQfGf3iA&e=1798599218&_t=1798583041'
for hdr in [{}, {'Referer': 'https://m1xdrop.net/'}]:
    try:
        req = urllib.request.Request(u, headers={'User-Agent': 'Mozilla/5.0', **hdr}, method='HEAD')
        r = urllib.request.urlopen(req, timeout=12)
        print(f'headers={list(hdr)} -> {r.status} type={r.headers.get("content-type")} len={r.headers.get("content-length")}')
    except Exception as e:
        print(f'headers={list(hdr)} -> ERR {type(e).__name__}: {str(e)[:100]}')
# anche GET dei primi byte
try:
    req = urllib.request.Request(u, headers={'User-Agent': 'Mozilla/5.0', 'Referer': 'https://m1xdrop.net/', 'Range': 'bytes=0-1023'})
    r = urllib.request.urlopen(req, timeout=12)
    data = r.read()
    print(f'GET range -> {r.status} len={len(data)} primi byte: {data[:12]}')
except Exception as e:
    print(f'GET range -> ERR {type(e).__name__}: {str(e)[:100]}')
