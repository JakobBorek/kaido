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
      <g transform={`rotate(${frame * 0.7}) scale(${1 + Math.sin(frame / 12) * 0.012})`}>
        {["url(#orbBody)", "url(#orbFresh)", "url(#orbDeep)", "url(#orbLight)"].map((fill) => <path key={fill} d={orbPath} fill={fill} />)}
      </g>
    </svg>
  );
};

export type Spoken = { words: [string, number][]; until: number };

/** What somebody says, word by word as it's spoken. */
export const Line = ({ words, until }: Spoken) => {
  const frame = useCurrentFrame();
  const from = words[0]![1];
  if (frame < from - 6 || frame > until + 10) return null;
  const gone = ramp(frame, until, until + 7, ease.in);
  return (
    <div style={{ gridArea: "words", display: "flex", gap: "0.24em", whiteSpace: "nowrap", opacity: 1 - gone, transform: `translateY(${-gone * 14}px)`, font: `680 62px/1.1 "${fonts.display}"`, letterSpacing: "-0.032em", color: colors.white }}>
      {words.map(([word, at], index) => {
        const p = ramp(frame, at - 2, at + 6);
        return <span key={index} style={{ opacity: p, transform: `translateY(${mix(p, 16, 0)}px) scale(${mix(p, 0.94, 1)})`, display: "inline-block" }}>{word}</span>;
      })}
    </div>
  );
};
