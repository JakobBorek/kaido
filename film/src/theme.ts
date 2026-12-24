import { Easing, interpolate, staticFile } from "remotion";

export const FPS = 30;

export const colors = { sky: "#3D7BFF", navy: "#0B1533", night: "#04060E", white: "#FFFFFF", dim: "#A9B6D8" };
export const fonts = { display: "Funnel Display", body: "Funnel Sans" };
export const ease = { out: Easing.bezier(0.16, 1, 0.3, 1), in: Easing.bezier(0.7, 0, 0.84, 0) };
export const clamp = { extrapolateLeft: "clamp", extrapolateRight: "clamp" } as const;

/** From 0 to 1 between two frames. */
export const ramp = (frame: number, from: number, to: number, easing = ease.out) =>
  interpolate(frame, [from, to], [0, 1], { ...clamp, easing });
export const mix = (p: number, a: number, b: number) => a + (b - a) * p;

export const loadFonts = () =>
  Promise.all(
    [
      [fonts.display, "funnel-display-latin-wght-normal.woff2"],
      [fonts.body, "funnel-sans-latin-wght-normal.woff2"],
    ].map(([name, file]) => {
      const face = new FontFace(name, `url(${staticFile(file)})`, { weight: "300 800" });
      document.fonts.add(face);
      return face.load();
    }),
  );
