import { AbsoluteFill, useCurrentFrame } from "remotion";
import { Field, Orb, Words } from "../parts";
import { colors, ease, fonts, mix, pop, ramp } from "../theme";

const Wave = ({ x, y, seed, color, dim, tall }: { x: number; y: number; seed: number; color: string; dim: number; tall: number }) => {
  const frame = useCurrentFrame();
  return (
    <div style={{ position: "absolute", left: x, top: y, display: "flex", gap: 12, alignItems: "center", height: 220, opacity: 1 - dim * 0.82 }}>
      {Array.from({ length: 22 }, (_, index) => {
        const level = Math.abs(Math.sin(frame / 7 + index * seed) * Math.cos(frame / 13 + index * 0.7));
        return <i key={index} style={{ width: 11, borderRadius: 6, background: color, height: mix(dim, 14 + level * tall, 10) }} />;
      })}
    </div>
  );
};

export const Voice = () => {
  const frame = useCurrentFrame();
  const dim = ramp(frame, 44, 66, ease.move);
  return (
    <Field base={colors.sky} glow="rgba(255,255,255,0.25)">
      <Wave x={760} y={90} seed={0.9} color="#fff" dim={dim} tall={130} />
      <Wave x={1300} y={800} seed={1.3} color="#fff" dim={dim} tall={150} />
      <Wave x={1240} y={440} seed={0.6} color="#fff" dim={0} tall={200} />
      <Words text="Teach it your voice." at={6} size={170} per={5} style={{ position: "absolute", left: 110, top: 350, width: 1050 }} />
      <Words text="It leaves out the others." at={50} size={64} weight={500} per={4} style={{ position: "absolute", left: 118, top: 740 }} />
    </Field>
  );
};

const providers = ["Claude", "OpenAI", "Google", "OpenRouter", "xAI", "Mistral", "Groq", "Your own server"];

export const Providers = () => {
  const frame = useCurrentFrame();
  const turn = ramp(frame, 8, 104, ease.move) * (providers.length - 1);
  return (
    <Field base={colors.paper} glow="rgba(61,123,255,0.18)">
      <Words text="Your key. Any model." at={4} size={170} color={colors.navy} per={6}
        style={{ position: "absolute", left: 110, top: 360, width: 860 }} />
      <div style={{ position: "absolute", left: 1090, top: 0, height: 1080, width: 800, overflow: "hidden" }}>
        {providers.map((name, index) => {
          const distance = index - turn;
          return (
            <div
              key={name}
              style={{
                position: "absolute", top: 540 + distance * 150 - 62, fontFamily: fonts.display, fontWeight: 700,
                fontSize: 104, letterSpacing: "-0.04em", whiteSpace: "nowrap",
                color: Math.abs(distance) < 0.5 ? colors.sky : colors.navy,
                opacity: Math.max(0.07, 1 - Math.abs(distance) * 0.42),
                transform: `scale(${1 - Math.min(0.3, Math.abs(distance) * 0.09)})`, transformOrigin: "0 50%",
              }}
            >
              {name}
            </div>
          );
        })}
      </div>
    </Field>
  );
};

export const Limit = () => {
  const frame = useCurrentFrame();
  const spent = ramp(frame, 24, 92, ease.move);
  const stop = pop(frame, 94);
  return (
    <Field base={colors.navy} glow="rgba(61,123,255,0.35)">
      <Words text="Set a limit." at={4} out={88} size={190} per={6} style={{ position: "absolute", left: 110, top: 190 }} />
      <Words text="It stops there." at={96} size={190} per={6} mark={1} style={{ position: "absolute", left: 110, top: 190, zIndex: 0 }} />
      <div style={{ position: "absolute", left: 118, right: 118, top: 590 }}>
        <div style={{ height: 96, borderRadius: 48, background: "rgba(255,255,255,0.12)", overflow: "hidden", transform: `scale(${1 + Math.sin(Math.min(1, stop) * Math.PI) * 0.012})` }}>
          <div style={{ width: `${spent * 100}%`, height: "100%", borderRadius: 48, background: frame > 94 ? colors.red : colors.sky }} />
        </div>
        <div style={{ display: "flex", justifyContent: "space-between", marginTop: 30, fontFamily: fonts.display, fontSize: 74, fontWeight: 650, color: colors.white, fontVariantNumeric: "tabular-nums", letterSpacing: "-0.03em" }}>
          <span>${(spent * 5).toFixed(2)}</span>
          <span style={{ opacity: 0.55 }}>$5.00 a day</span>
        </div>
      </div>
    </Field>
  );
};

export const LetGo = () => {
  const frame = useCurrentFrame();
  const taps = [24, 40];
  const down = Math.max(...taps.map((at) => 1 - Math.min(1, Math.abs(frame - at) / 6)));
  const rest = ramp(frame, 46, 62, ease.move);
  return (
    <Field base={colors.red} glow="rgba(255,255,255,0.24)">
      <div style={{ position: "absolute", right: 190, top: 300 }}>
        <div
          style={{
            width: 460, height: 460, borderRadius: 84, background: colors.white, display: "flex", alignItems: "flex-end",
            padding: 52, boxSizing: "border-box", fontFamily: fonts.display, fontWeight: 650, fontSize: 110,
            letterSpacing: "-0.04em", color: colors.navy, transform: `translateY(${down * 26}px) scale(${pop(frame, 2)})`,
            boxShadow: `0 ${mix(down, 44, 12)}px 0 #C9D3E8, 0 ${mix(down, 90, 40)}px 90px rgba(80,0,0,0.4)`,
          }}
        >
          esc
        </div>
      </div>
      <Words text="Press Esc twice. Your Mac is yours again." at={6} size={136} per={4} style={{ position: "absolute", left: 110, top: 270, width: 1050 }} />
      <div style={{ position: "absolute", right: 150, top: 200, opacity: 1 - rest }}><Orb size={120} rings={1} /></div>
    </Field>
  );
};

export const End = () => {
  const frame = useCurrentFrame();
  const p = pop(frame, 0);
  const line = ramp(frame, 66, 90);
  return (
    <Field base={colors.sky} glow="rgba(255,255,255,0.24)">
      <AbsoluteFill style={{ alignItems: "center", paddingTop: 130 }}>
        <div style={{ transform: `scale(${p})` }}><Orb size={330} rings={Math.min(1, p)} spin={-60 * (1 - p)} /></div>
        <div style={{ height: 46 }} />
        <Words text="Say it. Watch it happen." at={12} size={158} per={6} style={{ justifyContent: "center" }} />
        <div
          style={{
            marginTop: 62, display: "flex", alignItems: "center", gap: 26, background: colors.white, color: colors.navy,
            padding: "26px 48px", borderRadius: 80, fontFamily: fonts.display, fontSize: 50, fontWeight: 650,
            letterSpacing: "-0.02em", opacity: line, transform: `translateY(${mix(line, 44, 0)}px)`,
          }}
        >
          kaido-assistant.vercel.app
        </div>
        <div style={{ marginTop: 26, fontFamily: fonts.body, fontSize: 32, fontWeight: 500, color: "rgba(255,255,255,0.9)", opacity: ramp(frame, 90, 112) }}>
          Free for Mac with Apple silicon
        </div>
      </AbsoluteFill>
      <AbsoluteFill style={{ background: colors.navy, opacity: ramp(frame, 246, 268, ease.in) }} />
    </Field>
  );
};
