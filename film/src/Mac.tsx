import type { CSSProperties, ReactNode } from "react";
import { useCurrentFrame } from "remotion";
import { colors, fonts, mix, pop, springs } from "./theme";

export const MAC = { width: 1400, height: 860 };

/** A desktop, seen slightly from the side, that straightens up as it arrives. */
export const Mac = ({ at = 0, tilt = 1, zoom = 1, focus = [0.5, 0.5], left, top, children, wallpaper }: {
  at?: number; tilt?: number; zoom?: number; focus?: [number, number]; left: number; top: number;
  children: ReactNode; wallpaper: string;
}) => {
  const frame = useCurrentFrame();
  const p = pop(frame, at, springs.smooth);
  const sway = Math.sin(frame / 80) * 0.7;
  return (
    <div style={{ position: "absolute", left, top, perspective: 2400 }}>
      <div
        style={{
          width: MAC.width, height: MAC.height, borderRadius: 34, overflow: "hidden", position: "relative",
          background: wallpaper, opacity: Math.min(1, p * 1.5),
          transformOrigin: `${focus[0] * 100}% ${focus[1] * 100}%`,
          transform: `translateY(${mix(p, 320, 0)}px) rotateY(${mix(p, -24, -7 * tilt) + sway}deg) rotateX(${mix(p, 18, 3 * tilt)}deg) scale(${mix(p, 0.8, 1) * zoom})`,
          boxShadow: "0 0 0 10px #0A1026, 0 0 0 12px #33406B, 0 70px 140px -20px rgba(5,10,35,0.6)",
        }}
      >
        <div
          style={{
            height: 34, display: "flex", alignItems: "center", gap: 26, padding: "0 22px", fontSize: 17,
            fontFamily: fonts.body, fontWeight: 500, color: colors.white, background: "rgba(8,14,38,0.35)",
          }}
        >
          <i style={{ width: 13, height: 13, borderRadius: "50%", background: colors.white, opacity: 0.9 }} />
          <b>File</b><span>Edit</span><span>View</span><span>Window</span>
          <span style={{ marginLeft: "auto" }}>9:41</span>
        </div>
        {children}
      </div>
    </div>
  );
};

export const Window = ({ x, y, width, height, title, children, style }: {
  x: number; y: number; width: number; height: number; title: string; children: ReactNode; style?: CSSProperties;
}) => (
  <div
    style={{
      position: "absolute", left: x, top: y, width, height, borderRadius: 18, background: colors.white,
      boxShadow: "0 30px 80px rgba(6,12,40,0.38)", overflow: "hidden", fontFamily: fonts.body, color: colors.navy,
      ...style,
    }}
  >
    <div
      style={{
        height: 50, display: "flex", alignItems: "center", gap: 10, padding: "0 18px",
        borderBottom: `1px solid ${colors.line}`, fontSize: 19, fontWeight: 600,
      }}
    >
      {["#FF5F57", "#FEBC2E", "#28C840"].map((dot) => (
        <i key={dot} style={{ width: 14, height: 14, borderRadius: "50%", background: dot }} />
      ))}
      <span style={{ margin: "0 auto", transform: "translateX(-34px)" }}>{title}</span>
    </div>
    {children}
  </div>
);
