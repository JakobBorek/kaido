import type { CSSProperties, ReactNode } from "react";
import { AbsoluteFill, interpolate, useCurrentFrame } from "remotion";
import { orbPath } from "./orbPath";
import { clamp, colors, ease, fonts, mix, pop, ramp } from "./theme";

export const Grain = ({ strength = 0.06 }: { strength?: number }) => {
  const frame = useCurrentFrame();
  const step = Math.floor(frame / 3);
  const noise = `url("data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' width='260' height='260'%3E%3Cfilter id='n'%3E%3CfeTurbulence type='fractalNoise' baseFrequency='0.9' numOctaves='2'/%3E%3C/filter%3E%3Crect width='260' height='260' filter='url(%23n)' opacity='0.5'/%3E%3C/svg%3E")`;
  return (
    <AbsoluteFill
      style={{
        backgroundImage: noise,
        backgroundPosition: `${(step * 71) % 260}px ${(step * 113) % 260}px`,
        opacity: strength,
        mixBlendMode: "overlay",
      }}
    />
  );
};

/** A coloured field that's never quite still. */
export const Field = ({ base, glow, children }: { base: string; glow: string; children?: ReactNode }) => {
  const frame = useCurrentFrame();
  const a = Math.sin(frame / 70) * 80;
  const b = Math.cos(frame / 90) * 70;
  return (
    <AbsoluteFill style={{ background: base, overflow: "hidden" }}>
      <div
        style={{
          position: "absolute", width: 1700, height: 1700, left: -500 + a, top: -900 + b, borderRadius: "50%",
          background: `radial-gradient(circle, ${glow}, transparent 62%)`,
        }}
      />
      <div
        style={{
          position: "absolute", width: 1500, height: 1500, right: -500 - b, bottom: -950 + a, borderRadius: "50%",
          background: `radial-gradient(circle, ${glow}, transparent 62%)`,
        }}
      />
      {children}
    </AbsoluteFill>
  );
};

export const Orb = ({
  size, level = 0, rings = 0, spin = 0, style,
}: { size: number; level?: number; rings?: number; spin?: number; style?: CSSProperties }) => {
  const frame = useCurrentFrame();
  const breath = 1 + Math.sin(frame / 24) * 0.012 + level * 0.12;
  return (
    <svg width={size} height={size} viewBox="-420 -420 840 840" style={{ overflow: "visible", ...style }}>
      <defs>
        <linearGradient id="orbBody" x1="0" y1="0" x2="1" y2="1">
          <stop offset="0" stopColor={colors.sky} />
          <stop offset="1" stopColor="#2A56E8" />
        </linearGradient>
        <radialGradient id="orbLight" gradientUnits="userSpaceOnUse" cx="-99" cy="-99" r="236">
          <stop offset="0" stopColor="#C6EBFF" />
          <stop offset="0.45" stopColor="#B9E6FF" stopOpacity="0.5" />
          <stop offset="1" stopColor="#B9E6FF" stopOpacity="0" />
        </radialGradient>
        <radialGradient id="orbFresh" gradientUnits="userSpaceOnUse" cx="85" cy="-94" r="200">
          <stop offset="0" stopColor="#35C8FF" />
          <stop offset="1" stopColor="#35C8FF" stopOpacity="0" />
        </radialGradient>
        <radialGradient id="orbDeep" gradientUnits="userSpaceOnUse" cx="85" cy="130" r="224">
          <stop offset="0" stopColor="#3A2BD6" />
          <stop offset="1" stopColor="#3A2BD6" stopOpacity="0" />
        </radialGradient>
      </defs>
      {[1.24, 1.48, 1.72].map((scale, index) => {
        const pulse = Math.sin(frame / 14 - index * 0.9) * 0.02 * (1 + level * 3);
        return (
          <path
            key={scale} d={orbPath} fill="none" stroke="#A9CCFF" strokeWidth={7 / scale}
            strokeOpacity={[0.6, 0.36, 0.18][index] * rings}
            transform={`rotate(${spin * (1 - index * 0.2) + frame * 0.12}) scale(${mix(rings, 1, scale) + pulse})`}
          />
        );
      })}
      <g transform={`rotate(${spin + frame * 0.25}) scale(${breath})`}>
        {["url(#orbBody)", "url(#orbFresh)", "url(#orbDeep)", "url(#orbLight)"].map((fill) => (
          <path key={fill} d={orbPath} fill={fill} />
        ))}
      </g>
    </svg>
  );
};

/** Words that land one after the other and leave together. */
export const Words = ({
  text, at, out, size, color = colors.white, per = 4, weight = 700, mark, style,
}: {
  text: string; at: number; out?: number; size: number; color?: string; per?: number; weight?: number;
  /** The index of a word that gets the highlighter. */
  mark?: number; style?: CSSProperties;
}) => {
  const frame = useCurrentFrame();
  const gone = out === undefined ? 0 : ramp(frame, out, out + 10, ease.in);
  return (
    <div
      style={{
        display: "flex", flexWrap: "wrap", columnGap: size * 0.23, rowGap: 0, fontFamily: fonts.display,
        fontWeight: weight, fontSize: size, lineHeight: 1.04, letterSpacing: "-0.035em", color,
        opacity: 1 - gone, transform: `translateY(${-gone * 46}px)`, ...style,
      }}
    >
      {text.split(" ").map((word, index) => {
        const p = pop(frame, at + index * per);
        const ink = mark === index ? ramp(frame, at + index * per + 14, at + index * per + 34) : 0;
        return (
          <span
            key={index}
            style={{
              position: "relative", display: "inline-block", opacity: Math.min(1, p * 1.4),
              transform: `translateY(${mix(p, size * 0.5, 0)}px) rotate(${mix(p, 3, 0)}deg)`,
            }}
          >
            {mark === index && (
              <span
                style={{
                  position: "absolute", left: -size * 0.08, right: -size * 0.08, 
                  top: color === colors.white ? "93%" : "56%", height: color === colors.white ? "13%" : "34%",
                  background: colors.yellow, borderRadius: size * 0.06, transformOrigin: "0 50%",
                  transform: `scaleX(${ink}) rotate(-1deg)`, zIndex: -1,
                }}
              />
            )}
            {word}
          </span>
        );
      })}
    </div>
  );
};

/** What was said, on the dark capsule Kaido shows under its icon. */
export const Heard = ({ text, at, per = 7, done, size = 34 }: {
  text: string; at: number; per?: number; done?: { at: number; text: string }; size?: number;
}) => {
  const frame = useCurrentFrame();
  const words = text.split(" ");
  const shown = Math.max(0, Math.min(words.length, Math.floor((frame - at) / per) + 1));
  const open = pop(frame, at - 6);
  const isDone = done !== undefined && frame >= done.at;
  return (
    <div
      style={{
        display: "inline-flex", alignItems: "center", gap: size * 0.4, padding: `${size * 0.42}px ${size * 0.8}px`,
        background: "rgba(8,12,28,0.86)", color: colors.white, borderRadius: size * 1.2, fontFamily: fonts.body,
        fontWeight: 500, fontSize: size, whiteSpace: "nowrap", opacity: open,
        transform: `translateY(${mix(open, -18, 0)}px) scale(${mix(open, 0.9, 1)})`,
        boxShadow: "0 18px 50px rgba(8,12,28,0.35)",
      }}
    >
      {isDone && (
        <svg width={size} height={size} viewBox="0 0 24 24">
          <path
            d="M4 13 L10 19 L20 6" fill="none" stroke="#5FE08C" strokeWidth="3.4" strokeLinecap="round"
            strokeLinejoin="round" pathLength={1} strokeDasharray={1}
            strokeDashoffset={1 - ramp(frame, done.at, done.at + 16)}
          />
        </svg>
      )}
      <span>{isDone ? done.text : words.slice(0, shown).join(" ") || "…"}</span>
    </div>
  );
};

/** Kaido's own pointer. The user's is grey and never moves by itself. */
export const Pointer = ({ x, y, size = 54, color = colors.sky, press = 0 }: {
  x: number; y: number; size?: number; color?: string; press?: number;
}) => (
  <svg
    width={size} height={size} viewBox="0 0 32 32"
    style={{
      position: "absolute", left: x, top: y, overflow: "visible", transformOrigin: "10% 8%",
      transform: `scale(${1 - press * 0.16})`, filter: `drop-shadow(0 8px 14px ${color}77)`,
    }}
  >
    <path
      d="M3 2 L27 13.2 Q29 14.3 26.8 15.2 L17 18.4 L13 28 Q12 30 11 27.9 Z" fill={color} stroke="#fff"
      strokeWidth="2.6" strokeLinejoin="round"
    />
  </svg>
);

/** A path through points `[frame, x, y]`, resting in between. */
export const follow = (frame: number, points: [number, number, number][]) => {
  const times = points.map((p) => p[0]);
  const at = (axis: 1 | 2) =>
    points.length === 1
      ? points[0][axis]
      : interpolate(frame, times, points.map((p) => p[axis]), { ...clamp, easing: ease.move });
  return { x: at(1), y: at(2) };
};

export const pressed = (frame: number, clicks: number[]) =>
  Math.max(0, ...clicks.map((at) => interpolate(frame, [at - 4, at, at + 9], [0, 1, 0], clamp)));

export const Ripple = ({ x, y, at }: { x: number; y: number; at: number }) => {
  const frame = useCurrentFrame();
  const p = ramp(frame, at, at + 26);
  if (frame < at || p >= 1) return null;
  return (
    <div
      style={{
        position: "absolute", left: x - 60, top: y - 60, width: 120, height: 120, borderRadius: "50%",
        border: `5px solid ${colors.sky}`, opacity: 1 - p, transform: `scale(${mix(p, 0.15, 1)})`,
      }}
    />
  );
};

/** A line drawn by hand. */
export const Ink = ({ d, at, frames, color = colors.red, width = 9 }: {
  d: string; at: number; frames: number; color?: string; width?: number;
}) => {
  const frame = useCurrentFrame();
  const p = ramp(frame, at, at + frames, ease.move);
  if (frame < at) return null;
  return (
    <path
      d={d} fill="none" stroke={color} strokeWidth={width} strokeLinecap="round" strokeLinejoin="round"
      pathLength={1} strokeDasharray="1 2" strokeDashoffset={1 - p}
    />
  );
};

/** Handwriting that appears from left to right. */
export const Hand = ({ text, at, frames, size, color = colors.red, style }: {
  text: string; at: number; frames: number; size: number; color?: string; style?: CSSProperties;
}) => {
  const frame = useCurrentFrame();
  const p = ramp(frame, at, at + frames, ease.move);
  return (
    <div
      style={{
        position: "absolute", fontFamily: fonts.hand, fontWeight: 700, fontSize: size, color, lineHeight: 1,
        whiteSpace: "nowrap", clipPath: `inset(-20% ${mix(p, 100, -4)}% -20% -4%)`, ...style,
      }}
    >
      {text}
    </div>
  );
};
