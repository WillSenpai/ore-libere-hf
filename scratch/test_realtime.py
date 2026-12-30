import urllib.request, json, sys
sys.stdout.reconfigure(encoding='utf-8', errors='replace')

UA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/146.0.0.0 Safari/537.36"
H = {
    "User-Agent": UA,
    "Referer": "https://realtime.it/",
    "Origin": "https://realtime.it",
    "Accept": "*/*",
}

def get(url):
    req = urllib.request.Request(url, headers=H)
    return urllib.request.urlopen(req, timeout=20).read()

# 1. token
token_url = "https://public.aurora.enhanced.live/site/page/bake-off-italia-celebrity-edition/?include=default&filter[environment]=realtime&v=2&parent_slug=programmi-real-time"
data = json.loads(get(token_url))
realm = data.get("userMeta", {}).get("realm", {}) or {}
print("realm keys:", list(realm.keys()))
token = realm.get("X-REALM-IT") or realm.get("X-REALM-DPLAY")
realm_param = "realm=it" if realm.get("X-REALM-IT") else "realm=dplay"
print("token len:", len(token) if token else None)

# 2. playback
body = json.dumps({
    "deviceInfo": {"adBlocker": False, "drmSupported": False, "hdrCapabilities": ["SDR"], "hwDecodingCapabilities": [], "soundCapabilities": ["STEREO"]},
    "wisteriaProperties": {},
    "videoId": "32937",
}).encode()
h2 = dict(H)
h2.update({"Content-Type": "application/json", "X-disco-client": "WEB:UNKNOWN:wbdatv:2.1.9", "X-disco-params": realm_param, "Authorization": f"Bearer {token}"})
req = urllib.request.Request("https://public.aurora.enhanced.live/playback/v3/videoPlaybackInfo", data=body, headers=h2, method="POST")
pb = json.loads(urllib.request.urlopen(req, timeout=20).read())
streaming = (pb.get("data") or {}).get("attributes", {}).get("streaming", [])
print("streaming items:", [(s.get("type"), s.get("url", "")[:90]) for s in streaming])
hls = next((s for s in streaming if s.get("type") == "hls"), None)
if not hls:
    print("NESSUN HLS"); sys.exit(1)
url = hls["url"]
print("HLS URL:", url[:120])

# 3. prova a leggere il master playlist
m3u8 = get(url).decode("utf-8", errors="replace")
print("--- master playlist (primi 600 char) ---")
print(m3u8[:600])
open("scratch/realtime_result.txt", "w").write(url + "\n" + m3u8)
