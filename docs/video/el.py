#!/usr/bin/env python3
"""Small ElevenLabs client for demo-video narration. Standard library only.

The API key is read from the first line of a file (default ~/.config/elevenlabs/api_key, mode
600), checked against the characters a key can have, and never printed, logged or written anywhere
else. Every error message is scrubbed of it, and redirects are not followed (they would carry the
key header to another address).

  el.py user                                  plan, characters used and limit
  el.py models                                models that can do text to speech
  el.py voices                                voices on the account (cloned ones first)
  el.py settings VOICE_ID                     the voice's saved settings
  el.py tts VOICE MODEL OUT.mp3 TEXT [--settings JSON] [--previous T] [--next T]
  el.py samples SPEC.json OUTDIR [--only ID,ID]  one sentence in several voices/settings
  el.py batch SPEC.json OUTDIR [--only ID,ID] one MP3 per line, with previous/next text

SPEC for `batch` is either {"voice": {...}, "lines": [{"id", "text"}]} or the project's
video.json, whose lines are intro.line, beats[].line and end.line, in that order.
The voice block is {"voice_id", "model", "settings"}. SPEC for `samples` is
{"text", "model", "variants": [{"id", "voice", "settings"}]}.

--dry-run (batch, samples, tts) prints what would be sent and the character count,
without reading the key or calling the API. --api points at another base URL; only
https, or http on localhost (the tests' fake server), is accepted.
"""
import argparse
import json
import os
import re
import stat
import sys
import urllib.error
import urllib.parse
import urllib.request

DEFAULT_API = "https://api.elevenlabs.io"
DEFAULT_KEY_FILE = "~/.config/elevenlabs/api_key"
USER_AGENT = "terminal-demo-video/1.0"
OUTPUT_FORMAT = "mp3_44100_128"
KEY_RE = re.compile(r"[A-Za-z0-9_-]{16,256}")


class _NoRedirect(urllib.request.HTTPRedirectHandler):
    """urllib's default handler re-sends custom headers (xi-api-key) to the Location, http included."""

    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


_OPENER = urllib.request.build_opener(_NoRedirect)


class Client:
    def __init__(self, api, key_file):
        self.api = api.rstrip("/")
        self.key_file = os.path.expanduser(key_file)
        self._key = None
        self._secrets = []

    def key(self):
        if self._key is None:
            try:
                st = os.stat(self.key_file)
            except FileNotFoundError:
                sys.exit(f"no key file at {self.key_file}: create it with `read -rs` (see references/voice.md)")
            if st.st_mode & (stat.S_IRWXG | stat.S_IRWXO):
                print(f"warning: {self.key_file} is readable by others; run chmod 600 on it", file=sys.stderr)
            with open(self.key_file, errors="replace") as f:
                lines = [x.strip() for x in f.read().splitlines()]
            # Everything in the file is treated as secret, whichever line it is on.
            self._secrets = sorted({x for x in lines if len(x) >= 6}, key=len, reverse=True)
            first = lines[0] if lines else ""
            if not first:
                sys.exit(f"{self.key_file}: the first line is empty; the key goes alone on the first line")
            if not KEY_RE.fullmatch(first):
                sys.exit(f"{self.key_file}: the first line is not an API key (16-256 letters, digits, _ or -); "
                         "nothing was sent. Write it again with `read -rs` (see references/voice.md)")
            if any(lines[1:]):
                print(f"warning: {self.key_file} has more than one line; only the first is used", file=sys.stderr)
            self._key = first
        return self._key

    def scrub(self, text):
        for secret in self._secrets:
            text = text.replace(secret, "[key]")
        return text

    def call(self, method, path, body=None, accept="application/json"):
        data = json.dumps(body).encode() if body is not None else None
        req = urllib.request.Request(self.api + path, data=data, method=method)
        req.add_header("xi-api-key", self.key())
        req.add_header("User-Agent", USER_AGENT)
        req.add_header("Accept", accept)
        if data is not None:
            req.add_header("Content-Type", "application/json")
        try:
            with _OPENER.open(req, timeout=90) as r:
                return r.read()
        except urllib.error.HTTPError as e:
            try:
                body = e.read().decode(errors="replace")
            except Exception:  # noqa: BLE001 - the body is only for the message
                body = ""
            detail = self.scrub(body)[:400]  # scrub first: a key straddling byte 400 must not leak in part
            hint = " (redirects are not followed, so the key never goes to another address)" if 300 <= e.code < 400 else ""
            sys.exit(self.scrub(f"HTTP {e.code} on {method} {path}{hint}: {detail}"))
        except urllib.error.URLError as e:
            sys.exit(self.scrub(f"cannot reach {self.api}: {e.reason}"))
        except Exception as e:  # noqa: BLE001 - anything else may quote the request, key included
            sys.exit(self.scrub(f"{type(e).__name__} on {method} {path}: {e}"))

    def json(self, path):
        return json.loads(self.call("GET", path))

    def tts(self, voice, body):
        path = f"/v1/text-to-speech/{urllib.parse.quote(voice, safe='')}?output_format={OUTPUT_FORMAT}"
        return self.call("POST", path, body, accept="audio/mpeg")


def check_api(api):
    u = urllib.parse.urlparse(api)
    if u.scheme == "https" and u.netloc:
        return api
    if u.scheme == "http" and u.hostname in ("127.0.0.1", "localhost", "::1"):
        return api
    sys.exit(f"--api must be https (or http on localhost for tests): {api}")


def spec_voice(spec):
    """The voice block, from a batch spec or a video.json."""
    v = spec.get("voice")
    if not isinstance(v, dict) or not v.get("model"):
        sys.exit("the spec needs a voice block: {\"model\": ..., \"settings\": {...}}")
    # The launch video uses the voice of the person who made it, which is not in this repository:
    # $ELEVENLABS_VOICE_ID names the voice (`el.py voices` lists the account's).
    voice_id = os.environ.get("ELEVENLABS_VOICE_ID") or v.get("voice_id")
    if not voice_id:
        sys.exit("set ELEVENLABS_VOICE_ID to a voice of your account (`python3 el.py voices` lists them)")
    return voice_id, v["model"], v.get("settings") or {}


def spec_lines(spec):
    """Lines in narration order: an explicit list, or intro, beats and end of a video.json.

    Each line is {"id", "text"}: the same shape fit_schedule.py accepts, so both reject anything else
    with the same message instead of one of them crashing.
    """
    if "lines" in spec:
        src = [(f"lines[{i}]", x) for i, x in enumerate(spec["lines"] or [])]
    else:
        src = []
        if (spec.get("intro") or {}).get("line") is not None:
            src.append(("intro", spec["intro"]["line"]))
        for i, b in enumerate(spec.get("beats", [])):
            if b.get("line") is not None:
                src.append((f"beat {i}" + (f" ({b['name']})" if b.get("name") else ""), b["line"]))
        if (spec.get("end") or {}).get("line") is not None:
            src.append(("end", spec["end"]["line"]))
    for where, x in src:
        if not isinstance(x, dict) or not x.get("id") or not x.get("text"):
            sys.exit(f'{where}: "line" must be an object {{"id": ..., "text": ...}}, got {json.dumps(x)[:80]}')
    lines = [x for _, x in src]
    ids = [x["id"] for x in lines]
    if not lines:
        sys.exit("the spec has no lines")
    if len(set(ids)) != len(ids):
        sys.exit("line ids must be unique")
    return lines


def body_for(text, model, settings, previous=None, nxt=None):
    body = {"text": text, "model_id": model}
    if settings:
        body["voice_settings"] = settings
    if previous:
        body["previous_text"] = previous
    if nxt:
        body["next_text"] = nxt
    return body


def write_audio(path, audio):
    os.makedirs(os.path.dirname(os.path.abspath(path)), exist_ok=True)
    with open(path, "wb") as f:
        f.write(audio)
    print(f"{path}: {len(audio)} bytes")


def cmd_user(c, a):
    s = c.json("/v1/user/subscription")
    for k in ("tier", "status", "character_count", "character_limit", "next_character_count_reset_unix"):
        print(f"{k}: {s.get(k)}")


def cmd_models(c, a):
    for m in c.json("/v1/models"):
        if m.get("can_do_text_to_speech"):
            print(f"{m.get('model_id', ''):32} {m.get('name', '')} · {len(m.get('languages') or [])} languages")


def cmd_voices(c, a):
    voices, token = [], None
    for _ in range(20):  # pages of 100
        page = c.json("/v2/voices?page_size=100" + (f"&next_page_token={urllib.parse.quote(token)}" if token else ""))
        voices += page.get("voices", [])
        token = page.get("next_page_token") if page.get("has_more") else None
        if not token:
            break
    order = {"cloned": 0, "professional": 1, "generated": 2}
    for v in sorted(voices, key=lambda x: (order.get(x.get("category"), 3), x.get("name") or "")):
        lab = v.get("labels") or {}
        desc = "/".join(str(lab.get(k, "")) for k in ("gender", "age", "accent", "use_case"))
        print(f"{v.get('voice_id')}  {(v.get('name') or '')[:30]:30} {v.get('category') or '':12} {desc}")


def cmd_settings(c, a):
    print(json.dumps(c.json(f"/v1/voices/{urllib.parse.quote(a.voice, safe='')}/settings"), indent=1))


def cmd_tts(c, a):
    settings = json.loads(a.settings) if a.settings else {}
    body = body_for(a.text, a.model, settings, a.previous, a.next)
    if a.dry_run:
        print(json.dumps({"voice": a.voice, "out": a.out, "chars": len(a.text), "body": body}, indent=1))
        return
    write_audio(a.out, c.tts(a.voice, body))


def cmd_samples(c, a):
    spec = json.load(open(a.spec))
    text, model = spec.get("text"), spec.get("model")
    variants = spec.get("variants") or []
    if not text or not model or not variants:
        sys.exit("samples spec needs text, model and variants")
    if a.only:
        only = set(a.only.split(","))
        if not only <= {v["id"] for v in variants}:
            sys.exit(f"--only names unknown ids: {sorted(only - {v['id'] for v in variants})}")
        variants = [v for v in variants if v["id"] in only]
    print(f"{len(variants)} samples x {len(text)} characters = {len(variants) * len(text)} characters")
    for v in variants:
        body = body_for(text, v.get("model", model), v.get("settings") or {})
        out = os.path.join(a.outdir, v["id"] + ".mp3")
        if a.dry_run:
            print(json.dumps({"voice": v["voice"], "out": out, "body": body}))
            continue
        write_audio(out, c.tts(v["voice"], body))


def cmd_batch(c, a):
    spec = json.load(open(a.spec))
    voice, model, settings = spec_voice(spec)
    lines = spec_lines(spec)
    only = set(a.only.split(",")) if a.only else None
    if only and not only <= {x["id"] for x in lines}:
        sys.exit(f"--only names unknown ids: {sorted(only - {x['id'] for x in lines})}")
    todo = [i for i, x in enumerate(lines) if not only or x["id"] in only]
    chars = sum(len(lines[i]["text"]) for i in todo)
    print(f"{len(todo)} line(s), {chars} characters, voice {voice}, model {model}")
    for i in todo:
        prev = lines[i - 1]["text"] if i > 0 else None
        nxt = lines[i + 1]["text"] if i + 1 < len(lines) else None
        body = body_for(lines[i]["text"], model, settings, prev, nxt)
        out = os.path.join(a.outdir, lines[i]["id"] + ".mp3")
        if a.dry_run:
            print(json.dumps({"out": out, "body": body}))
            continue
        write_audio(out, c.tts(voice, body))


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    p.add_argument("--key-file", default=os.environ.get("ELEVENLABS_KEY_FILE", DEFAULT_KEY_FILE))
    p.add_argument("--api", default=DEFAULT_API)
    sub = p.add_subparsers(dest="cmd", required=True)
    sub.add_parser("user").set_defaults(fn=cmd_user)
    sub.add_parser("models").set_defaults(fn=cmd_models)
    sub.add_parser("voices").set_defaults(fn=cmd_voices)
    s = sub.add_parser("settings")
    s.add_argument("voice")
    s.set_defaults(fn=cmd_settings)
    t = sub.add_parser("tts")
    t.add_argument("voice")
    t.add_argument("model")
    t.add_argument("out")
    t.add_argument("text")
    t.add_argument("--settings", help="JSON voice_settings")
    t.add_argument("--previous")
    t.add_argument("--next")
    t.add_argument("--dry-run", action="store_true")
    t.set_defaults(fn=cmd_tts)
    sm = sub.add_parser("samples")
    sm.add_argument("spec")
    sm.add_argument("outdir")
    sm.add_argument("--only", help="comma-separated variant ids (one round of a larger spec)")
    sm.add_argument("--dry-run", action="store_true")
    sm.set_defaults(fn=cmd_samples)
    b = sub.add_parser("batch")
    b.add_argument("spec")
    b.add_argument("outdir")
    b.add_argument("--only", help="comma-separated line ids to (re)generate")
    b.add_argument("--dry-run", action="store_true")
    b.set_defaults(fn=cmd_batch)
    a = p.parse_args(argv)
    c = Client(check_api(a.api), a.key_file)
    try:
        a.fn(c, a)
    except Exception as e:  # noqa: BLE001 - last line of defence: never print the key in a traceback
        sys.exit(c.scrub(f"{type(e).__name__}: {e}"))


if __name__ == "__main__":
    main()
