#!/usr/bin/env python3
"""Fit the terminal footage to the narration: every beat lasts at least as long as its line.

Reads the project's video.json (beats in seconds of the raw footage, one line per beat),
measures each line's MP3 with ffprobe, and writes:

  * schedule.json: the timeline the Remotion template and check_video.py both read;
  * the fitted footage: each beat cut out of the raw footage and followed by a freeze of
    its last frame long enough for its line (ffmpeg trim + tpad=stop_mode=clone + concat).

  hold = max(0, lead + line + gap - (f1 - f0))

Times in schedule.json: c0/c1 are seconds of the fitted footage; the composition starts
it at `intro` seconds. Without a voice (video.json "voice": null, or --silent) each beat
gets the reading time of its caption instead of a line duration.

  fit_schedule.py video.json --footage out/terminal.mp4 --voice-dir remotion/public/voice \\
      --out remotion/public/terminal-timed.mp4 --schedule remotion/src/schedule.json
  fit_schedule.py video.json --durations durations.json --schedule s.json --dry-run
"""
import argparse
import json
import math
import os
import shutil
import subprocess
import sys

INTRO_AT = 0.25   # the intro line starts this long after the video starts
END_AT = 0.5      # the end line starts this long after the end card appears
FADE = 0.25       # a highlight box fades in and out over this long (Demo.jsx)
CAPTION_MIN = 0.6  # a caption fades in over 0.3 s and out over 0.25 s (Demo.jsx)


def tool(name, explicit):
    """Resolve ffmpeg/ffprobe: --flag, then $FFMPEG/$FFPROBE, then $TOOLS/bin, then PATH."""
    cand = explicit or os.environ.get(name.upper())
    if not cand and os.environ.get("TOOLS"):
        cand = os.path.join(os.environ["TOOLS"], "bin", name)
    cand = cand or shutil.which(name)
    if not cand or not os.path.exists(cand):
        sys.exit(f"{name} not found: pass --{name} or set {name.upper()} (scripts/fetch_tools.sh gets a static build)")
    return cand


def probe_duration(ffprobe, path):
    r = subprocess.run([ffprobe, "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", path],
                       capture_output=True, text=True)
    try:
        return float(r.stdout.strip())
    except ValueError:
        sys.exit(f"ffprobe could not read the duration of {path}: {r.stderr.strip()[:200]}")


def reading_time(text):
    """Seconds a viewer needs to read a caption with the sound off."""
    words = len(str(text or "").replace("`", "").split())
    return round(max(1.5, 0.5 + words / 2.5), 2)


def line_of(block, where="?"):
    """The line id of an intro/beat/end block. A line is {"id", "text"}, the same shape el.py needs."""
    line = (block or {}).get("line")
    if line is None:
        return None
    if not isinstance(line, dict) or not line.get("id"):
        sys.exit(f"{where}: \"line\" must be an object {{\"id\": ..., \"text\": ...}}, got {json.dumps(line)}")
    return line["id"]


def probe_fps(ffprobe, path):
    r = subprocess.run([ffprobe, "-v", "error", "-select_streams", "v:0", "-show_entries", "stream=r_frame_rate",
                        "-of", "csv=p=0", path], capture_output=True, text=True)
    try:
        num, _, den = r.stdout.strip().partition("/")
        return float(num) / float(den or 1)
    except (ValueError, ZeroDivisionError):
        sys.exit(f"ffprobe could not read the frame rate of {path}: {r.stderr.strip()[:200]}")


def whole_frames(seconds, fps):
    """Round a hold UP to whole frames of the footage: tpad can only add whole frames, so an unrounded
    hold makes the fitted footage longer than the schedule by up to one frame per beat."""
    if not fps:
        return round(seconds, 3)
    return round(math.ceil(seconds * fps - 1e-6) / fps, 4)


def build(spec, durations, silent, footage_fps=None):
    lead = float(spec.get("lead", 0.15))
    gap = float(spec.get("gap", 0.3))
    beats_in = spec.get("beats") or []
    if not beats_in:
        sys.exit("video.json has no beats")

    frame_fps = footage_fps or (spec.get("footage") or {}).get("fps")

    def dur(block, fallback_text, where):
        lid = line_of(block, where)
        if silent or not lid:
            return reading_time(fallback_text)
        if lid not in durations:
            sys.exit(f"no duration for line {lid!r}: generate its MP3 or pass --durations")
        return float(durations[lid])

    beats, c, prev_f1 = [], 0.0, None
    for i, b in enumerate(beats_in):
        f0, f1 = float(b["f0"]), float(b["f1"])
        if f1 <= f0:
            sys.exit(f"beat {i}: f1 ({f1}) must be after f0 ({f0})")
        if prev_f1 is not None and f0 < prev_f1 - 1e-6:
            sys.exit(f"beat {i} starts at {f0}, before beat {i - 1} ends ({prev_f1})")
        if prev_f1 is not None and f0 > prev_f1 + 1e-6:
            print(f"note: footage {prev_f1}-{f0} s falls between beats {i - 1} and {i} and is cut", file=sys.stderr)
        prev_f1 = f1
        where = f"beat {i}" + (f" ({b['name']})" if b.get("name") else "")
        d = dur(b, b.get("caption"), where)
        length = f1 - f0
        hold = whole_frames(max(0.0, lead + d + gap - length), frame_fps)
        fitted = length + hold
        if fitted < CAPTION_MIN:
            sys.exit(f"{where}: {fitted:.2f} s is too short for its caption to fade in and out ({CAPTION_MIN} s)")
        for j, box in enumerate(b.get("boxes") or []):
            frm, until = float(box.get("from", 0)), float(box.get("until", 0.2))
            shown = fitted - frm - until
            if frm < 0 or until < 0 or shown < 2 * FADE:
                sys.exit(f"{where}, box {j}: from {frm} s and until {until} s leave {shown:.2f} s of a "
                         f"{fitted:.2f} s beat; a box needs at least {2 * FADE} s (fade in + fade out). "
                         f"Lower from/until or give the beat more time.")
        beats.append({"f0": f0, "f1": f1, "line": line_of(b, where), "dur": round(d, 3),
                      "c0": round(c, 3), "c1": round(c + fitted, 3), "hold": hold})
        c += fitted

    intro_cfg, end_cfg = spec.get("intro") or {}, spec.get("end") or {}
    intro_d = dur(intro_cfg, spec.get("tagline") or spec.get("title"), "intro")
    end_d = dur(end_cfg, spec.get("install") or spec.get("title"), "end")
    intro = max(float(intro_cfg.get("min", 2.4)), round(INTRO_AT + intro_d + 0.25, 2))
    end = max(float(end_cfg.get("min", 5.0)), round(END_AT + end_d + float(end_cfg.get("tail", 1.8)), 2))
    terminal = round(c, 3)
    return {
        "fps": int(spec.get("fps", 30)), "voice": not silent, "lead": lead, "gap": gap,
        "intro": intro, "intro_at": INTRO_AT, "intro_line": line_of(intro_cfg, "intro"),
        "intro_dur": round(intro_d, 3),
        "terminal": terminal, "end": end, "end_at": END_AT, "end_line": line_of(end_cfg, "end"),
        "end_dur": round(end_d, 3),
        "total": round(intro + terminal + end, 3), "beats": beats,
    }


def ffmpeg_cmd(ffmpeg, footage, out, sched, crf, alpha=False):
    parts, labels = [], []
    for i, b in enumerate(sched["beats"]):
        parts.append(f"[0:v]trim=start={b['f0']}:end={b['f1']},setpts=PTS-STARTPTS,"
                     f"tpad=stop_mode=clone:stop_duration={b['hold']}[v{i}]")
        labels.append(f"[v{i}]")
    graph = ";".join(parts) + ";" + "".join(labels) + f"concat=n={len(labels)}:v=1:a=0[out]"
    # With alpha (footage of floating windows on a transparent background), ProRes 4444 keeps it.
    codec = (["-c:v", "prores_ks", "-profile:v", "4444", "-pix_fmt", "yuva444p10le"] if alpha else
             ["-c:v", "libx264", "-crf", str(crf), "-preset", "fast", "-pix_fmt", "yuv420p"])
    return [ffmpeg, "-v", "error", "-y", "-i", footage, "-filter_complex", graph, "-map", "[out]",
            "-r", str(sched["fps"])] + codec + [out]


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    p.add_argument("spec", help="the project's video.json")
    p.add_argument("--footage", help="raw VHS footage (the high-res render)")
    p.add_argument("--out", help="fitted footage to write (e.g. remotion/public/terminal-timed.mp4)")
    p.add_argument("--schedule", required=True, help="schedule.json to write (e.g. remotion/src/schedule.json)")
    p.add_argument("--voice-dir", help="folder with one <line id>.mp3 per line")
    p.add_argument("--durations", help="JSON {line id: seconds}, instead of measuring MP3s")
    p.add_argument("--silent", action="store_true", help="no voice: size beats by caption reading time")
    p.add_argument("--crf", type=int, default=14)
    p.add_argument("--alpha", action="store_true", help="keep the footage's alpha: ProRes 4444 (.mov) out")
    p.add_argument("--ffmpeg")
    p.add_argument("--ffprobe")
    p.add_argument("--dry-run", action="store_true", help="write the schedule, print the ffmpeg command, encode nothing")
    a = p.parse_args(argv)

    spec = json.load(open(a.spec))
    silent = a.silent or spec.get("voice") is None
    durations = {}
    if not silent:
        if a.durations:
            durations = json.load(open(a.durations))
        elif a.voice_dir:
            ffprobe = tool("ffprobe", a.ffprobe)
            for f in sorted(os.listdir(a.voice_dir)):
                if f.endswith(".mp3"):
                    durations[f[:-4]] = round(probe_duration(ffprobe, os.path.join(a.voice_dir, f)), 3)
        else:
            sys.exit("pass --voice-dir or --durations (or --silent for a captions-only video)")

    footage_fps = None
    if a.footage:
        ffprobe = tool("ffprobe", a.ffprobe)
        footage_fps = probe_fps(ffprobe, a.footage)
        length = probe_duration(ffprobe, a.footage)
    sched = build(spec, durations, silent, footage_fps)

    if a.footage:
        last = sched["beats"][-1]["f1"]
        if last > length + 0.05:
            sys.exit(f"the last beat ends at {last} s but {a.footage} lasts {length:.2f} s: "
                     f"check the footage with check_video.py tape before fitting")
        sched["footage_duration"] = round(length, 3)
        sched["footage_fps"] = round(footage_fps, 3)

    os.makedirs(os.path.dirname(os.path.abspath(a.schedule)), exist_ok=True)
    with open(a.schedule, "w") as f:
        json.dump(sched, f, indent=1)
        f.write("\n")

    print(f"{'beat':>4} {'f0':>6} {'f1':>6} {'line':>6} {'hold':>5} {'c0':>6} {'c1':>6}  id")
    for i, b in enumerate(sched["beats"]):
        print(f"{i:>4} {b['f0']:6.2f} {b['f1']:6.2f} {b['dur']:6.2f} {b['hold']:5.2f} {b['c0']:6.2f} {b['c1']:6.2f}  {b['line'] or '-'}")
    print(f"intro {sched['intro']} s + terminal {sched['terminal']} s + end {sched['end']} s = {sched['total']} s"
          f"{' (silent: caption reading times)' if silent else ''}")
    print(f"wrote {a.schedule}")

    if not a.out:
        return
    if not a.footage:
        sys.exit("--out needs --footage")
    cmd = ffmpeg_cmd(tool("ffmpeg", a.ffmpeg), a.footage, a.out, sched, a.crf, alpha=a.alpha)
    if a.dry_run:
        print(" ".join(cmd))
        return
    os.makedirs(os.path.dirname(os.path.abspath(a.out)), exist_ok=True)
    r = subprocess.run(cmd)
    if r.returncode != 0:
        sys.exit(r.returncode)
    got = probe_duration(tool("ffprobe", a.ffprobe), a.out)
    ok = abs(got - sched["terminal"]) <= max(0.1, 2.0 / sched["fps"])
    print(f"{a.out}: {got:.2f} s (schedule says {sched['terminal']} s) {'ok' if ok else 'MISMATCH'}")
    if not ok:
        sys.exit(1)


if __name__ == "__main__":
    main()
