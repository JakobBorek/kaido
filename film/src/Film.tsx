import { type FC, useEffect, useState } from "react";
import { AbsoluteFill, Audio, continueRender, delayRender, Sequence, staticFile, useCurrentFrame } from "remotion";
import { Grain } from "./parts";
import { Maths, Message, Ship, Teach } from "./scenes/Demos";
import { Hook } from "./scenes/Hook";
import { Meet } from "./scenes/Meet";
import { End, LetGo, Limit, Providers, Voice } from "./scenes/Promises";
import { Write } from "./scenes/Write";
import { ease, loadFonts, ramp } from "./theme";

/** Lengths in frames, all of them whole beats. `scripts/sound.py` reads the same list. */
export const scenes: [FC, number][] = [
  [Hook, 270], [Meet, 210], [Message, 330], [Write, 330], [Teach, 270], [Maths, 300], [Ship, 330], [Voice, 150], [Providers, 120],
  [Limit, 150], [LetGo, 120], [End, 270],
];
export const LENGTH = scenes.reduce((sum, [, length]) => sum + length, 0);

/** The next picture comes up through the old one, quickly. */
const Cut: FC<{ children: React.ReactNode; index: number }> = ({ children, index }) => {
  const frame = useCurrentFrame();
  const p = index === 0 ? 1 : ramp(frame, 0, 18, ease.out);
  const sides = ["inset(100% 0 0 0)", "inset(0 0 0 100%)", "inset(0 100% 0 0)"];
  const full = "inset(0% 0% 0% 0%)";
  const from = [[100, 0, 0, 0], [0, 0, 0, 100], [0, 100, 0, 0]][index % sides.length];
  return (
    <AbsoluteFill style={{ clipPath: p >= 1 ? full : `inset(${from.map((side) => `${side * (1 - p)}%`).join(" ")})` }}>
      {children}
    </AbsoluteFill>
  );
};

export const Film = () => {
  const [handle] = useState(() => delayRender("fonts"));
  useEffect(() => {
    loadFonts().then(() => continueRender(handle));
  }, [handle]);
  let start = 0;
  return (
    <AbsoluteFill style={{ background: "#0B1533" }}>
      {scenes.map(([Scene, length], index) => {
        const from = start;
        start += length;
        const isLast = index === scenes.length - 1;
        return (
          <Sequence key={index} from={from} durationInFrames={length + (isLast ? 0 : 18)}>
            <Cut index={index}><Scene /></Cut>
          </Sequence>
        );
      })}
      <Grain />
      <Audio src={staticFile("sfx/film.wav")} />
    </AbsoluteFill>
  );
};
