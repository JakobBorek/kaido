import { type ReactNode, useEffect, useState } from "react";
import { AbsoluteFill, Audio, continueRender, delayRender, Img, Sequence, staticFile, useCurrentFrame } from "remotion";
import captions from "./captions.json";
import { Key, Line, Orb, Spoken } from "./parts";
import shots from "./shots.json";
import skies from "./skies.json";
import { colors, ease, fonts, loadFonts, mix, ramp } from "./theme";

const list = Object.entries(shots as Record<string, { length: number }>);
const lines = captions as unknown as Record<string, Spoken[]>;
/** The dark colour of a scene, a good deal darker: words stand on it. */
const deep = (name: string, alpha: number) => {
  const code = (skies as Record<string, string[]>)[name]![0]!;
  const [r, g, b] = [1, 3, 5].map((i) => Math.round(parseInt(code.slice(i, i + 2), 16) * 0.3));
  return `rgb(${r} ${g} ${b} / ${alpha})`;
};
/** Each shot is fading in while the one before it still moves. */
export const OVERLAP = 8;
export const LENGTH = list.reduce((sum, [, shot]) => sum + shot.length, 0);

/** The laptop, rendered in 3D by scripts/macbook.py into public/mac. */
const Mac = ({ name, last }: { name: string; last: number }) => {
  const frame = Math.min(useCurrentFrame() + 1, last);
  return <Img src={staticFile(`mac/${name}/${String(frame).padStart(4, "0")}.jpg`)} style={{ width: "100%", height: "100%" }} />;
};

const Fade = ({ children, first }: { children: ReactNode; first: boolean }) => (
  <AbsoluteFill style={{ opacity: first ? ramp(useCurrentFrame(), 0, 16) : ramp(useCurrentFrame(), 0, OVERLAP, (t) => t) }}>{children}</AbsoluteFill>
);

/** What's being said, at the bottom. It gets darker there only while somebody talks. */
const Words = ({ name }: { name: string }) => {
  const frame = useCurrentFrame();
  const shown = Math.max(0, ...lines[name]!.map(({ words, until }) => ramp(frame, words[0]![1] - 8, words[0]![1] + 8) * (1 - ramp(frame, until, until + 14, ease.in))));
  return (
    <AbsoluteFill style={{ justifyContent: "flex-end", alignItems: "center", paddingBottom: 58 }}>
      <AbsoluteFill style={{ opacity: shown, background: `linear-gradient(transparent 52%, ${deep(name, 0.1)} 62%, ${deep(name, 0.34)} 74%, ${deep(name, 0.62)} 86%, ${deep(name, 0.78)} 100%)` }} />
      {/* All in the same place, one after the other. */}
      <div style={{ display: "grid", gridTemplateAreas: "'words'", placeItems: "center", height: 76, position: "relative" }}>{lines[name]!.map((line, index) => <Line key={index} {...line} />)}</div>
    </AbsoluteFill>
  );
};

const Shortcut = () => {
  const frame = useCurrentFrame();
  const p = ramp(frame, 6, 22) * (1 - ramp(frame, 50, 58, ease.in));
  return (
    <AbsoluteFill style={{ justifyContent: "flex-end", padding: "0 0 118px 112px", background: `linear-gradient(24deg, ${deep("keys", 0.9)} 0%, ${deep("keys", 0.62)} 24%, transparent 48%)` }}>
      <div style={{ display: "flex", alignItems: "center", gap: 18, font: `680 86px/1 "${fonts.display}"`, letterSpacing: "-0.04em", color: colors.white, opacity: p, transform: `translateY(${mix(p, 20, 0)}px)` }}>
        Press <Key label="⌥" name="option" at={24} /><Key label="↑" name="up" at={30} />
      </div>
      {/* The keys go, and somebody talks. */}
      <div style={{ position: "absolute", bottom: 128, transform: "scale(1.5)", transformOrigin: "left bottom" }}>{lines.keys!.map((line, index) => <Line key={index} {...line} />)}</div>
    </AbsoluteFill>
  );
};

const End = () => {
  const frame = useCurrentFrame();
  const [a, b, c] = [ramp(frame, 112, 136), ramp(frame, 126, 148), ramp(frame, 140, 162)];
  const leaving = ramp(frame, 212, 223, ease.in);
  return (
    <AbsoluteFill style={{ placeItems: "center", justifyContent: "center", paddingBottom: 250, color: colors.white, opacity: 1 - leaving }}>
      <div style={{ display: "flex", alignItems: "center", gap: 26, opacity: a, transform: `scale(${mix(a, 0.94, 1)})` }}>
        <Orb size={196} style={{ filter: "drop-shadow(0 0 34px rgb(255 255 255 / 0.55))" }} />
        <span style={{ font: `740 176px/1 "${fonts.display}"`, letterSpacing: "-0.055em", paddingRight: 26 }}>Kaido</span>
      </div>
      <div style={{ font: `600 60px/1.2 "${fonts.display}"`, letterSpacing: "-0.03em", marginTop: 26, opacity: b, transform: `translateY(${mix(b, 14, 0)}px)` }}>Say it. Your Mac does it.</div>
      <div style={{ font: `500 34px/1.3 "${fonts.body}"`, color: "rgb(255 255 255 / 0.86)", marginTop: 34, opacity: c, transform: `translateY(${mix(c, 12, 0)}px)` }}>Free and open source · kaido-assistant.vercel.app</div>
    </AbsoluteFill>
  );
};

export const Film = () => {
  const [handle] = useState(() => delayRender("fonts"));
  useEffect(() => { loadFonts().then(() => continueRender(handle)); }, [handle]);
  let start = 0;
  return (
    <AbsoluteFill style={{ background: colors.night }}>
      {list.map(([name, shot], index) => {
        const from = start;
        start += shot.length;
        const isLast = index === list.length - 1;
        return (
          <Sequence key={name} from={from} durationInFrames={shot.length + (isLast ? 0 : OVERLAP)}>
            <Fade first={index === 0}>
              <Mac name={name} last={shot.length + (isLast ? 0 : OVERLAP)} />
              {name === "keys" && <Shortcut />}
              {name === "end" && <End />}
              {name !== "keys" && <Words name={name} />}
            </Fade>
          </Sequence>
        );
      })}
      <Audio src={staticFile("sfx/film.wav")} />
    </AbsoluteFill>
  );
};
