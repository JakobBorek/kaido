import { Composition } from "remotion";
import { Film, LENGTH } from "./Film";
import { FPS } from "./theme";

export const Root = () => (
  <Composition id="Film" component={Film} durationInFrames={LENGTH} fps={FPS} width={1920} height={1080} />
);
