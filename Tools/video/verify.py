"""Checks build/video/leaf.mp4 as a viewer gets it, and writes what a person needs to look at.

- sheet.png: a frame every second, ten to a row, to read the film at a glance.
- lines.png: for each narration line, the frame as the line ends, to see the screen did what the voice said.
- Loudness (target -16 LUFS integrated, true peak under -1 dBTP), size, faststart.
- Whisper on the final mix against the script: every line can be heard.
- OCR of every second against strings that would be personal: a home path, a user name, the owner's vault.
Exits non-zero when a check fails.

Usage: python3 -I Tools/video/verify.py [folder with leaf.mp4, default build/video]
"""
import difflib
import json
import pathlib
import re
import subprocess
import sys
import tempfile

HERE = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import voice  # noqa: E402

VIDEO = HERE.parent.parent / "build/video"
OUT = pathlib.Path(sys.argv[1]) if len(sys.argv) > 1 else VIDEO
FILM = OUT / "leaf.mp4"
PLAN = json.loads((VIDEO / "work/plan.json").read_text())
PERSONAL = [r"/Users/", r"Mobile Documents", r"irsh-world", r"irshath(?!\.com)", r"\bIrshath\b", r"@gmail", r"Library/"]
failures = []


def check(ok, message):
    print(("ok    " if ok else "FAIL  ") + message)
    if not ok:
        failures.append(message)


def ffmpeg(*args):
    return subprocess.run(["ffmpeg", "-hide_banner", *args], capture_output=True, text=True)


def frames_at(times, folder, width):
    paths = []
    for index, t in enumerate(times):
        path = folder / f"{index:03d}.png"
        subprocess.run(["ffmpeg", "-loglevel", "error", "-y", "-ss", f"{t:.3f}", "-i", str(FILM), "-frames:v", "1",
                        "-vf", f"scale={width}:-2", str(path)], check=True)
        paths.append(path)
    return paths


def tile(paths, out, columns):
    rows = (len(paths) + columns - 1) // columns
    subprocess.run(["ffmpeg", "-loglevel", "error", "-y", "-framerate", "1", "-i", str(paths[0].parent / "%03d.png"),
                    "-vf", f"tile={columns}x{rows}:padding=6:color=white", "-frames:v", "1", str(out)], check=True)


def letters(text):
    return re.sub(r"[^a-z]", "", text.lower().replace(" dot ", "."))


def main():
    probe = json.loads(subprocess.run(["ffprobe", "-v", "error", "-show_format", "-show_streams", "-of", "json", str(FILM)],
                                      capture_output=True, text=True, check=True).stdout)
    video = next(s for s in probe["streams"] if s["codec_type"] == "video")
    duration = float(probe["format"]["duration"])
    size = int(probe["format"]["size"]) / 1e6
    check(video["codec_name"] == "h264" and video["pix_fmt"] == "yuv420p", f"H.264 {video['width']}x{video['height']} {video['pix_fmt']}")
    check(size < 20, f"{size:.1f} MB for {duration:.1f} s")
    head = FILM.read_bytes()[:4096]
    check(head.find(b"moov") != -1 and (head.find(b"mdat") == -1 or head.find(b"moov") < head.find(b"mdat")), "moov before mdat (faststart)")

    log = ffmpeg("-i", str(FILM), "-af", "ebur128=peak=true", "-f", "null", "-").stderr
    loudness = float(re.findall(r"I:\s+([-\d.]+) LUFS", log)[-1])
    peak = float(re.findall(r"Peak:\s+([-\d.]+) dBFS", log)[-1])
    check(abs(loudness + 16) <= 1, f"integrated loudness {loudness} LUFS (target -16)")
    check(peak <= -1, f"true peak {peak} dBTP")

    with tempfile.TemporaryDirectory() as temp:
        folder = pathlib.Path(temp)
        seconds = frames_at([t + 0.5 for t in range(int(duration))], folder, 384)
        tile(seconds, OUT / "sheet.png", 10)
        read = subprocess.run([str(VIDEO / "bin/ocr"), *map(str, frames_at([t + 0.5 for t in range(int(duration))], folder, 1920))],
                              capture_output=True, text=True, check=True).stdout
        flagged = [(line.split("\t")[0], pattern) for line in read.splitlines() for pattern in PERSONAL
                   if re.search(pattern, line.split("\t", 1)[-1])]
        check(not flagged, f"no personal strings on screen ({len(seconds)} frames read)" + "".join(f"\n      {p}: {m}" for p, m in flagged))

    with tempfile.TemporaryDirectory() as temp:
        folder = pathlib.Path(temp)
        ends = [scene["start"] + line["t"] + line["dur"] for scene in PLAN["scenes"] for line in scene["lines"]]
        tile(frames_at(ends, folder, 480), OUT / "lines.png", 4)
        print("lines.png, frame at the end of each line:")
        index = 0
        for scene in PLAN["scenes"]:
            for line in scene["lines"]:
                print(f"  {index:2d}  {scene['start'] + line['t']:6.2f}  {line['caption']}")
                index += 1

    # Each line cut from the final mix where the plan puts it, so a line that is missing, garbled, or out of place
    # fails here. Whisper hears one line at a time better than the whole film, which it trims at the end.
    weak = []
    with tempfile.TemporaryDirectory() as temp:
        for scene in PLAN["scenes"]:
            for line in scene["lines"]:
                start = scene["start"] + line["t"]
                cut = pathlib.Path(temp) / "line.mp3"
                subprocess.run(["ffmpeg", "-loglevel", "error", "-y", "-ss", f"{max(0, start - 0.2):.3f}", "-t", f"{line['dur'] + 0.4:.3f}",
                                "-i", str(FILM), "-vn", "-ac", "1", "-b:a", "64k", str(cut)], check=True)
                heard = json.loads(voice.post(voice.STT, cut.read_bytes(), "application/octet-stream"))["result"]["text"]
                score = difflib.SequenceMatcher(None, letters(line["say"]), letters(heard)).ratio()
                if score < 0.85:
                    weak.append(f"{start:.1f}s {score:.2f} said {line['say']!r} heard {heard.strip()!r}")
    check(not weak, "every line is heard at its planned time in the final mix" + "".join(f"\n      {w}" for w in weak))
    print(f"sheet: {OUT / 'sheet.png'}\nlines: {OUT / 'lines.png'}")
    if failures:
        sys.exit(f"{len(failures)} checks failed")


main()
