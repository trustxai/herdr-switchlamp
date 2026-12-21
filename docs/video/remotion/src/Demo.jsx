// Terminal demo video: intro card -> the terminal footage in a window, with one camera shot,
// optional highlight boxes and one caption per beat -> end card with the install command.
//
// Everything project-specific lives in video.json (texts, beats, shots, boxes, theme). Every time
// lives in schedule.json, written by fit_schedule.py from the narration. Nothing to edit here for
// a new tool; edit this file only to change the look.
import React from "react";
import {
  AbsoluteFill,
  Audio,
  Easing,
  OffthreadVideo,
  Sequence,
  interpolate,
  spring,
  staticFile,
  useCurrentFrame,
  useVideoConfig,
} from "remotion";
import { loadFont as loadInter } from "@remotion/google-fonts/Inter";
import { loadFont as loadMono } from "@remotion/google-fonts/JetBrainsMono";
import VIDEO from "./video.json";
import SCHEDULE from "./schedule.json";

const { fontFamily: SANS } = loadInter("normal", { weights: ["400", "600", "800"], subsets: ["latin"] });
const { fontFamily: MONO } = loadMono("normal", { weights: ["400", "600"], subsets: ["latin"] });

export const WIDTH = 1920;
export const HEIGHT = 1080;
export const FPS = SCHEDULE.fps || 30;

// Timeline, in seconds of the composition. The terminal part is the footage already fitted to the
// narration: every beat lasts at least as long as its line.
const INTRO = SCHEDULE.intro;
const TERMINAL = SCHEDULE.terminal;
const END_START = INTRO + TERMINAL;
export const TOTAL_SECONDS = END_START + SCHEDULE.end;
const B = SCHEDULE.beats; // c0, c1: seconds of the fitted footage
const BEATS = VIDEO.beats || [];
if (BEATS.length !== B.length) {
  throw new Error(
    `video.json has ${BEATS.length} beats and schedule.json ${B.length}: run fit_schedule.py again`
  );
}

// Tokyo Night by default, to match `Set Theme "TokyoNight"` in the tape. Override any token in
// video.json "theme" so the cards match the terminal theme you recorded with.
const C = {
  bg: "#1a1b26",
  bg2: "#24283b",
  bar: "#16161e",
  frame: "#3b4261",
  fg: "#c0caf5",
  dim: "#a9b1d6",
  muted: "#565f89",
  accent: "#bb9af7",
  kicker: "#7dcfff",
  dots: ["#f7768e", "#e0af68", "#9ece6a"],
  ...(VIDEO.theme || {}),
};

// The window that holds the footage: as large as fits above the caption band, centred.
const FOOT = VIDEO.footage || { width: 3600, height: 1760 };
const ASPECT = FOOT.width / FOOT.height;
// frame: false draws no window around the footage (floating windows recorded on a transparent
// background): no title bar, nothing clipped at its edges, the desktop background behind it.
const FRAMELESS = VIDEO.frame === false;
const BAR = FRAMELESS ? 0 : 40;
const TOP = FRAMELESS ? 35 : 30;
const CAPTION_BAND = 130;
const SIDE = 60;
const VW = Math.round(Math.min(WIDTH - 2 * SIDE, (HEIGHT - TOP - BAR - CAPTION_BAND) * ASPECT));
const VIEW = { w: VW, h: Math.round(VW / ASPECT) };
const WIN = { x: Math.round((WIDTH - VW) / 2), y: TOP, w: VW, bar: BAR };

// Camera: one shot per beat (s = zoom, fx/fy = the point of the footage to centre, 0..1), eased in
// over MOVE seconds from the start of the beat. Measure fx/fy on `check_video.py grid`.
const MOVE = (VIDEO.camera && VIDEO.camera.move) || 0.7;
const FREE = Boolean(VIDEO.camera && VIDEO.camera.free);
// A beat may add more moves (`moves`: [{at, s, fx, fy}], `at` in seconds into the beat), for
// footage whose subject changes place within one line, such as a window that closes.
const SHOTS = BEATS.flatMap((b, i) => [
  { s: 1, fx: 0.5, fy: 0.5, ...(b.shot || {}), t: B[i].c0 },
  ...(b.moves || []).map((m) => ({ s: 1, fx: 0.5, fy: 0.5, ...m, t: B[i].c0 + (m.at || 0) })),
]).sort((a, b) => a.t - b.t);

// Boxes over the footage, in footage coordinates (0..1), from `from` seconds into the beat until
// `until` seconds (default 0.2) before it ends.
// fit_schedule.py refuses boxes that do not fit their beat; this catches a video.json edited after.
const BOXES = BEATS.flatMap((b, i) =>
  (b.boxes || []).map((x, j) => {
    const box = { ...x, t: B[i].c0 + (x.from || 0), end: B[i].c1 - (x.until === undefined ? 0.2 : x.until) };
    if (!(box.end - box.t >= 0.5)) {
      throw new Error(
        `beat ${i}, box ${j}: from ${x.from || 0} s / until ${x.until === undefined ? 0.2 : x.until} s leave ` +
          `${(box.end - box.t).toFixed(2)} s of a ${(B[i].c1 - B[i].c0).toFixed(2)} s beat (needs 0.5 s); ` +
          `run fit_schedule.py again`
      );
    }
    return box;
  })
);

// One caption per beat, for the whole beat. `backticks` render as keys.
const CAPTIONS = BEATS.map((b, i) => ({ text: b.caption || "", t: B[i].c0, end: B[i].c1 }));

const ease = Easing.inOut(Easing.cubic);
const clamp = { extrapolateLeft: "clamp", extrapolateRight: "clamp" };

function alpha(hex, a) {
  const h = hex.replace("#", "");
  const n = parseInt(h.length === 3 ? h.split("").map((x) => x + x).join("") : h.slice(0, 6), 16);
  return `rgba(${(n >> 16) & 255}, ${(n >> 8) & 255}, ${n & 255}, ${a})`;
}

function Key({ children }) {
  return <span style={{ fontFamily: MONO, color: C.accent, fontWeight: 600 }}>{children}</span>;
}

function rich(text) {
  return String(text)
    .split("`")
    .map((part, i) => (i % 2 ? <Key key={i}>{part}</Key> : <React.Fragment key={i}>{part}</React.Fragment>));
}

function camera(t) {
  let prev = SHOTS[0] || { s: 1, fx: 0.5, fy: 0.5 };
  for (let i = 1; i < SHOTS.length; i++) {
    const cur = SHOTS[i];
    if (t < cur.t) break;
    const k = interpolate(t, [cur.t, cur.t + MOVE], [0, 1], { ...clamp, easing: ease });
    prev = {
      s: prev.s + (cur.s - prev.s) * k,
      fx: prev.fx + (cur.fx - prev.fx) * k,
      fy: prev.fy + (cur.fy - prev.fy) * k,
    };
  }
  const { s, fx, fy } = prev;
  // Never show past the footage's edges: clamp the translation to the zoomed frame. With
  // camera.free (footage whose background is the window's own color, as a recording of floating
  // windows), the point is centred even at an edge, and what lies past the footage is that color.
  if (FREE) return { s, tx: VIEW.w / 2 - fx * VIEW.w * s, ty: VIEW.h / 2 - fy * VIEW.h * s };
  const tx = Math.min(0, Math.max(VIEW.w - VIEW.w * s, VIEW.w / 2 - fx * VIEW.w * s));
  const ty = Math.min(0, Math.max(VIEW.h - VIEW.h * s, VIEW.h / 2 - fy * VIEW.h * s));
  return { s, tx, ty };
}

const Background = () => (
  <AbsoluteFill
    style={{
      background: FRAMELESS && C.desktop
        ? C.desktop
        : `radial-gradient(1400px 900px at 30% 20%, ${C.bg2} 0%, ${C.bg} 70%)`,
    }}
  />
);

const Intro = () => {
  const frame = useCurrentFrame();
  const { fps } = useVideoConfig();
  const pop = spring({ frame, fps, config: { damping: 200 } });
  const sub = spring({ frame: frame - 8, fps, config: { damping: 200 } });
  const out = interpolate(frame, [INTRO * fps - 12, INTRO * fps], [1, 0], clamp);
  return (
    <AbsoluteFill style={{ alignItems: "center", justifyContent: "center", opacity: out }}>
      {VIDEO.kicker ? (
        <div style={{ fontFamily: MONO, fontSize: 30, color: C.kicker, letterSpacing: 2, opacity: sub, marginBottom: 18 }}>
          {VIDEO.kicker}
        </div>
      ) : null}
      <div
        style={{
          fontFamily: SANS,
          fontWeight: 800,
          fontSize: VIDEO.title_size || 150,
          color: C.fg,
          letterSpacing: -4,
          transform: `translateY(${(1 - pop) * 30}px)`,
          opacity: pop,
        }}
      >
        {VIDEO.title}
      </div>
      {VIDEO.tagline ? (
        <div
          style={{
            fontFamily: SANS,
            fontSize: 44,
            color: C.dim,
            marginTop: 22,
            maxWidth: WIDTH - 2 * SIDE,
            textAlign: "center",
            opacity: sub,
            transform: `translateY(${(1 - sub) * 20}px)`,
          }}
        >
          {rich(VIDEO.tagline)}
        </div>
      ) : null}
    </AbsoluteFill>
  );
};

// While zoomed, a row cut by an edge of the window fades out instead of ending in a hard line.
const EdgeFades = ({ s, tx, ty }) => {
  const SIZE = 50;
  const cut = { top: -ty, bottom: VIEW.h * s + ty - VIEW.h, right: VIEW.w * s + tx - VIEW.w, left: -tx };
  const fade = (side) => Math.max(0, Math.min(1, cut[side] / 40));
  const common = { position: "absolute", pointerEvents: "none" };
  const g = (dir) => `linear-gradient(${dir}, ${C.bg}, ${alpha(C.bg, 0)})`;
  return (
    <>
      <div style={{ ...common, left: 0, right: 0, top: 0, height: SIZE, opacity: fade("top"), background: g("to bottom") }} />
      <div style={{ ...common, left: 0, right: 0, bottom: 0, height: SIZE, opacity: fade("bottom"), background: g("to top") }} />
      <div style={{ ...common, top: 0, bottom: 0, right: 0, width: SIZE, opacity: fade("right"), background: g("to left") }} />
      <div style={{ ...common, top: 0, bottom: 0, left: 0, width: SIZE, opacity: fade("left"), background: g("to right") }} />
    </>
  );
};

const Captions = ({ t }) => (
  <div
    style={{
      position: "absolute",
      left: SIDE,
      right: SIDE,
      top: WIN.y + WIN.bar + VIEW.h,
      bottom: 0,
      display: "flex",
      alignItems: "center",
      justifyContent: "center",
    }}
  >
    {CAPTIONS.map((c, i) => {
      const o = interpolate(t, [c.t, c.t + 0.3, c.end - 0.25, c.end], [0, 1, 1, 0], clamp);
      if (o <= 0 || !c.text) return null;
      return (
        <div
          key={i}
          style={{
            position: "absolute",
            fontFamily: SANS,
            fontWeight: 600,
            fontSize: VIDEO.caption_size || 50,
            color: C.fg,
            textAlign: "center",
            opacity: o,
            transform: `translateY(${(1 - o) * 14}px)`,
          }}
        >
          {rich(c.text)}
        </div>
      );
    })}
  </div>
);

const Terminal = () => {
  const frame = useCurrentFrame();
  const { fps } = useVideoConfig();
  const t = frame / fps; // seconds of fitted footage
  const { s, tx, ty } = camera(t);
  const enter = spring({ frame, fps, config: { damping: 200 } });
  // Fully gone by the end of this sequence, so the end card never shares a frame with it.
  const leave = interpolate(t, [TERMINAL - 0.6, TERMINAL - 1 / fps], [1, 0], clamp);
  const winScale = (0.94 + 0.06 * enter) * (0.96 + 0.04 * leave);
  return (
    <AbsoluteFill style={{ opacity: Math.min(enter, leave) }}>
      <div
        style={{
          position: "absolute",
          left: WIN.x,
          top: WIN.y,
          width: WIN.w,
          height: WIN.bar + VIEW.h,
          borderRadius: FRAMELESS ? 0 : 16,
          overflow: FRAMELESS ? "visible" : "hidden",
          background: FRAMELESS ? "transparent" : C.bg,
          boxShadow: FRAMELESS ? "none" : "0 30px 80px rgba(0,0,0,0.55), 0 0 0 1px rgba(255,255,255,0.06)",
          transform: `scale(${winScale})`,
        }}
      >
        {FRAMELESS ? null : (
        <div style={{ height: WIN.bar, background: C.bar, display: "flex", alignItems: "center", padding: "0 18px", gap: 10 }}>
          {C.dots.map((c) => (
            <div key={c} style={{ width: 14, height: 14, borderRadius: 7, background: c }} />
          ))}
          <div style={{ flex: 1, textAlign: "center", fontFamily: SANS, fontSize: 19, color: C.muted, marginRight: 60 }}>
            {VIDEO.window_title || ""}
          </div>
        </div>
        )}
        <div style={{ position: "relative", width: VIEW.w, height: VIEW.h, overflow: FRAMELESS ? "visible" : "hidden" }}>
          <div
            style={{
              position: "absolute",
              width: VIEW.w,
              height: VIEW.h,
              transformOrigin: "0 0",
              transform: `translate(${tx}px, ${ty}px) scale(${s})`,
            }}
          >
            <OffthreadVideo
              src={staticFile(VIDEO.fitted_footage || "terminal-timed.mp4")}
              style={{ width: VIEW.w, height: VIEW.h }}
              muted
              transparent={Boolean(VIDEO.alpha)}
            />
            {BOXES.map((b, i) => {
              const o = interpolate(t, [b.t, b.t + 0.25, b.end - 0.25, b.end], [0, 1, 1, 0], clamp);
              return (
                <div
                  key={i}
                  style={{
                    position: "absolute",
                    left: b.x * VIEW.w,
                    top: b.y * VIEW.h,
                    width: b.w * VIEW.w,
                    height: b.h * VIEW.h,
                    border: `${3 / s}px solid ${C.accent}`,
                    borderRadius: 6 / s,
                    boxShadow: `0 0 ${18 / s}px ${alpha(C.accent, 0.45)}`,
                    opacity: o,
                  }}
                />
              );
            })}
          </div>
          {FRAMELESS ? null : <EdgeFades s={s} tx={tx} ty={ty} />}
        </div>
      </div>
      <Captions t={t} />
    </AbsoluteFill>
  );
};

const EndCard = () => {
  const frame = useCurrentFrame();
  const { fps } = useVideoConfig();
  const a = spring({ frame, fps, config: { damping: 200 } });
  const b = spring({ frame: frame - 8, fps, config: { damping: 200 } });
  const c = spring({ frame: frame - 16, fps, config: { damping: 200 } });
  const [cmd, ...rest] = String(VIDEO.install || "").split(" ");
  return (
    <AbsoluteFill style={{ alignItems: "center", justifyContent: "center" }}>
      <div
        style={{
          fontFamily: SANS,
          fontWeight: 800,
          fontSize: 110,
          color: C.fg,
          letterSpacing: -3,
          opacity: a,
          transform: `translateY(${(1 - a) * 24}px)`,
        }}
      >
        {VIDEO.title}
      </div>
      {VIDEO.install ? (
        <div
          style={{
            marginTop: 40,
            padding: "26px 44px",
            borderRadius: 16,
            background: C.bar,
            border: `1px solid ${C.frame}`,
            fontFamily: MONO,
            fontSize: VIDEO.install_size || 46,
            color: C.fg,
            opacity: b,
            transform: `translateY(${(1 - b) * 18}px)`,
          }}
        >
          <span style={{ color: C.accent }}>{cmd}</span> {rest.join(" ")}
        </div>
      ) : null}
      {VIDEO.footer ? (
        <div style={{ marginTop: 36, fontFamily: SANS, fontSize: 36, color: C.dim, opacity: c }}>{VIDEO.footer}</div>
      ) : null}
    </AbsoluteFill>
  );
};

const Voice = ({ at, id }) =>
  SCHEDULE.voice && id ? (
    <Sequence from={Math.round(at * FPS)}>
      <Audio src={staticFile(`voice/${id}.mp3`)} />
    </Sequence>
  ) : null;

export const Demo = () => (
  <AbsoluteFill>
    <Background />
    <Sequence durationInFrames={Math.round(INTRO * FPS)}>
      <Intro />
    </Sequence>
    <Sequence from={Math.round(INTRO * FPS)} durationInFrames={Math.round(TERMINAL * FPS)}>
      <Terminal />
    </Sequence>
    <Sequence from={Math.round(END_START * FPS)}>
      <EndCard />
    </Sequence>
    <Voice at={SCHEDULE.intro_at} id={SCHEDULE.intro_line} />
    {B.map((b) => (
      <Voice key={b.line} at={INTRO + b.c0 + SCHEDULE.lead} id={b.line} />
    ))}
    <Voice at={END_START + SCHEDULE.end_at} id={SCHEDULE.end_line} />
  </AbsoluteFill>
);
