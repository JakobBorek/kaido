import type { CSSProperties, ReactNode } from "react";
import { Img, staticFile, useCurrentFrame } from "remotion";
import { MAC, Mac, Window } from "../Mac";
import { Field, follow, Hand, Heard, Ink, Orb, Pointer, pressed, Ripple, Words } from "../parts";
import { colors, ease, fonts, mix, pop, ramp } from "../theme";

/** Kaido's icon at the top of the screen, with what it heard below. */
const Bar = ({ children, level = 0 }: { children: ReactNode; level?: number }) => (
  <div style={{ position: "absolute", left: 0, right: 0, top: 42, display: "grid", justifyItems: "center", gap: 8 }}>
    <Orb size={64} rings={1} level={level} />
    {children}
  </div>
);

const talking = (frame: number, from: number, to: number) =>
  frame > from && frame < to ? Math.abs(Math.sin(frame / 5) * Math.cos(frame / 9)) : 0;

const Bubble = ({ mine, children, style }: { mine?: boolean; children: ReactNode; style?: CSSProperties }) => (
  <div
    style={{
      alignSelf: mine ? "flex-end" : "flex-start", background: mine ? colors.sky : "#E8EDF8",
      color: mine ? colors.white : colors.navy, padding: "16px 24px", borderRadius: 28, fontSize: 27, maxWidth: 560,
      ...style,
    }}
  >
    {children}
  </div>
);

export const Message = () => {
  const frame = useCurrentFrame();
  const text = "Running ten minutes late, sorry!";
  const typed = Math.round(ramp(frame, 158, 212, (t) => t) * text.length);
  const clicks = [146, 238];
  const sent = frame >= 242;
  const at = follow(frame, [[96, 1180, 260], [140, 560, 742], [214, 600, 746], [234, 1096, 742], [300, 1150, 640]]);
  const bubble = pop(frame, 242);
  return (
    <Field base={colors.navy} glow="rgba(61,123,255,0.38)">
      <Words
        text="Say it." at={14} out={236} size={146} style={{ position: "absolute", left: 100, top: 440 }}
      />
      <Words
        text="It’s sent." at={250} size={146} mark={1}
        style={{ position: "absolute", left: 100, top: 440, zIndex: 0 }}
      />
      <Mac left={720} top={130} at={6} zoom={mix(ramp(frame, 120, 240, ease.move), 1, 1.07)} focus={[0.45, 0.85]}
        wallpaper="linear-gradient(160deg,#9CC2FF 0%,#5E8DF5 45%,#2C49B8 100%)">
        <Window x={250} y={230} width={900} height={560} title="Anna">
          <div style={{ padding: 28, display: "flex", flexDirection: "column", gap: 16, height: 372 }}>
            <Bubble>Table for two at seven?</Bubble>
            <Bubble mine>Perfect, see you there.</Bubble>
            <Bubble>I’m here already, by the window</Bubble>
            {sent && (
              <Bubble mine style={{ transform: `scale(${bubble})`, transformOrigin: "100% 100%" }}>{text}</Bubble>
            )}
          </div>
          <div style={{ position: "absolute", left: 24, right: 24, bottom: 22, display: "flex", gap: 14 }}>
            <div
              style={{
                flex: 1, height: 58, borderRadius: 29, border: `2px solid ${frame > 146 && !sent ? colors.sky : colors.line}`,
                display: "flex", alignItems: "center", padding: "0 24px", fontSize: 26,
                color: typed && !sent ? colors.navy : "#9AA6C2",
              }}
            >
              {sent || !typed ? "Message" : text.slice(0, typed)}
              {frame > 146 && !sent && frame % 40 < 24 && <i style={{ width: 3, height: 30, background: colors.sky, marginLeft: 3 }} />}
            </div>
            <div
              style={{
                width: 108, borderRadius: 29, background: colors.sky, color: colors.white, display: "grid",
                placeItems: "center", fontSize: 25, fontWeight: 650,
                transform: `scale(${1 - pressed(frame, [238]) * 0.1})`,
              }}
            >
              Send
            </div>
          </div>
        </Window>
        <Bar level={talking(frame, 26, 92)}>
          <Heard text="Tell Anna I’m ten minutes late" at={34} per={10} done={{ at: 250, text: "Sent to Anna" }} />
        </Bar>
        {clicks.map((click, index) => (
          <Ripple key={click} at={click} x={index ? 1102 : 566} y={748} />
        ))}
        {frame > 92 && <Pointer {...at} press={pressed(frame, clicks)} />}
      </Mac>
    </Field>
  );
};

export const Teach = () => {
  const frame = useCurrentFrame();
  return (
    <Field base={colors.yellow} glow="rgba(255,255,255,0.5)">
      <Words
        text="Ask how, and it draws on your screen." at={10} size={108} color={colors.navy} per={5}
        style={{ position: "absolute", left: 1330, top: 300, width: 520 }}
      />
      <Mac left={-170} top={110} at={2} tilt={-1} wallpaper="linear-gradient(160deg,#FFE9C9 0%,#FF9E7A 50%,#B1477E 100%)"
        zoom={mix(ramp(frame, 110, 230, ease.move), 1, 1.1)} focus={[0.2, 0.5]}>
        <Window x={120} y={190} width={1160} height={600} title="Holiday film">
          <div style={{ display: "flex", justifyContent: "space-between", padding: "18px 24px", fontSize: 22 }}>
            <span style={{ color: colors.quiet }}>Library · Titles · Sound</span>
            <span style={{ display: "flex", gap: 14 }}>
              {["Undo", "Preview", "Share"].map((name) => (
                <b key={name} style={{ padding: "8px 20px", borderRadius: 12, background: "#EDF1FA", fontWeight: 600 }}>
                  {name}
                </b>
              ))}
            </span>
          </div>
          <div style={{ margin: "4px 24px", height: 330, borderRadius: 14, background: "radial-gradient(circle at 24% 62%,#FFF6D8 0 9%,transparent 9.4%), linear-gradient(180deg,#DCEBFF 0%,#EAF3FF 62%,#8FC3E8 62.4%,#BFE0F2 100%)" }} />
          <div style={{ display: "flex", gap: 8, padding: "18px 24px" }}>
            {[180, 260, 140, 300, 160].map((width, index) => (
              <i key={index} style={{ width, height: 84, borderRadius: 10, background: ["#8FB4FF", "#5E8DF5", "#F6B26B", "#8FB4FF", "#C98BC1"][index] }} />
            ))}
          </div>
        </Window>
        <Bar level={talking(frame, 14, 76)}>
          <Heard text="How do I export this?" at={20} per={10} />
        </Bar>
        <svg width={MAC.width} height={MAC.height} style={{ position: "absolute", inset: 0 }}>
          <Ink at={104} frames={30} d="M1208 236 C1160 236 1140 262 1148 288 C1158 318 1262 322 1280 284 C1292 250 1240 232 1186 240" />
          <Ink at={140} frames={20} d="M1030 452 C1080 430 1150 390 1200 334" />
          <Ink at={158} frames={10} d="M1158 344 L1202 332 L1200 378" />
        </svg>
        <Hand text="Click here," at={160} frames={26} size={74} style={{ left: 740, top: 432, transform: "rotate(-3deg)" }} />
        <Hand text="then “Export”" at={184} frames={30} size={74} style={{ left: 750, top: 500, transform: "rotate(-3deg)" }} />
      </Mac>
    </Field>
  );
};

const graphite = "#4B5163";

const Fraction = ({ top, bottom, x, y, at, size = 76 }: {
  top: string; bottom: string; x: number; y: number; at: number; size?: number;
}) => (
  <>
    <Hand text={top} at={at} frames={12} size={size} color={graphite} style={{ left: x, top: y }} />
    <svg width={90} height={20} style={{ position: "absolute", left: x - 16, top: y + size * 0.92, overflow: "visible" }}>
      <Ink d="M2 8 C24 5 42 10 64 6" at={at + 10} frames={9} color={graphite} width={5} />
    </svg>
    <Hand text={bottom} at={at + 18} frames={12} size={size} color={graphite} style={{ left: x, top: y + size * 1.06 }} />
  </>
);

const Printed = ({ top, bottom }: { top: string; bottom: string }) => (
  <span style={{ display: "inline-grid", justifyItems: "center", lineHeight: 1.05, fontWeight: 600 }}>
    <span>{top}</span>
    <i style={{ width: "120%", height: 4, background: colors.navy, margin: "4px 0" }} />
    <span>{bottom}</span>
  </span>
);

export const Maths = () => {
  const frame = useCurrentFrame();
  return (
    <Field base={colors.paper} glow="rgba(61,123,255,0.2)">
      <Words
        text="It shows its work, in pencil." at={10} size={116} color={colors.navy} per={5}
        style={{ position: "absolute", left: 90, top: 350, width: 540 }}
      />
      <Mac left={720} top={110} at={2} wallpaper="linear-gradient(160deg,#CFE0FF 0%,#8AAEFF 60%,#5574D8 100%)"
        zoom={mix(ramp(frame, 90, 230, ease.move), 1, 1.12)} focus={[0.6, 0.6]}>
        <Window x={170} y={180} width={1060} height={640} title="Fractions, page 4">
          <div style={{ padding: "34px 56px", fontSize: 46 }}>
            <div style={{ fontSize: 30, fontWeight: 650 }}>Work out. Write your answer as a mixed number.</div>
            <div style={{ display: "flex", alignItems: "center", gap: 26, marginTop: 66, fontSize: 60 }}>
              <span style={{ fontSize: 30, color: colors.quiet }}>1</span>
              <Printed top="1" bottom="2" /> + <Printed top="3" bottom="4" /> =
            </div>
            <div style={{ height: 3, background: colors.line, marginTop: 96 }} />
            <div style={{ height: 3, background: colors.line, marginTop: 92 }} />
          </div>
        </Window>
        <Bar level={talking(frame, 14, 74)}>
          <Heard text="Solve this one for me" at={20} per={11} />
        </Bar>
        <Fraction top="2" bottom="4" x={600} y={356} at={98} />
        <Hand text="+" at={122} frames={6} size={76} color={graphite} style={{ left: 668, top: 398 }} />
        <Fraction top="3" bottom="4" x={732} y={356} at={130} />
        <Hand text="=" at={158} frames={8} size={76} color={graphite} style={{ left: 806, top: 398 }} />
        <Fraction top="5" bottom="4" x={872} y={356} at={168} />
        <Hand text="= 1" at={200} frames={14} size={84} color={graphite} style={{ left: 944, top: 394 }} />
        <Fraction top="1" bottom="4" x={1086} y={356} at={216} />
        <svg width={MAC.width} height={MAC.height} style={{ position: "absolute", inset: 0 }}>
          <Ink at={252} frames={18} color={graphite} width={5} d="M952 540 C1000 534 1070 542 1142 534" />
          <Ink at={264} frames={18} color={graphite} width={5} d="M960 553 C1010 547 1076 555 1138 547" />
        </svg>
      </Mac>
    </Field>
  );
};

export const Ship = () => {
  const frame = useCurrentFrame();
  const grow = ramp(frame, 168, 214, ease.inOut);
  const first = ramp(frame, 62, 118, ease.move);
  const second = pop(frame, 124);
  const width = mix(grow, 900, 2060);
  const height = (width * 700) / 1100;
  return (
    <Field base={colors.night} glow="rgba(61,123,255,0.3)">
      <Mac left={260} top={110} at={2} tilt={0.4} wallpaper="linear-gradient(160deg,#25356F 0%,#131C45 60%,#0A1130 100%)">
        <Bar level={talking(frame, 14, 74)}>
          <Heard text="Draw me a ship in a storm" at={18} per={8} />
        </Bar>
      </Mac>
      <div
        style={{
          position: "absolute", left: 960 - width / 2, top: mix(grow, 620, 540) - height / 2, width, height,
          borderRadius: mix(grow, 26, 0), overflow: "hidden", clipPath: `circle(${first * 120}% at 42% 40%)`,
          boxShadow: "0 40px 120px rgba(0,0,0,0.6)",
          transform: `scale(${mix(ramp(frame, 214, 360, ease.out), 1, 1.05)})`,
        }}
      >
        <Img src={staticFile("ship-1.svg")} style={{ position: "absolute", inset: 0, width: "100%", height: "100%" }} />
        <Img
          src={staticFile("ship-2.svg")}
          style={{
            position: "absolute", inset: 0, width: "100%", height: "100%", opacity: Math.min(1, second * 1.5),
            transform: `translateY(${mix(second, 90, 0) + Math.sin(frame / 26) * 5}px) rotate(${Math.sin(frame / 34) * 0.5}deg)`,
          }}
        />
      </div>
      <div style={{ position: "absolute", left: 110, bottom: 84 }}>
        <Words text="Yes, it drew that." at={222} size={150} per={6} />
        <div
          style={{
            fontFamily: fonts.body, fontSize: 32, color: "rgba(255,255,255,0.78)", marginTop: 12,
            opacity: ramp(frame, 262, 282), transform: `translateY(${mix(ramp(frame, 262, 282), 16, 0)}px)`,
          }}
        >
          A real Kaido drawing, made with Claude Opus. Time shortened.
        </div>
      </div>
    </Field>
  );
};
