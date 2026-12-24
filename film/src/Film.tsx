import { type ReactNode, useEffect, useState } from "react";
import { AbsoluteFill, Audio, continueRender, delayRender, Img, Sequence, staticFile, useCurrentFrame } from "remotion";
import { Key, Note, Orb, Said } from "./parts";
import shots from "./shots.json";
import { colors, ease, fonts, loadFonts, mix, ramp } from "./theme";

type Shot = { length: number; said?: string; from?: number; pace?: number; until?: number; then?: string; thenAt?: number };
const list = Object.entries(shots as Record<string, Shot>);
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

const Words = ({ children }: { children: ReactNode }) => (
  <AbsoluteFill style={{ background: "linear-gradient(transparent 72%, rgb(2 4 12 / 0.84) 92%)", justifyContent: "flex-end", alignItems: "center", paddingBottom: 62 }}>
    {/* Both in the same place, one after the other. */}
    <div style={{ display: "grid", gridTemplateAreas: "'words'", placeItems: "center", height: 72 }}>{children}</div>
  </AbsoluteFill>
);

const Shortcut = () => {
  const frame = useCurrentFrame();
  const p = ramp(frame, 6, 22);
  return (
    <AbsoluteFill style={{ justifyContent: "flex-end", padding: "0 0 118px 112px", background: "linear-gradient(24deg, rgb(2 4 12 / 0.92) 0%, rgb(2 4 12 / 0.7) 24%, transparent 46%)" }}>
      <div style={{ display: "flex", alignItems: "center", gap: 18, font: `680 86px/1 "${fonts.display}"`, letterSpacing: "-0.04em", color: colors.white, opacity: p, transform: `translateY(${mix(p, 20, 0)}px)` }}>
        Press <Key label="⌥" name="option" at={24} /><Key label="↑" name="up" at={30} />
      </div>
    </AbsoluteFill>
  );
};

const End = () => {
  const frame = useCurrentFrame();
  const [a, b, c] = [ramp(frame, 26, 50), ramp(frame, 38, 60), ramp(frame, 52, 74)];
  const leaving = ramp(frame, 122, 132, ease.in);
  return (
    <AbsoluteFill style={{ placeItems: "center", justifyContent: "center", paddingBottom: 250, color: colors.white, opacity: 1 - leaving, background: `rgb(4 6 14 / ${0.62 * a})` }}>
      <div style={{ display: "flex", alignItems: "center", gap: 26, opacity: a, transform: `scale(${mix(a, 0.94, 1)})` }}>
        <Orb size={176} />
        <span style={{ font: `740 176px/1 "${fonts.display}"`, letterSpacing: "-0.055em", paddingRight: 26 }}>Kaido</span>
      </div>
      <div style={{ font: `600 60px/1.2 "${fonts.display}"`, letterSpacing: "-0.03em", marginTop: 26, opacity: b, transform: `translateY(${mix(b, 14, 0)}px)` }}>Say it. Your Mac does it.</div>
      <div style={{ font: `500 34px/1.3 "${fonts.body}"`, color: colors.dim, marginTop: 34, opacity: c, transform: `translateY(${mix(c, 12, 0)}px)` }}>Free and open source · kaido-assistant.vercel.app</div>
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
              {(shot.said || shot.then) && (
                <Words>
                  {shot.said && <Said text={shot.said} from={shot.from!} pace={shot.pace!} until={shot.until!} />}
                  {shot.then && <Note text={shot.then} at={shot.thenAt!} until={shot.length - 6} />}
                </Words>
              )}
            </Fade>
          </Sequence>
        );
      })}
      <Audio src={staticFile("sfx/film.wav")} />
    </AbsoluteFill>
  );
};
