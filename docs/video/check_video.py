#!/usr/bin/env python3
"""Gates for a terminal demo video. Each subcommand exits 1 when its check fails.

  tape TAPE [VIDEO]      the tape's visible real time (Sleeps + typing + key presses, Hidden parts
                         excluded) against VIDEO's duration; VHS that cannot keep up at high
                         resolution returns a SHORTER video without any error. Also prints the
                         beats marked with `# beat: <name>` comments, in seconds of the footage.
  sheet VIDEO OUT.png    contact sheet: frames at --at T,T,... or at every beat of --schedule
  times SCHEDULE         the moments `sheet --schedule` picks, with frame numbers for `remotion still`
  grid VIDEO OUT.png     one frame with a 0..1 grid, to read camera focus points and box
                         coordinates in footage units
  voice VIDEO SCHEDULE   speech segments (silencedetect) against the schedule: every line starts
                         after its beat starts and ends before the next line starts
  loudness VIDEO         integrated loudness and true peak (ebur128) against -16 LUFS, peak <= -1 dBTP
  final VIDEO            H.264 yuv420p + AAC, moov before mdat (faststart), duration vs --schedule

ffmpeg/ffprobe come from --ffmpeg/--ffprobe, $FFMPEG/$FFPROBE, $TOOLS/bin or PATH.
ImageMagick (montage/convert or magick) is used for sheets and grid labels when present.
"""
import argparse
import json
import os
import re
import shlex
import shutil
import struct
import subprocess
import sys
import tempfile

KEYS = {"enter", "backspace", "delete", "insert", "tab", "space", "escape", "up", "down", "left", "right",
        "pageup", "pagedown", "scrollup", "scrolldown"}


# ---------------------------------------------------------------- tools

def tool(name, explicit=None):
    cand = explicit or os.environ.get(name.upper())
    if not cand and os.environ.get("TOOLS"):
        cand = os.path.join(os.environ["TOOLS"], "bin", name)
    cand = cand or shutil.which(name)
    if not cand or not os.path.exists(cand):
        sys.exit(f"{name} not found: pass --{name} or set {name.upper()}")
    return cand


def imagemagick(cmd):
    """['montage'] / ['convert'] for ImageMagick 6, ['magick', 'montage'] / ['magick'] for 7; None if absent."""
    if shutil.which("magick"):
        return ["magick", "montage"] if cmd == "montage" else ["magick"]
    if shutil.which(cmd):
        return [cmd]
    return None


def duration(ffprobe, path):
    r = subprocess.run([ffprobe, "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", path],
                       capture_output=True, text=True)
    try:
        return float(r.stdout.strip())
    except ValueError:
        sys.exit(f"cannot read the duration of {path}: {r.stderr.strip()[:200]}")


def frame(ffmpeg, video, t, out, vf=None):
    cmd = [ffmpeg, "-v", "error", "-y", "-ss", f"{max(0.0, t):.3f}", "-i", video, "-frames:v", "1"]
    if vf:
        cmd += ["-vf", vf]
    r = subprocess.run(cmd + [out], capture_output=True, text=True)
    if r.returncode != 0 or not os.path.exists(out):
        sys.exit(f"could not extract a frame at {t:.2f} s from {video}: {r.stderr.strip()[:200]}")


# ---------------------------------------------------------------- tape

def parse_time(s):
    s = s.strip()
    m = re.fullmatch(r"([0-9]*\.?[0-9]+)\s*(ms|s|m)?", s)
    if not m:
        raise ValueError(f"bad time {s!r}")
    v = float(m.group(1))
    return {"ms": v / 1000.0, "m": v * 60.0}.get(m.group(2), v)


def tape_timeline(text):
    """Visible seconds of a VHS tape, its beat markers and anything it cannot predict."""
    speed, playback, visible = 0.05, 1.0, True
    t, beats, unpredictable = 0.0, [], []
    for n, raw in enumerate(text.splitlines(), 1):
        line = raw.strip()
        m = re.match(r"#\s*beat\b[:\s]*(.*)$", line, re.I)
        if m:
            if visible:
                beats.append({"name": m.group(1).strip() or f"beat {len(beats)}", "f0": round(t, 3)})
            else:
                unpredictable.append(f"line {n}: beat marker inside a Hide block is ignored")
            continue
        if not line or line.startswith("#"):
            continue
        try:
            words = shlex.split(line, posix=True)
        except ValueError:
            words = line.split()
        head = words[0]
        cmd, _, opt = head.partition("@")
        low = cmd.lower()
        args = words[1:]
        if low == "set" and len(args) >= 2:
            key = args[0].lower()
            if key == "typingspeed":
                speed = parse_time(args[1])
            elif key == "playbackspeed":
                playback = float(args[1])
            continue
        if low == "hide":
            visible = False
            continue
        if low == "show":
            visible = True
            continue
        step = 0.0
        if low == "sleep" and args:
            step = parse_time(args[0])
        elif low == "type":
            per = parse_time(opt) if opt else speed
            step = per * len(" ".join(args))
        elif low in KEYS:
            per = parse_time(opt) if opt else speed
            count = int(args[0]) if args and args[0].isdigit() else 1
            step = per * count
        elif low.startswith("wait") and visible:
            unpredictable.append(f"line {n}: a visible {head} lasts as long as the screen takes; put it inside Hide")
        if visible:
            t += step
    if playback <= 0:
        raise ValueError(f"Set PlaybackSpeed must be positive, got {playback}")
    # PlaybackSpeed applies to the whole output video, so every time in it is divided by it,
    # the beats as much as the total.
    for i, b in enumerate(beats):
        b["f1"] = beats[i + 1]["f0"] if i + 1 < len(beats) else round(t, 3)
    for b in beats:
        b["f0"], b["f1"] = round(b["f0"] / playback, 3), round(b["f1"] / playback, 3)
    return {"visible": round(t / playback, 3), "beats": beats, "playback": playback, "warnings": unpredictable}


def cmd_tape(a):
    info = tape_timeline(open(a.tape).read())
    print(f"tape visible time: {info['visible']:.2f} s"
          + (f" (PlaybackSpeed {info['playback']})" if info["playback"] != 1.0 else ""))
    for w in info["warnings"]:
        print(f"warning: {w}")
    ok, ratio = True, 1.0
    if a.video:
        got = duration(tool("ffprobe", a.ffprobe), a.video)
        exp = info["visible"]
        tol = max(a.tolerance_s, exp * a.tolerance_pct / 100.0)
        ratio = got / exp if exp else 1.0
        ok = abs(got - exp) <= tol
        print(f"{a.video}: {got:.2f} s, expected {exp:.2f} ± {tol:.2f} s (x{ratio:.3f}) -> "
              + ("ok" if ok else "FAIL"))
        if not ok and got < exp:
            print("  the video is shorter than the tape: VHS dropped frames. Lower `Set Framerate` "
                  "(15 holds at 3600 px wide) or the resolution, render again and re-check.")
        elif not ok:
            print("  the video is longer than the tape: a visible Wait or a slow command is in the "
                  "recorded part; move it inside Hide.")
    if info["beats"]:
        scale = ratio if (a.video and ok) else 1.0
        out = [{"name": b["name"], "f0": round(b["f0"] * scale, 2), "f1": round(b["f1"] * scale, 2)}
               for b in info["beats"]]
        print("beats, in seconds of the footage" + (f" (scaled x{scale:.3f} to the video)" if scale != 1.0 else "") + ":")
        for b in out:
            print("  " + json.dumps(b))
    sys.exit(0 if ok else 1)


# ---------------------------------------------------------------- sheet and grid

def schedule_times(sched, timeline):
    """One frame per beat where its state should be complete, plus the cards in a final render."""
    beats = sched["beats"]
    if timeline == "raw":
        return [(max(b["f0"], b["f1"] - 0.2), f"beat {i} end") for i, b in enumerate(beats)]
    intro, term = sched["intro"], sched["terminal"]
    out = [(intro / 2, "intro")]
    for i, b in enumerate(beats):
        out.append((intro + b["c0"] + min(1.0, (b["c1"] - b["c0"]) / 2), f"beat {i} after move"))
        out.append((intro + b["c1"] - 0.15, f"beat {i} end"))
    out.append((intro + term + 0.1, "end card start (no terminal)"))
    out.append((intro + term + min(2.0, sched["end"] - 0.2), "end card"))
    return out


def cmd_times(a):
    sched = json.load(open(a.schedule))
    fps = sched.get("fps", 30)
    for t, label in schedule_times(sched, a.timeline):
        print(f"{t:7.2f} s  frame {round(t * fps):5d}  {label}")


def cmd_sheet(a):
    ffmpeg = tool("ffmpeg", a.ffmpeg)
    if a.at:
        times = [(float(x), "") for x in a.at.split(",") if x.strip()]
    elif a.schedule:
        times = schedule_times(json.load(open(a.schedule)), a.timeline)
    else:
        sys.exit("pass --at T,T,... or --schedule schedule.json")
    last = duration(tool("ffprobe", a.ffprobe), a.video) - 0.05
    tmp = tempfile.mkdtemp(prefix="sheet-")
    frames = []
    for i, (t, label) in enumerate(times):
        if t > last:
            print(f"note: {t:.2f} s is past the end; using {last:.2f} s")
            t, label = last, (label + " " if label else "") + f"(asked {t:.2f}s)"
        p = os.path.join(tmp, f"{i:02d}.png")
        frame(ffmpeg, a.video, t, p, vf=f"scale={a.width}:-2")
        frames.append((p, f"{t:.2f}s {label}".strip()))
    mont = imagemagick("montage")
    if not mont:
        print(f"ImageMagick not found: frames are in {tmp}, read them one by one")
        for p, label in frames:
            print(f"  {p}  {label}")
        return
    base = mont + ["-background", "#111111", "-fill", "#dddddd", "-pointsize", "18"]
    files = []
    for p, label in frames:
        files += ["-label", label, p]
    cmd = base + files + ["-tile", f"{a.cols}x", "-geometry", "+4+4", a.out]
    r = subprocess.run(cmd, capture_output=True, text=True)
    if r.returncode != 0:  # usually a missing font for the labels: retry without them
        r = subprocess.run(mont + ["-background", "#111111"] + [p for p, _ in frames]
                           + ["-tile", f"{a.cols}x", "-geometry", "+4+4", a.out], capture_output=True, text=True)
    if r.returncode != 0:
        sys.exit(f"montage failed: {r.stderr.strip()[:300]}")
    shutil.rmtree(tmp, ignore_errors=True)
    print(f"{a.out}: {len(frames)} frames, {a.cols} per row. Look at it before going on:")
    for _, label in frames:
        print(f"  {label}")


def cmd_grid(a):
    ffmpeg = tool("ffmpeg", a.ffmpeg)
    steps = int(round(1 / a.step))
    tmp = tempfile.mkdtemp(prefix="grid-")
    base = os.path.join(tmp, "frame.png")
    frame(ffmpeg, a.video, a.at, base, vf=f"scale={a.width}:-2")
    conv = imagemagick("convert")
    if conv:
        with open(base, "rb") as f:  # PNG IHDR: width and height at bytes 16..24
            w, h = struct.unpack(">II", f.read(24)[16:24])
        draw = ["-stroke", "#ff3030", "-strokewidth", "1", "-fill", "none"]
        for i in range(1, steps):
            x, y = round(w * i / steps), round(h * i / steps)
            draw += ["-draw", f"line {x},0 {x},{h}", "-draw", f"line 0,{y} {w},{y}"]
        labels = ["-stroke", "none", "-fill", "#ffff00", "-undercolor", "#000000c0", "-pointsize", "16"]
        for i in range(1, steps):
            v = f"{i / steps:.2f}".rstrip("0").rstrip(".")
            labels += ["-annotate", f"+{round(w * i / steps) + 3}+16", v,
                       "-annotate", f"+3+{round(h * i / steps) - 3}", v]
        r = subprocess.run(conv + [base] + draw + labels + [a.out], capture_output=True, text=True)
        if r.returncode != 0:
            r = subprocess.run(conv + [base] + draw + [a.out], capture_output=True, text=True)
        if r.returncode != 0:
            sys.exit(f"convert failed: {r.stderr.strip()[:300]}")
    else:
        frame(ffmpeg, a.video, a.at, a.out,
              vf=f"scale={a.width}:-2,drawgrid=w=iw/{steps}:h=ih/{steps}:t=1:c=red@0.8")
    shutil.rmtree(tmp, ignore_errors=True)
    print(f"{a.out}: frame at {a.at:.2f} s with lines every {a.step} of width and height.")
    print("Read fx/fy (a shot's center) and x/y/w/h (a box) in these 0..1 units of the footage.")


# ---------------------------------------------------------------- voice

def voiced_segments(ffmpeg, video, total, noise, min_silence):
    r = subprocess.run([ffmpeg, "-v", "info", "-nostats", "-i", video, "-vn",
                        "-af", f"silencedetect=noise={noise}dB:d={min_silence}", "-f", "null", "-"],
                       capture_output=True, text=True)
    silences, start = [], None
    for m in re.finditer(r"silence_(start|end): (-?[0-9.]+)", r.stderr):
        if m.group(1) == "start":
            start = max(0.0, float(m.group(2)))
        elif start is not None:
            silences.append((start, float(m.group(2))))
            start = None
        else:
            silences.append((0.0, float(m.group(2))))
    if start is not None:
        silences.append((start, total))
    segs, cur = [], 0.0
    for s0, s1 in sorted(silences):
        if s0 > cur + 0.02:
            segs.append((round(cur, 3), round(s0, 3)))
        cur = max(cur, s1)
    if total > cur + 0.02:
        segs.append((round(cur, 3), round(total, 3)))
    return segs


def expected_lines(sched):
    """Each line's beat, scheduled start, end (start + its measured duration) and the next line's start."""
    intro, term = sched["intro"], sched["terminal"]
    lines = []
    if sched.get("intro_line"):
        lines.append({"id": sched["intro_line"], "beat": 0.0, "start": sched["intro_at"], "dur": sched.get("intro_dur")})
    for b in sched["beats"]:
        if b.get("line"):
            lines.append({"id": b["line"], "beat": intro + b["c0"], "start": intro + b["c0"] + sched["lead"],
                          "dur": b.get("dur")})
    if sched.get("end_line"):
        lines.append({"id": sched["end_line"], "beat": intro + term, "start": intro + term + sched["end_at"],
                      "dur": sched.get("end_dur")})
    total = sched.get("total", intro + term + sched["end"])
    for i, ln in enumerate(lines):
        ln["limit"] = lines[i + 1]["start"] if i + 1 < len(lines) else total
        # A line's audio file lasts `dur`: its speech belongs inside [start, start + dur].
        ln["end"] = ln["start"] + ln["dur"] if ln.get("dur") is not None else ln["limit"]
    return lines


def judge_voice(lines, segs, tol=0.1, late=0.6):
    """Match speech segments to the lines' windows [start, start + dur]; return (rows, failures).

    A segment inside one window belongs to that line. A segment inside no window is speech where no
    line was scheduled: blamed on the next line when it sits in that line's beat before the line
    (placed early), else on the previous line (longer than its file). A segment across two windows
    means two lines ran together.
    """
    fails, flags = [], {i: [] for i in range(len(lines))}
    owned = {i: [] for i in range(len(lines))}

    def flag(i, status, msg):
        if status not in flags[i]:
            flags[i].append(status)
        fails.append(f"{lines[i]['id']}: {msg}")

    for s0, s1 in segs:
        hits = [i for i, ln in enumerate(lines) if s0 < ln["end"] + tol and s1 > ln["start"] - tol]
        if len(hits) > 1:
            for i in hits:
                owned[i].append((s0, s1))
            for i, j in zip(hits, hits[1:]):
                flag(i, "OVERLAP", f"speech {s0:.2f}-{s1:.2f} s runs into {lines[j]['id']} with no pause between: "
                                   f"{lines[i]['id']} runs past its file's end ({lines[i]['end']:.2f} s) or "
                                   f"{lines[j]['id']} starts before its scheduled {lines[j]['start']:.2f} s")
                if "OVERLAP" not in flags[j]:
                    flags[j].append("OVERLAP")
            continue
        if hits:
            i = hits[0]
            ln = lines[i]
            owned[i].append((s0, s1))
            if s0 < ln["start"] - tol:
                flag(i, "EARLY", f"speech starts at {s0:.2f} s, before its scheduled {ln['start']:.2f} s "
                                 f"(beat at {ln['beat']:.2f} s)")
            if s1 > ln["end"] + tol:
                if s1 > ln["limit"] + tol:
                    flag(i, "OVERLAP", f"speech runs to {s1:.2f} s, past the next line's start {ln['limit']:.2f} s")
                else:
                    flag(i, "LONG", f"speech runs to {s1:.2f} s, past the end of its {ln['dur']:.2f} s file "
                                    f"({ln['end']:.2f} s): a different file, or a stale schedule")
            continue
        nxt = next((i for i, ln in enumerate(lines) if ln["start"] >= s1 - tol), None)
        prv = next((i for i in reversed(range(len(lines))) if lines[i]["end"] <= s0 + tol), None)
        if prv is None:
            fails.append(f"sound at {s0:.2f}-{s1:.2f} s, before the first line starts")
        elif nxt is not None and s1 > lines[nxt]["beat"] - tol:
            flag(nxt, "EARLY", f"speech at {s0:.2f}-{s1:.2f} s, before its scheduled {lines[nxt]['start']:.2f} s "
                               f"(beat at {lines[nxt]['beat']:.2f} s): placed early")
        else:
            flag(prv, "LONG", f"speech at {s0:.2f}-{s1:.2f} s after its file ends ({lines[prv]['end']:.2f} s)")

    rows = []
    for i, ln in enumerate(lines):
        mine = owned[i]
        if not mine:
            rows.append((ln, None, None, "+".join(flags[i]) or "MISSING"))
            if "EARLY" not in flags[i]:
                fails.append(f"{ln['id']}: no speech between {ln['start']:.2f} and {ln['end']:.2f} s")
            continue
        s0, s1 = min(x[0] for x in mine), max(x[1] for x in mine)
        status = "+".join(flags[i]) or ("late?" if s0 > ln["start"] + late else "ok")
        rows.append((ln, s0, s1, status))
    return rows, fails


def cmd_voice(a):
    sched = json.load(open(a.schedule))
    if not sched.get("voice", True):
        print("schedule has no voice (captions-only video): nothing to check")
        return
    ffmpeg = tool("ffmpeg", a.ffmpeg)
    total = duration(tool("ffprobe", a.ffprobe), a.video)
    segs = voiced_segments(ffmpeg, a.video, total, a.noise, a.min_silence)
    rows, fails = judge_voice(expected_lines(sched), segs)
    print(f"{'line':24} {'beat':>6} {'start':>6} {'end':>6} {'speech':>13} {'next':>6}  status")
    for ln, s0, s1, st in rows:
        sp = f"{s0:6.2f}-{s1:6.2f}" if s0 is not None else "      -      "
        print(f"{ln['id'][:24]:24} {ln['beat']:6.2f} {ln['start']:6.2f} {ln['end']:6.2f} {sp:>13} {ln['limit']:6.2f}  {st}")
    for f in fails:
        print(f"FAIL {f}")
    if not fails:
        print("ok: every line's speech sits inside its own file's slot, after its beat and before the next line")
    sys.exit(1 if fails else 0)


# ---------------------------------------------------------------- loudness

def measure_loudness(ffmpeg, video):
    r = subprocess.run([ffmpeg, "-v", "info", "-nostats", "-i", video, "-vn", "-af", "ebur128=peak=true",
                        "-f", "null", "-"], capture_output=True, text=True)
    summary = r.stderr[r.stderr.rfind("Summary:"):] if "Summary:" in r.stderr else ""
    mi = re.search(r"I:\s+(-?[0-9.]+|-inf)\s+LUFS", summary)
    mp = re.search(r"True peak:\s+Peak:\s+(-?[0-9.]+|-inf)\s+dBFS", summary)
    if not mi:
        sys.exit(f"no loudness summary for {video}: is there an audio stream? {r.stderr.strip()[-200:]}")
    lufs = float("-inf") if mi.group(1) == "-inf" else float(mi.group(1))
    peak = None if not mp else (float("-inf") if mp.group(1) == "-inf" else float(mp.group(1)))
    return lufs, peak


def has_audio(ffprobe, video):
    r = subprocess.run([ffprobe, "-v", "error", "-select_streams", "a", "-show_entries", "stream=codec_type",
                        "-of", "csv=p=0", video], capture_output=True, text=True)
    return "audio" in r.stdout


def cmd_loudness(a):
    if not has_audio(tool("ffprobe", a.ffprobe), a.video):
        print(f"{a.video} has no audio stream. A captions-only video has nothing to normalise: skip this "
              "check and run `final --silent`. A narrated video without audio is broken: render it again.")
        sys.exit(1)
    lufs, peak = measure_loudness(tool("ffmpeg", a.ffmpeg), a.video)
    ok_i = abs(lufs - a.target) <= a.tolerance
    ok_p = peak is None or peak <= a.max_peak
    print(f"integrated {lufs:.1f} LUFS (target {a.target} ± {a.tolerance}) -> {'ok' if ok_i else 'FAIL'}")
    print(f"true peak {peak if peak is not None else '?'} dBTP (max {a.max_peak}) -> {'ok' if ok_p else 'FAIL'}")
    if not (ok_i and ok_p):
        print(f"fix: ffmpeg -i IN -c:v copy -af loudnorm=I={a.target}:TP=-1.5:LRA=11 -ar 48000 -c:a aac -b:a 192k "
              "-movflags +faststart OUT")
    sys.exit(0 if ok_i and ok_p else 1)


# ---------------------------------------------------------------- final

def top_level_boxes(path):
    boxes = []
    size_total = os.path.getsize(path)
    with open(path, "rb") as f:
        pos = 0
        while pos < size_total:
            f.seek(pos)
            head = f.read(8)
            if len(head) < 8:
                break
            size, kind = struct.unpack(">I4s", head)
            if size == 1:
                size = struct.unpack(">Q", f.read(8))[0]
            elif size == 0:
                size = size_total - pos
            if size < 8:
                break
            boxes.append(kind.decode("latin-1"))
            pos += size
    return boxes


def cmd_final(a):
    ffprobe = tool("ffprobe", a.ffprobe)
    r = subprocess.run([ffprobe, "-v", "error", "-show_streams", "-show_format", "-of", "json", a.video],
                       capture_output=True, text=True)
    info = json.loads(r.stdout or "{}")
    streams = info.get("streams", [])
    v = next((s for s in streams if s.get("codec_type") == "video"), {})
    au = next((s for s in streams if s.get("codec_type") == "audio"), None)
    fails = []
    if v.get("codec_name") != "h264":
        fails.append(f"video codec is {v.get('codec_name')}, not h264")
    if v.get("pix_fmt") != "yuv420p":
        fails.append(f"pixel format is {v.get('pix_fmt')}, not yuv420p (some players and X reject it)")
    if a.silent:
        if au is not None:
            print("note: --silent but the file has an audio stream")
    elif au is None:
        fails.append("no audio stream")
    elif au.get("codec_name") != "aac":
        fails.append(f"audio codec is {au.get('codec_name')}, not aac")
    boxes = top_level_boxes(a.video)
    if "moov" in boxes and "mdat" in boxes:
        if boxes.index("moov") > boxes.index("mdat"):
            fails.append("moov comes after mdat: not faststart (re-mux with -movflags +faststart)")
    else:
        fails.append(f"not an MP4 with moov and mdat (top-level boxes: {boxes[:8]})")
    dur = float(info.get("format", {}).get("duration", 0))
    if a.schedule:
        sched = json.load(open(a.schedule))
        frame_s = 1.0 / sched.get("fps", 30)
        if abs(dur - sched["total"]) > max(0.1, 2 * frame_s):
            fails.append(f"duration {dur:.2f} s, schedule total {sched['total']:.2f} s")
    print(f"{a.video}: {v.get('width')}x{v.get('height')} {v.get('codec_name')} {v.get('pix_fmt')} "
          f"{v.get('avg_frame_rate')} fps, audio {au.get('codec_name') if au else 'none'}, {dur:.2f} s, "
          f"{os.path.getsize(a.video) / 1e6:.1f} MB, boxes {' '.join(boxes[:6])}")
    for f in fails:
        print(f"FAIL {f}")
    if not fails:
        print("ok: H.264 + AAC, faststart")
    sys.exit(1 if fails else 0)


# ---------------------------------------------------------------- main

def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    p.add_argument("--ffmpeg")
    p.add_argument("--ffprobe")
    sub = p.add_subparsers(dest="cmd", required=True)

    t = sub.add_parser("tape")
    t.add_argument("tape")
    t.add_argument("video", nargs="?")
    t.add_argument("--tolerance-s", type=float, default=0.5)
    t.add_argument("--tolerance-pct", type=float, default=2.0)
    t.set_defaults(fn=cmd_tape)

    s = sub.add_parser("sheet")
    s.add_argument("video")
    s.add_argument("out")
    s.add_argument("--at", help="comma-separated seconds")
    s.add_argument("--schedule", help="schedule.json: one frame per beat")
    s.add_argument("--timeline", choices=["raw", "final"], default="final",
                   help="raw = the VHS footage (f0/f1), final = the rendered video")
    s.add_argument("--cols", type=int, default=2)
    s.add_argument("--width", type=int, default=960)
    s.set_defaults(fn=cmd_sheet)

    ti = sub.add_parser("times")
    ti.add_argument("schedule")
    ti.add_argument("--timeline", choices=["raw", "final"], default="final")
    ti.set_defaults(fn=cmd_times)

    g = sub.add_parser("grid")
    g.add_argument("video")
    g.add_argument("out")
    g.add_argument("--at", type=float, required=True)
    g.add_argument("--step", type=float, default=0.1)
    g.add_argument("--width", type=int, default=1800)
    g.set_defaults(fn=cmd_grid)

    v = sub.add_parser("voice")
    v.add_argument("video")
    v.add_argument("schedule")
    v.add_argument("--noise", type=float, default=-40.0)
    v.add_argument("--min-silence", type=float, default=0.2)
    v.set_defaults(fn=cmd_voice)

    lo = sub.add_parser("loudness")
    lo.add_argument("video")
    lo.add_argument("--target", type=float, default=-16.0)
    lo.add_argument("--tolerance", type=float, default=1.0)
    lo.add_argument("--max-peak", type=float, default=-1.0)
    lo.set_defaults(fn=cmd_loudness)

    f = sub.add_parser("final")
    f.add_argument("video")
    f.add_argument("--schedule")
    f.add_argument("--silent", action="store_true", help="captions-only video: no audio stream expected")
    f.set_defaults(fn=cmd_final)

    a = p.parse_args(argv)
    a.fn(a)


if __name__ == "__main__":
    main()
