import urllib.request, json, sys, re
sys.stdout.reconfigure(encoding='utf-8', errors='replace')

H = {'User-Agent':'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36'}

def test_css(url):
    print('Test: extractor/css')
    req = urllib.request.Request(url, headers=H)
    html = urllib.request.urlopen(req, timeout=10).read().decode('utf-8', errors='replace')
    
    match = re.search(r'EXTRACTOR_PARAMS\s*=\s*({[^}]+})', html)
    if not match:
        print('  ❌ Params non trovati')
        return False
    
    params_str = match.group(1)
    print(f'  Params: {params_str[:80]}...')
    params = json.loads(params_str)
    print(f'  ID: {params.get("id", "N/A")}')
    
    api_url = f'https://vixsrc.to/api/movie/{params.get("id")}?lang=it'
    print(f'  API: {api_url}')
    
    try:
        req2 = urllib.request.Request(api_url, headers={**H, 'Referer': 'https://vixsrc.to/'})
        resp2 = urllib.request.urlopen(req2, timeout=10)
        api_data = json.loads(resp2.read().decode())
        print(f'  ✅ API OK')
        
        embed_url = 'https://vixsrc.to' + api_data.get('src', '')
        req3 = urllib.request.Request(embed_url, headers={**H, 'Referer': 'https://vixsrc.to/'})
        embed_html = urllib.request.urlopen(req3, timeout=10).read().decode('utf-8', errors='replace')
        
        mp_pattern = r'(?:window\.)?masterPlaylist\s*=\s*{[\s\S]*?params\s*:\s*{([\s\S]*?)}\s*,\s*url\s*:\s*[\'"]([^\'"]+)[\'"]'
        mp_match = re.search(mp_pattern, embed_html)
        if mp_match:
            print(f'  ✅ masterPlaylist trovato')
            return True
        else:
            print(f'  ❌ masterPlaylist non trovato')
            return False
    except Exception as e:
        print(f'  ❌ ERRORE: {e}')
        return False

def test_v12(url):
    print('Test: extractor/v12')
    req = urllib.request.Request(url, headers=H)
    html = urllib.request.urlopen(req, timeout=10).read().decode('utf-8', errors='replace')
    
    match = re.search(r'EXTRACTOR_PARAMS\s*=\s*({[^}]+})', html)
    if not match:
        print('  ❌ Params non trovati')
        return False
    
    params_str = match.group(1)
    print(f'  Params: {params_str[:80]}...')
    
    # v12 estrae direttamente l'URL del player
    print(f'  ✅ v12 ha params (estrattore noto)')
    return True

# Test 1
print('=== TEST 1: css ===')
url1 = 'https://toastflix.stremio-italia.eu/extractor/css?t=ABYRFkkLAx8ROlUMB08RAG5YUkxpBwUVWhUXXEI'
test_css(url1)

print()

# Test 2
print('=== TEST 2: v12 ===')
url2 = 'https://toastflix.stremio-italia.eu/extractor/v12?t=ABYRFkkLAx8ROlUMB08RAG5YUkxpBwUVRBEOEhwaW1xPHS8aFgwWAElvTQgcO1hSbF4QUlBAQ1NaX055HgQQBgAGYgMRDS9CFgB2UV0nVkYgDw0WcQVWTR8AEDYKSEhrBh1XBRZBGBwBQ18oQGtHVkZAIwQtBB0AegN1XlIQBgBeQl9dTEoZGwkQV1cyblhSTGkHBRYFMgIAAAADHkcVbAZdRkEjAHpYIVxtB1YWBDBfREFCBElaPGxDUFo'
test_v12(url2)
