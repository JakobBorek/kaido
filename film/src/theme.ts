import { Easing, interpolate, spring, staticFile } from "remotion";

export const FPS = 60;
/** 120 beats a minute. Every cut lies on one. */
export const BEAT = FPS / 2;

export const colors = {
  sky: "#3D7BFF",
  deepSky: "#1F55E0",
  navy: "#0B1533",
  night: "#070D22",
  paper: "#EEF3FC",
  white: "#FFFFFF",
  red: "#FF3B30",
  yellow: "#FFD60A",
  quiet: "#6B7694",
  line: "#D5DEEF",
};

export const fonts = { display: "Funnel Display", body: "Funnel Sans", hand: "Caveat" };

export const ease = {
  out: Easing.bezier(0.16, 1, 0.3, 1),
  inOut: Easing.bezier(0.83, 0, 0.17, 1),
  in: Easing.bezier(0.7, 0, 0.84, 0),
  move: Easing.bezier(0.45, 0, 0.15, 1),
};

export const springs = {
  snappy: { damping: 15, stiffness: 190, mass: 0.6 },
  smooth: { damping: 22, stiffness: 90, mass: 1 },
  bouncy: { damping: 11, stiffness: 170, mass: 0.7 },
};

export const clamp = { extrapolateLeft: "clamp", extrapolateRight: "clamp" } as const;

/** From 0 to 1 between two frames. */
export const ramp = (frame: number, from: number, to: number, easing = ease.out) =>
  interpolate(frame, [from, to], [0, 1], { ...clamp, easing });

export const pop = (frame: number, at: number, config = springs.snappy) =>
  spring({ frame: frame - at, fps: FPS, config });

export const mix = (p: number, a: number, b: number) => a + (b - a) * p;

export const loadFonts = () => {
  const files: [string, string, string][] = [
    [fonts.display, "funnel-display-latin-wght-normal.woff2", "300 800"],
    [fonts.body, "funnel-sans-latin-wght-normal.woff2", "300 800"],
    [fonts.hand, "caveat-latin-wght-normal.woff2", "400 700"],
  ];
  return Promise.all(
    files.map(([name, file, weight]) => {
      const face = new FontFace(name, `url(${staticFile(file)})`, { weight });
      document.fonts.add(face);
      return face.load();
    }),
  );
};
