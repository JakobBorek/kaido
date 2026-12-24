import { AbsoluteFill, useCurrentFrame } from "remotion";
import { Field, Pointer, Words } from "../parts";
import { colors, ease, fonts, mix, pop, ramp } from "../theme";

/** One word per half beat, until the picture is full of them. */
const chores = [
  "Click.", "Scroll.", "Click.", "Type.", "Click.", "Drag.", "Click.", "Copy.", "Switch.", "Paste.", "Click.",
  "Search.", "Click.", "Click.",
];
const spots: [number, number, number][] = [
  [130, 90, 250], [1010, 330, 190], [250, 560, 210], [1180, 60, 200], [830, 700, 240], [60, 380, 150],
  [1420, 560, 190], [560, 300, 150], [1290, 830, 170], [420, 860, 160], [700, 60, 150], [1530, 270, 140],
  [40, 740, 150], [930, 520, 130],
];

export const Hook = () => {
  const frame = useCurrentFrame();
  const freeze = 165;
  const drop = ramp(frame, freeze, freeze + 16, ease.in);
  const current = Math.min(chores.length - 1, Math.floor(frame / 11));
  return (
    <Field base={colors.paper} glow="rgba(61,123,255,0.13)">
      <AbsoluteFill style={{ transform: `translateY(${drop * 1300}px) rotate(${drop * 5}deg)` }}>
        {chores.map((word, index) => {
          const p = pop(frame, index * 11);
          const [x, y, size] = spots[index];
          if (frame < index * 11) return null;
          return (
            <div
              key={index}
              style={{
                position: "absolute", left: x, top: y, fontFamily: fonts.display, fontWeight: 760, fontSize: size,
                letterSpacing: "-0.045em", lineHeight: 0.95, whiteSpace: "nowrap",
                color: index === current ? colors.navy : "#A9B4CF", opacity: Math.min(1, p * 2),
                transform: `scale(${mix(p, 1.5, 1)}) rotate(${mix(p, index % 2 ? 5 : -5, 0)}deg)`,
                transformOrigin: "0 100%",
              }}
            >
              {word}
            </div>
          );
        })}
        <Pointer
          color="#7C86A3" size={86} x={spots[current][0] + spots[current][2] * 1.5}
          y={spots[current][1] + spots[current][2] * 0.6} press={1 - ramp(frame % 11, 0, 9)}
        />
      </AbsoluteFill>
      <AbsoluteFill style={{ alignItems: "center", justifyContent: "center" }}>
        <Words text="That’s a lot of clicking." at={freeze + 14} size={150} color={colors.navy} per={5} />
      </AbsoluteFill>
    </Field>
  );
};
