import { useCurrentFrame } from "remotion";
import { MAC, Mac, Window } from "../Mac";
import { Field, Hand, Heard, Ink, Orb, Words } from "../parts";
import { colors, ease, fonts, mix, ramp } from "../theme";

const stiff = ["Dear Anna, I would like to express my", "sincere gratitude for the pleasant dinner."];
const mine = ["hey Anna!! dinner was SO good, thank you", "next time I’m cooking, no arguing :)"];

/** Lines that are typed one after the other. */
const Typed = ({ lines, at, until, color, opacity = 1 }: {
  lines: string[]; at: number; until: number; color: string; opacity?: number;
}) => {
  const frame = useCurrentFrame();
  const all = lines.join("").length;
  let left = Math.round(ramp(frame, at, until, (t) => t) * all);
  return (
    <div style={{ color, opacity }}>
      {lines.map((line) => {
        const shown = line.slice(0, Math.max(0, left));
        const isTyping = left > 0 && left < line.length;
        left -= line.length;
        return (
          <div key={line} style={{ height: 58, whiteSpace: "nowrap", display: "flex", alignItems: "center" }}>
            {shown}
            {isTyping && <i style={{ width: 3, height: 38, background: colors.sky, marginLeft: 3 }} />}
          </div>
        );
      })}
    </div>
  );
};

/** First the email everybody has read before, then the one its owner would have written. */
export const Write = () => {
  const frame = useCurrentFrame();
  const gone = ramp(frame, 156, 172, ease.in);
  return (
    <Field base={colors.sky} glow="rgba(255,255,255,0.22)">
      <Words
        text="No stiff emails." at={10} out={150} size={132} per={5}
        style={{ position: "absolute", left: 90, top: 390, width: 560 }}
      />
      <Words
        text="And it writes like you." at={164} size={132} per={5} mark={4}
        style={{ position: "absolute", left: 90, top: 390, width: 560, zIndex: 0 }}
      />
      <Mac left={700} top={110} at={2} wallpaper="linear-gradient(160deg,#FFE3D3 0%,#F7A48B 50%,#8A4B9E 100%)"
        zoom={mix(ramp(frame, 120, 250, ease.move), 1, 1.1)} focus={[0.4, 0.55]}>
        <Window x={150} y={210} width={1010} height={560} title="New message">
          {[["To", "Anna"], ["Subject", "Dinner"]].map(([name, value]) => (
            <div key={name} style={{ display: "flex", gap: 18, padding: "15px 36px", borderBottom: `1px solid ${colors.line}`, fontSize: 25 }}>
              <span style={{ color: colors.quiet, width: 96 }}>{name}</span><span>{value}</span>
            </div>
          ))}
          <div style={{ position: "absolute", left: 36, top: 206, fontSize: 38, fontFamily: fonts.body }}>
            <Typed lines={stiff} at={72} until={112} color="#7C86A3" opacity={1 - gone} />
          </div>
          <div style={{ position: "absolute", left: 36, top: 206, fontSize: 38, fontWeight: 500, fontFamily: fonts.body }}>
            <Typed lines={mine} at={176} until={236} color={colors.navy} />
          </div>
        </Window>
        <div style={{ position: "absolute", left: 0, right: 0, top: 42, display: "grid", justifyItems: "center", gap: 8 }}>
          <Orb size={64} rings={1} level={frame > 14 && frame < 58 ? Math.abs(Math.sin(frame / 5)) : 0} />
          <Heard text="Thank Anna for dinner" at={18} per={10} />
        </div>
        <svg width={MAC.width} height={MAC.height} style={{ position: "absolute", inset: 0, opacity: 1 - gone }}>
          <Ink at={122} frames={14} width={8} d="M176 448 C360 438 560 456 838 442" />
          <Ink at={134} frames={14} width={8} d="M178 506 C400 498 620 514 900 500" />
        </svg>
        <Hand text="that’s how I talk!" at={244} frames={24} size={72} style={{ left: 560, top: 590, transform: "rotate(-3deg)" }} />
        <svg width={MAC.width} height={MAC.height} style={{ position: "absolute", inset: 0 }}>
          <Ink at={262} frames={16} d="M548 628 C500 622 452 600 428 556" />
          <Ink at={274} frames={8} d="M412 588 L426 552 L460 568" />
        </svg>
      </Mac>
    </Field>
  );
};
