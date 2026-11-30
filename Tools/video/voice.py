"""Narration clips from Deepgram Aura-2 on Workers AI, cached by what they are made from, with Whisper's word timings.

A clip is `<cache>/<sha>.wav` and its words `<cache>/<sha>.words.json`; the hash covers model, speaker, format and text,
so a re-render with the same script calls nothing and bills nothing.
"""
import datetime
import hashlib
import json
import os
import pathlib
import subprocess
import time
import urllib.request

ACCOUNT = "c2e2f72ef84bde8153ab9f92af180db5"
API = f"https://api.cloudflare.com/client/v4/accounts/{ACCOUNT}/ai/run"
TTS = "@cf/deepgram/aura-2-en"
STT = "@cf/openai/whisper"
FORMAT = {"encoding": "linear16", "container": "wav", "sample_rate": 24000}
CONFIG = pathlib.Path.home() / "Library/Preferences/cloudflare/config/default.json"


def token():
    config = json.loads(CONFIG.read_text())
    expires = datetime.datetime.fromisoformat(config["expiration_time"].replace("Z", "+00:00"))
    if expires - datetime.datetime.now(datetime.timezone.utc) < datetime.timedelta(minutes=5):
        subprocess.run(["cf", "auth", "whoami"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=False)
        config = json.loads(CONFIG.read_text())
    return config["oauth_token"]


def post(model, body, content_type):
    for attempt in range(4):
        request = urllib.request.Request(f"{API}/{model}", data=body, method="POST", headers={
            "Authorization": f"Bearer {token()}", "Content-Type": content_type})
        try:
            with urllib.request.urlopen(request, timeout=120) as response:
                return response.read()
        except urllib.error.HTTPError as error:
            if error.code < 500 and error.code != 429:
                raise SystemExit(f"{model}: HTTP {error.code} {error.read()[:300]!r}")
        except urllib.error.URLError:
            pass
        time.sleep(2 * (attempt + 1))
    raise SystemExit(f"{model}: no answer after retries")


def key(text, speaker):
    return hashlib.sha256(json.dumps([TTS, speaker, FORMAT, text]).encode()).hexdigest()[:20]


def clip(text, speaker, cache):
    """The clip's wav path and Whisper's words for it, making either only when the cache lacks it."""
    cache.mkdir(parents=True, exist_ok=True)
    name = key(text, speaker)
    wav = cache / f"{name}.wav"
    if not wav.exists():
        audio = post(TTS, json.dumps({"text": text, "speaker": speaker, **FORMAT}).encode(), "application/json")
        if audio[:4] != b"RIFF":
            raise SystemExit(f"Aura-2 answered with no audio for {text!r}: {audio[:200]!r}")
        partial = wav.with_suffix(".part")
        partial.write_bytes(audio)
        # Aura streams the wav with an unknown length in its header; a rewrite gives every reader the true one.
        subprocess.run(["ffmpeg", "-loglevel", "error", "-y", "-i", str(partial), "-c:a", "pcm_s16le", "-f", "wav",
                        str(wav.with_suffix(".tmp"))], check=True)
        wav.with_suffix(".tmp").rename(wav)
        partial.unlink()
    words = cache / f"{name}.words.json"
    if not words.exists():
        result = json.loads(post(STT, wav.read_bytes(), "application/octet-stream"))["result"]
        partial = words.with_suffix(".part")
        partial.write_text(json.dumps({"text": result.get("text", ""), "words": result.get("words", [])}, indent=1))
        partial.rename(words)
    return wav, json.loads(words.read_text())


def duration(wav):
    out = subprocess.run(["ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", str(wav)],
                         capture_output=True, text=True, check=True).stdout
    return float(out)
