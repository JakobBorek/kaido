import type { CSSProperties } from "react";
import { useCurrentFrame } from "remotion";
import { orbPath } from "./orbPath";
import { colors, ease, fonts, mix, ramp } from "./theme";

export const Orb = ({ size, style }: { size: number; style?: CSSProperties }) => {
  const frame = useCurrentFrame();
  return (
    <svg width={size} height={size} viewBox="-420 -420 840 840" style={{ overflow: "visible", ...style }}>
      <defs>
        <linearGradient id="orbBody" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stopColor={colors.sky} /><stop offset="1" stopColor="#2A56E8" /></linearGradient>
        <radialGradient id="orbLight" gradientUnits="userSpaceOnUse" cx="-99" cy="-99" r="236"><stop offset="0" stopColor="#C6EBFF" /><stop offset="0.45" stopColor="#B9E6FF" stopOpacity="0.5" /><stop offset="1" stopColor="#B9E6FF" stopOpacity="0" /></radialGradient>
        <radialGradient id="orbFresh" gradientUnits="userSpaceOnUse" cx="85" cy="-94" r="200"><stop offset="0" stopColor="#35C8FF" /><stop offset="1" stopColor="#35C8FF" stopOpacity="0" /></radialGradient>
        <radialGradient id="orbDeep" gradientUnits="userSpaceOnUse" cx="85" cy="130" r="224"><stop offset="0" stopColor="#3A2BD6" /><stop offset="1" stopColor="#3A2BD6" stopOpacity="0" /></radialGradient>
      </defs>
      <g transform={`rotate(${frame * 0.5}) scale(${1 + Math.sin(frame / 12) * 0.012})`}>
        {["url(#orbBody)", "url(#orbFresh)", "url(#orbDeep)", "url(#orbLight)"].map((fill) => <path key={fill} d={orbPath} fill={fill} />)}
      </g>
    </svg>
  );
};

/** What somebody says: one word after the other, at the pace it's spoken. */
export const Said = ({ text, from, pace, until }: { text: string; from: number; pace: number; until: number }) => {
  const frame = useCurrentFrame();
  const gone = ramp(frame, until, until + 9, ease.in);
  const words = text.split(" ");
  return (
    <div style={{ gridArea: "words", display: "flex", gap: "0.24em", opacity: 1 - gone, transform: `translateY(${-gone * 14}px)`, font: `650 58px/1.1 "${fonts.display}"`, letterSpacing: "-0.03em", color: colors.white }}>
      {words.map((word, index) => {
        const p = ramp(frame, from + index * pace, from + index * pace + 10);
        return (
          <span key={index} style={{ opacity: p, filter: `blur(${(1 - p) * 7}px)`, transform: `translateY(${mix(p, 16, 0)}px)`, display: "inline-block" }}>
            {(index === 0 ? "“" : "") + word + (index === words.length - 1 ? "”" : "")}
          </span>
        );
      })}
    </div>
  );
};

/** A quiet remark. */
export const Note = ({ text, at, until }: { text: string; at: number; until: number }) => {
  const frame = useCurrentFrame();
  const p = ramp(frame, at, at + 14) * (1 - ramp(frame, until, until + 8, ease.in));
  return <div style={{ gridArea: "words", opacity: p, filter: `blur(${(1 - p) * 6}px)`, transform: `translateY(${mix(p, 12, 0)}px)`, font: `600 46px/1.1 "${fonts.display}"`, letterSpacing: "-0.025em", color: colors.dim }}>{text}</div>;
};

export const Key = ({ label, name, at }: { label: string; name: string; at: number }) => {
  const frame = useCurrentFrame();
  const p = ramp(frame, at, at + 12);
  return (
    <span style={{ display: "inline-grid", placeItems: "center", width: 92, height: 92, borderRadius: 20, background: "rgb(255 255 255 / 0.1)", boxShadow: "inset 0 0 0 2px rgb(255 255 255 / 0.24)", font: `600 46px/1 "${fonts.body}", system-ui`, opacity: p, transform: `scale(${mix(p, 0.8, 1)})` }} aria-label={name}>{label}</span>
  );
};
