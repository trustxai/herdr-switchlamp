import React from "react";
import { Composition } from "remotion";
import { Demo, FPS, HEIGHT, TOTAL_SECONDS, WIDTH } from "./Demo";

export const Root = () => (
  <Composition
    id="Demo"
    component={Demo}
    durationInFrames={Math.round(TOTAL_SECONDS * FPS)}
    fps={FPS}
    width={WIDTH}
    height={HEIGHT}
  />
);
