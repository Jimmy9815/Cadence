import { defineConfig } from "mygo-cli";

export default defineConfig({
  name: "Cadence",
  slug: "cadence",
  identifier: "com.jimmylau.Cadence",
  version: "2.0.0",
  devUrl: "http://localhost:5173",
  devCommand: "bun run dev:web",
  buildCommand: "bun run build:web",
  frontendDist: "dist",
  bindings: "src/mygo.ts",
  out: "build",
});
