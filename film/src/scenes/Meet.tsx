import { AbsoluteFill, useCurrentFrame } from "remotion";
import { Field, Orb, Words } from "../parts";
import { colors, ease, fonts, mix, pop, ramp, springs } from "../theme";

export const Meet = () => {
  const frame = useCurrentFrame();
  const born = pop(frame, 0, springs.bouncy);
  const move = ramp(frame, 118, 150, ease.move);
  const talk = frame > 14 && frame < 110 ? Math.abs(Math.sin(frame / 5) * Math.sin(frame / 11)) : 0;
  const size = mix(move, 430, 330);
  return (
    <Field base={colors.sky} glow="rgba(255,255,255,0.22)">
      <div
        style={{
          position: "absolute", left: mix(move, 960, 560) - size / 2, top: mix(move, 390, 540) - size / 2,
          transform: `scale(${born})`,
        }}
      >
        <Orb size={size} rings={Math.min(1, born)} level={talk} spin={move * 160} />
      </div>
      <AbsoluteFill style={{ alignItems: "center", paddingTop: 720 }}>
        <Words text="What if you just said it?" at={16} out={108} size={124} per={6} />
      </AbsoluteFill>
      <div style={{ position: "absolute", left: 790, top: 372, overflow: "hidden", padding: "0 20px 40px 0" }}>
        <div
          style={{
            fontFamily: fonts.display, fontWeight: 760, fontSize: 330, letterSpacing: "-0.055em", lineHeight: 1,
            color: colors.white, transform: `translateY(${mix(ramp(frame, 130, 162), 380, 0)}px)`,
          }}
        >
          Kaido
        </div>
      </div>
    </Field>
  );
};
