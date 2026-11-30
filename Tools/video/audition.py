"""Says one line in several Aura-2 voices and measures each: speaking rate, pitch median and spread, peak level, and
whether Whisper hears the words that were sent. Writes a table to stdout and the clips to the cache.

Usage: python3 -I Tools/video/audition.py <cache dir> [voice ...]
"""
import array
import math
import pathlib
import re
import statistics
import subprocess
import sys

sys.path.insert(0, str(pathlib.Path(__file__).parent))
import voice  # noqa: E402

LINE = "Command L turns it into a to-do. Done with the roadmap? Press it again, and it's ticked off. Get Leaf at leaf dot irshath dot com."
VOICES = ["thalia", "andromeda", "helena", "luna", "apollo", "orion"]


def samples(wav, rate):
    raw = subprocess.run(["ffmpeg", "-loglevel", "error", "-i", str(wav), "-ac", "1", "-ar", str(rate), "-f", "s16le", "-"],
                         capture_output=True, check=True).stdout
    return array.array("h", raw)


def speech_span(wav):
    """Seconds from the first sound to the last, and the total pause time inside it (gaps of 150 ms or more)."""
    log = subprocess.run(["ffmpeg", "-hide_banner", "-i", str(wav), "-af", "silencedetect=n=-40dB:d=0.15", "-f", "null", "-"],
                         capture_output=True, text=True).stderr
    starts = [float(x) for x in re.findall(r"silence_start: ([\d.]+)", log)]
    ends = [float(x) for x in re.findall(r"silence_end: ([\d.]+)", log)]
    total = voice.duration(wav)
    first = ends[0] if starts and starts[0] < 0.01 else 0.0
    last = starts[-1] if starts and (len(ends) < len(starts)) else total
    inner = sum(e - s for s, e in zip(starts, ends) if s > first + 0.01 and e < last - 0.01)
    return last - first, inner


def pitch(wav):
    """Fundamental frequency every 20 ms by normalized autocorrelation at 8 kHz, voiced frames only."""
    rate, size, hop = 8000, 320, 160
    x = samples(wav, rate)
    lags = range(rate // 400, rate // 70)
    found = []
    for start in range(0, len(x) - size - lags[-1], hop):
        frame = x[start:start + size]
        energy = sum(v * v for v in frame)
        if energy < size * 300 ** 2:
            continue
        best, best_lag = 0.0, 0
        for lag in lags:
            other = x[start + lag:start + lag + size]
            corr = sum(a * b for a, b in zip(frame, other))
            norm = math.sqrt(energy * sum(v * v for v in other)) or 1
            if corr / norm > best:
                best, best_lag = corr / norm, lag
        if best > 0.75:
            found.append(rate / best_lag)
    return found


def peak_db(wav):
    log = subprocess.run(["ffmpeg", "-hide_banner", "-i", str(wav), "-af", "astats=measure_overall=Peak_level:measure_perchannel=none",
                          "-f", "null", "-"], capture_output=True, text=True).stderr
    return float(re.findall(r"Peak level dB: ([-\d.]+)", log)[-1])


def words(text):
    return re.findall(r"[a-z0-9]+", text.lower().replace("to-do", "todo"))


def mismatch(sent, heard):
    """Word edit distance over the words sent: 0 means Whisper heard exactly what was meant."""
    a, b = words(sent), words(heard)
    row = list(range(len(b) + 1))
    for i, wa in enumerate(a, 1):
        prev, row[0] = row[0], i
        for j, wb in enumerate(b, 1):
            prev, row[j] = row[j], min(row[j] + 1, row[j - 1] + 1, prev + (wa != wb))
    return row[-1] / len(a)


def main():
    cache = pathlib.Path(sys.argv[1])
    print(f"line: {LINE}\n")
    print(f"{'voice':10} {'wpm':>5} {'pause s':>7} {'F0 Hz':>6} {'F0 sd st':>8} {'peak dB':>7} {'WER':>5}  heard")
    for speaker in sys.argv[2:] or VOICES:
        wav, heard = voice.clip(LINE, speaker, cache)
        span, pauses = speech_span(wav)
        f0 = pitch(wav)
        median = statistics.median(f0)
        spread = statistics.pstdev([12 * math.log2(f / median) for f in f0])
        wpm = len(LINE.split()) / span * 60
        print(f"{speaker:10} {wpm:5.0f} {pauses:7.2f} {median:6.0f} {spread:8.2f} {peak_db(wav):7.1f} {mismatch(LINE, heard['text']):5.2f}  {heard['text'].strip()}")


main()
