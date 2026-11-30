"""Leaf's product video, from Tools/video/film.json to build/video/leaf.mp4.

Each scene is a list of beats. A beat starts when the one before it ends and may say a line, press keys, type, or run
a command in the drawn terminal; it ends when its line and its actions are done, plus a pause. Actions can be timed
to a spoken word ("@turns", "@K+0.2"), from Whisper's timings of the clip, so the screen moves as the voice says it.

Usage: python3 -I Tools/video/film.py plan|record|record-remote|audio|captions|render|verify|all

`record` films the real windows with ScreenCaptureKit and needs an unlocked screen; `record-remote` makes a draft
from in-app snapshots of the Debug build when the screen is locked. `all` uses `record`.
"""
import hashlib
import json
import os
import pathlib
import random
import re
import shutil
import subprocess
import sys
import time

HERE = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import voice  # noqa: E402

ROOT = HERE.parent.parent
OUT = ROOT / "build/video"
WORK = OUT / "work"
CACHE = OUT / "cache/voice"
BIN = OUT / "bin"
VAULT = OUT / "vault/Notes"
APP = OUT / "dd/Build/Products/Release/Leaf.app"
BUNDLE = "com.irshath.Leaf.video"
FILM = json.loads((HERE / "film.json").read_text())

LEAD = 0.5
GAP = 0.35
TAIL = 0.4
CAPTION_TERMS = [("Shift Command R", "⇧⌘R"), ("Command K", "⌘K"), ("Command L", "⌘L"), ("Command P", "⌘P")]


def results():
    """Where the outputs go: build/video for footage of the screen, build/video/draft for in-app snapshots, so a
    draft can't be taken for the release film."""
    source = (WORK / "takes/source").read_text().strip() if (WORK / "takes/source").exists() else "screen"
    folder = OUT if source == "screen" else OUT / "draft"
    folder.mkdir(parents=True, exist_ok=True)
    return folder


def caption_text(beat):
    text = beat.get("caption", beat["say"])
    for spoken, shown in CAPTION_TERMS:
        text = text.replace(spoken, shown)
    return text


def keystroke_delays(text):
    """Seconds before each character, as a person types: uneven, slower around spaces and shifted symbols."""
    rng = random.Random(hashlib.sha256(text.encode()).digest())
    delays = []
    for index, char in enumerate(text):
        delay = rng.uniform(0.055, 0.13)
        if char == " ":
            delay += rng.uniform(0.01, 0.06)
        if char in "#@" or char.isupper():
            delay += rng.uniform(0.08, 0.16)
        if index and rng.random() < 0.08:
            delay += rng.uniform(0.12, 0.25)
        delays.append(0.0 if index == 0 else delay)
    return delays


def word_time(anchor, words, line):
    """The time in its clip of a word the line says, from "@word" or "@word+0.2"."""
    match = re.fullmatch(r"@([^+\-]+)([+\-][\d.]+)?", anchor)
    if not match:
        raise SystemExit(f"bad anchor {anchor!r}")
    wanted = match.group(1).lower()
    for word in words:
        parts = re.findall(r"[a-z0-9']+", word["word"].lower())
        if wanted in parts:
            return word["start"] + float(match.group(2) or 0)
    raise SystemExit(f"{anchor!r}: Whisper heard no such word in {line!r}: {[w['word'] for w in words]}")


def plan():
    speaker = FILM["voice"]
    film_t = 0.0
    scenes = []
    commands = 0
    for scene in FILM["scenes"]:
        cursor = LEAD
        lines, events, cameras, term = [], [], [], []
        for beat in scene["beats"]:
            start = cursor + beat.get("pause", 0)
            end = start
            words = []
            if "say" in beat:
                wav, heard = voice.clip(beat["say"], speaker, CACHE)
                duration = voice.duration(wav)
                words = heard["words"]
                lines.append({"t": start, "dur": duration, "wav": str(wav), "say": beat["say"],
                              "caption": caption_text(beat), "heard": heard["text"].strip()})
                end = start + duration
            if "cam" in beat:
                cameras.append({"t": start + beat["cam"].get("delay", 0), **beat["cam"]})
            actions = list(beat.get("do", []))
            if "key" in beat:
                actions.append({"at": 0, "key": beat["key"]})
            for action in actions:
                at = action["at"]
                t = start + (word_time(at, words, beat.get("say", "")) if isinstance(at, str) else at)
                if "key" in action:
                    events.append({"t": t, "kind": "key", "to": "leaf", "combo": action["key"]})
                    end = max(end, t + 0.2)
                elif "type" in action:
                    for char, delay in zip(action["type"], keystroke_delays(action["type"])):
                        t += delay
                        events.append({"t": t, "kind": "type", "to": "leaf", "text": char})
                    end = max(end, t + 0.2)
                elif "term" in action:
                    for char, delay in zip(action["term"], keystroke_delays(action["term"])):
                        t += delay
                        term.append({"t": t, "text": char})
                    t += 0.35
                    commands += 1
                    output = WORK / f"term-{commands}.txt"
                    term.append({"t": t, "text": "\n", "output": str(output)})
                    events.append({"t": t, "kind": "run", "cwd": str(VAULT), "out": str(output),
                                   "cmd": ["LEAF_APP=" + str(APP), *shell_words(action["term"])]})
                    end = max(end, t + 0.4)
            cursor = end + beat.get("hold", GAP)
        duration = cursor + TAIL
        scenes.append({"id": scene["id"], "start": film_t, "duration": duration, "lines": lines, "events": events,
                       "cameras": cameras, "term": term, "terminal": scene.get("terminal"), "card": scene.get("card"),
                       "enter": scene.get("enter", False), "prep": scene.get("prep", []),
                       "take": str(WORK / "takes" / scene["id"]), "records": "card" not in scene})
        film_t += duration
    result = {"size": FILM["size"], "fps": FILM["fps"], "duration": film_t, "window": FILM["window"],
              "icon": str(WORK / "icon.png"), "scenes": scenes}
    WORK.mkdir(parents=True, exist_ok=True)
    (WORK / "plan.json").write_text(json.dumps(result, indent=1, ensure_ascii=False))
    words = sum(len(line["say"].split()) for s in scenes for line in s["lines"])
    print(f"plan: {len(scenes)} scenes, {film_t:.1f} s, {words} words, {words / film_t * 60:.0f} wpm overall")
    for s in scenes:
        for line in s["lines"]:
            print(f"  {s['start'] + line['t']:6.2f}  {line['dur']:4.1f}s  {line['say']}")
    return result


def shell_words(command):
    """The command as the drawn terminal shows it, with `leaf` run from this build."""
    words = command.split()
    if words[0] == "leaf":
        words[0] = str(BIN / "leaf")
    return words


def windows_of(pid):
    out = subprocess.run([str(BIN / "windowid"), str(pid)], capture_output=True, text=True).stdout.split()
    return out


def launch():
    """A fresh Leaf on a fresh vault, with this build's own settings cleared: every run records the same thing."""
    subprocess.run([sys.executable, "-I", str(HERE / "vault.py"), str(VAULT)], check=True)
    subprocess.run(["defaults", "delete", BUNDLE], stderr=subprocess.DEVNULL, check=False)
    process = subprocess.Popen([str(APP / "Contents/MacOS/Leaf"), "-NotebookLibrary", str(VAULT),
                                "-NSRequiresAquaSystemAppearance", "YES"],
                               stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    for _ in range(100):
        if windows_of(process.pid):
            break
        time.sleep(0.1)
    else:
        process.kill()
        raise SystemExit("Leaf showed no window")
    time.sleep(1.0)
    return process


def record():
    result = json.loads((WORK / "plan.json").read_text())
    app = launch()
    try:
        x, y, w, h = result["window"]
        for index, scene in enumerate(result["scenes"]):
            if not scene["records"]:
                continue
            take = pathlib.Path(scene["take"])
            take.mkdir(parents=True, exist_ok=True)
            prep = [{"t": 0, "kind": "frame", "to": "leaf", "rect": [x, y, w, h]},
                    {"t": 0.05, "kind": "activate", "to": "leaf"}]
            if index == 0:
                prep.append({"t": 0.4, "kind": "key", "to": "leaf", "combo": "cmd+shift+b"})
            for offset, combo in enumerate(scene["prep"]):
                prep.append({"t": 0.6 + 0.15 * offset, "kind": "key", "to": "leaf", "combo": combo["key"]})
            prep.append({"t": 1.0, "kind": "still", "to": "leaf", "out": str(take / "leaf.png")})
            spec = {"out": str(take), "duration": scene["duration"], "fps": FILM["captureFps"],
                    "windows": [{"name": "leaf", "pid": app.pid}], "prep": prep, "events": scene["events"]}
            (take / "plan.json").write_text(json.dumps(spec, indent=1))
            subprocess.run([str(BIN / "wincap"), str(take / "plan.json")], check=True)
        icon()
        (WORK / "takes/source").write_text("screen\n")
    finally:
        app.terminate()
        app.wait(timeout=10)


class Remote:
    """Leaf's Debug build driven through its debug remote, one command at a time, each followed by a snapshot of the
    window drawn in-process. Needs no screen, so it works while the Mac is locked; the frames are stills timed by the
    plan, not a live recording, and the toolbar's glass may draw differently from the screen."""

    APP = OUT / "dd/Build/Products/Debug/Leaf.app"

    def __init__(self):
        subprocess.run([sys.executable, "-I", str(HERE / "vault.py"), str(VAULT)], check=True)
        subprocess.run(["defaults", "delete", BUNDLE], stderr=subprocess.DEVNULL, check=False)
        self.commands = WORK / "remote.txt"
        self.commands.write_text("")
        self.process = subprocess.Popen([str(self.APP / "Contents/MacOS/Leaf"), "-debugCommandFile", str(self.commands),
                                         "-NotebookLibrary", str(VAULT), "-NSRequiresAquaSystemAppearance", "YES"],
                                        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        self.shots = 0
        time.sleep(3)

    def send(self, *lines):
        with self.commands.open("a") as file:
            file.write("".join(line + "\n" for line in lines))

    def snapshot(self, path, settle=0.12):
        self.shots += 1
        marker = pathlib.Path(path)
        marker.unlink(missing_ok=True)
        self.send(f"wait {settle}", f"snapshot {marker}")
        for _ in range(400):
            if marker.exists() and marker.stat().st_size > 0:
                time.sleep(0.02)
                return
            time.sleep(0.025)
        raise SystemExit(f"no snapshot {marker}")

    def act(self, event):
        if event["kind"] == "key":
            *mods, name = event["combo"].split("+")
            self.send(f"key {name} {' '.join(mods)}".strip())
        elif event["kind"] == "type":
            self.send(f"type {event['text']}" if event["text"] != "\n" else "key return")
        elif event["kind"] == "run":
            env = dict(os.environ, LEAF_APP=str(self.APP))
            with open(event["out"], "w") as out:
                subprocess.run(event["cmd"][1:], cwd=event["cwd"], env=env, stdout=out, stderr=subprocess.STDOUT, check=False)

    def take(self, scene, first):
        take = pathlib.Path(scene["take"])
        if take.exists():
            shutil.rmtree(take)
        take.mkdir(parents=True)
        x, y, w, h = FILM["window"]
        if first:
            self.send(f"window {w} {h}", "fakekey", "key b cmd shift")
        for combo in scene["prep"]:
            *mods, name = combo["key"].split("+")
            self.send(f"key {name} {' '.join(mods)}".strip())
        frames = [(0.0, take / "f-0000.png")]
        self.snapshot(frames[0][1], settle=0.6)
        for index, event in enumerate(sorted(scene["events"], key=lambda e: e["t"]), 1):
            self.act(event)
            path = take / f"f-{index:04d}.png"
            self.snapshot(path, settle=0.9 if event["kind"] == "run" else 0.15)
            frames.append((event["t"] + 0.05, path))
        shutil.copy(frames[0][1], take / "leaf.png")
        listing = take / "frames.txt"
        with listing.open("w") as file:
            for (t, path), following in zip(frames, frames[1:] + [(scene["duration"], None)]):
                file.write(f"file '{path.name}'\nduration {max(following[0] - t, 0.001):.4f}\n")
            file.write(f"file '{frames[-1][1].name}'\n")
        subprocess.run(["ffmpeg", "-loglevel", "error", "-y", "-f", "concat", "-safe", "0", "-i", str(listing),
                        "-r", str(FILM["captureFps"]), "-fps_mode", "cfr", "-c:v", "libx264", "-crf", "10",
                        "-pix_fmt", "yuv444p", str(take / "leaf.mov")], check=True)
        print(f"  {scene['id']}: {len(frames)} snapshots")

    def close(self):
        self.process.terminate()
        self.process.wait(timeout=10)


def record_remote():
    result = json.loads((WORK / "plan.json").read_text())
    remote = Remote()
    try:
        for index, scene in enumerate(s for s in result["scenes"] if s["records"]):
            remote.take(scene, first=index == 0)
    finally:
        remote.close()
    subprocess.run([str(BIN / "appicon"), str(Remote.APP), str(WORK / "icon.png")], check=True)
    (WORK / "takes/source").write_text("draft\n")


def icon():
    subprocess.run([str(BIN / "appicon"), str(APP), str(WORK / "icon.png")], check=True)


def audio():
    result = json.loads((WORK / "plan.json").read_text())
    clips = [(s["start"] + line["t"], line["wav"]) for s in result["scenes"] for line in s["lines"]]
    inputs, filters = [], []
    for index, (t, wav) in enumerate(clips):
        inputs += ["-i", wav]
        ms = int(round(t * 1000))
        filters.append(f"[{index}:a]aresample=48000,adelay={ms}|{ms}[c{index}]")
    mix = "".join(f"[c{i}]" for i in range(len(clips)))
    total = result["duration"]
    graph = ";".join(filters) + f";{mix}amix=inputs={len(clips)}:normalize=0,apad,atrim=0:{total:.3f}[mix]"
    raw = WORK / "voice-raw.wav"
    subprocess.run(["ffmpeg", "-loglevel", "error", "-y", *inputs, "-filter_complex", graph, "-map", "[mix]",
                    "-ac", "1", str(raw)], check=True)
    # Two passes, so the whole film lands on -16 LUFS rather than a guess from its first seconds.
    log = subprocess.run(["ffmpeg", "-hide_banner", "-i", str(raw), "-af",
                          "loudnorm=I=-16:TP=-1.5:LRA=11:print_format=json", "-f", "null", "-"],
                         capture_output=True, text=True).stderr
    measured = json.loads(log[log.rindex("{"):log.rindex("}") + 1])
    second = (f"loudnorm=I=-16:TP=-1.5:LRA=11:measured_I={measured['input_i']}:measured_TP={measured['input_tp']}:"
              f"measured_LRA={measured['input_lra']}:measured_thresh={measured['input_thresh']}:"
              f"offset={measured['target_offset']}:linear=true")
    subprocess.run(["ffmpeg", "-loglevel", "error", "-y", "-i", str(raw), "-af", second, "-ar", "48000", "-ac", "2",
                    str(WORK / "voice.wav")], check=True)
    print(f"audio: {len(clips)} clips, {total:.1f} s")


def stamp(seconds):
    return f"{int(seconds // 3600):02d}:{int(seconds % 3600 // 60):02d}:{seconds % 60:06.3f}"


def captions():
    result = json.loads((WORK / "plan.json").read_text())
    cues = ["WEBVTT", ""]
    for scene in result["scenes"]:
        for line in scene["lines"]:
            start = scene["start"] + line["t"]
            cues += [f"{stamp(start)} --> {stamp(start + line['dur'] + 0.2)}", line["caption"], ""]
    (results() / "leaf.vtt").write_text("\n".join(cues))
    print(f"captions: {results() / 'leaf.vtt'}")


def render():
    result = json.loads((WORK / "plan.json").read_text())
    width, height = result["size"]
    picture = WORK / "picture.mp4"
    compose = subprocess.Popen([str(BIN / "compose"), str(WORK / "plan.json")], stdout=subprocess.PIPE)
    subprocess.run(["ffmpeg", "-loglevel", "error", "-y", "-f", "rawvideo", "-pix_fmt", "bgra", "-s", f"{width}x{height}",
                    "-r", str(result["fps"]), "-i", "-", "-c:v", "libx264", "-preset", "veryfast", "-crf", "8",
                    "-pix_fmt", "yuv444p", str(picture)], stdin=compose.stdout, check=True)
    if compose.wait() != 0:
        raise SystemExit("compose failed")
    final = results() / "leaf.mp4"
    for crf in (20, 22, 24, 26, 28):
        subprocess.run(["ffmpeg", "-loglevel", "error", "-y", "-i", str(picture), "-i", str(WORK / "voice.wav"),
                        "-c:v", "libx264", "-preset", "slow", "-crf", str(crf), "-tune", "animation",
                        "-pix_fmt", "yuv420p", "-profile:v", "high", "-c:a", "aac", "-b:a", "128k",
                        "-movflags", "+faststart", "-shortest", str(final)], check=True)
        size = final.stat().st_size / 1e6
        if size < 19:
            break
    print(f"render: {final} {size:.1f} MB at crf {crf}")
    poster_t = next(s for s in result["scenes"] if s["id"] == FILM.get("poster", "todos"))
    at = poster_t["start"] + poster_t["duration"] - 0.6
    subprocess.run(["ffmpeg", "-loglevel", "error", "-y", "-ss", f"{at:.2f}", "-i", str(picture), "-frames:v", "1",
                    "-q:v", "3", str(results() / "poster.jpg")], check=True)


def verify():
    subprocess.run([sys.executable, "-I", str(HERE / "verify.py"), str(results())], check=True)


STEPS = {"plan": plan, "record": record, "record-remote": record_remote, "audio": audio, "captions": captions, "render": render, "verify": verify}

if __name__ == "__main__":
    names = ["plan", "record", "audio", "captions", "render", "verify"] if sys.argv[1] == "all" else sys.argv[1:]
    for name in names:
        STEPS[name]()
