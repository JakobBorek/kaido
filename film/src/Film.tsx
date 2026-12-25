import { useEffect, useState } from "react";
import { AbsoluteFill, Audio, continueRender, delayRender, Img, spring, staticFile, useCurrentFrame } from "remotion";
import captions from "./captions.json";
import film from "./film.json";
import { Line, Orb, type Spoken } from "./parts";
import { colors, ease, fonts, FPS, loadFonts, mix, ramp } from "./theme";

export const LENGTH = film.length;
const lines = (captions as unknown as (Spoken & { title?: boolean })[]).filter((line) => !line.title);
/** On a beat of the music, right after the rocket has flown past. */
const TITLE = Math.round(17.23 * FPS);

/** What's being said, at the bottom, big enough for a phone without sound. It gets darker there only while somebody talks. */
const Words = () => {
  const frame = useCurrentFrame();
  const shown = Math.max(0, ...lines.map(({ words, until }) => ramp(frame, words[0]![1] - 8, words[0]![1] + 6) * (1 - ramp(frame, until, until + 9, ease.in))));
  return (
    <AbsoluteFill style={{ justifyContent: "flex-end", alignItems: "center", paddingBottom: 62 }}>
      <AbsoluteFill style={{ opacity: shown, background: "linear-gradient(transparent 56%, rgb(48 10 14 / 0.10) 66%, rgb(48 10 14 / 0.36) 78%, rgb(48 10 14 / 0.66) 91%, rgb(48 10 14 / 0.76) 100%)" }} />
      <div style={{ display: "grid", gridTemplateAreas: "'words'", placeItems: "center", height: 84, position: "relative" }}>{lines.map((line, index) => <Line key={index} {...line} />)}</div>
    </AbsoluteFill>
  );
};

const Title = () => {
  const frame = useCurrentFrame() - TITLE;
  if (frame < 0) return null;
  const pop = spring({ frame, fps: FPS, config: { damping: 13, stiffness: 170, mass: 0.7 } });
  // The words come when they are said, the address on the beat after them.
  const said = captions.find((line) => "title" in line)!.words as unknown as [string, number][];
  const claim = ramp(frame + TITLE, said[1]![1] - 2, said[1]![1] + 12);
  const address = ramp(frame + TITLE, 19.38 * FPS, 19.38 * FPS + 14);
  const leaving = ramp(frame + TITLE, LENGTH - 12, LENGTH - 1, ease.in);
  return (
    <AbsoluteFill style={{ placeItems: "center", justifyContent: "center", paddingBottom: 150, color: colors.white, opacity: 1 - leaving, textShadow: "0 6px 44px rgb(20 24 110 / 0.45)" }}>
      <div style={{ display: "flex", alignItems: "center", gap: 20, opacity: Math.min(1, frame / 4), transform: `scale(${mix(pop, 0.72, 1)})` }}>
        <Orb size={250} style={{ filter: "drop-shadow(0 0 40px rgb(255 255 255 / 0.6))", marginLeft: -30 }} />
        <span style={{ font: `760 236px/1 "${fonts.display}"`, letterSpacing: "-0.058em", paddingRight: 26 }}>Kaido</span>
      </div>
      <div style={{ font: `660 82px/1.1 "${fonts.display}"`, letterSpacing: "-0.035em", marginTop: 14, opacity: claim, transform: `translateY(${mix(claim, 20, 0)}px)` }}>Just say it.</div>
      <div style={{ font: `560 38px/1.3 "${fonts.body}"`, marginTop: 40, opacity: address, transform: `translateY(${mix(address, 14, 0)}px)` }}>Free for Mac · kaido-assistant.vercel.app</div>
    </AbsoluteFill>
  );
};

export const Film = () => {
  const [handle] = useState(() => delayRender("fonts"));
  useEffect(() => { loadFonts().then(() => continueRender(handle)); }, [handle]);
  const frame = useCurrentFrame();
  return (
    <AbsoluteFill style={{ background: colors.night }}>
      {/* One shot, rendered in 3D by scripts/render.sh into public/mac. */}
      <Img src={staticFile(`mac/launch/${String(frame + 1).padStart(4, "0")}.jpg`)} style={{ width: "100%", height: "100%" }} />
      <Words />
      <Title />
      <Audio src={staticFile("sfx/film.wav")} />
    </AbsoluteFill>
  );
};
