// Serves the editor's timeline alone, from the frontend checkout mounted at /app.
import tailwind from "@tailwindcss/postcss";
import { defineConfig } from "vitest/config";
import react from "@vitejs/plugin-react";
import tsconfigPaths from "vite-tsconfig-paths";

export default defineConfig({
  root: __dirname,
  plugins: [react(), tsconfigPaths({ root: ".." })],
  // Tailwind scans the whole frontend for class names, not just this folder.
  css: { postcss: { plugins: [tailwind({ base: "/app" })] } },
  define: { "process.env": {} },
  server: { host: "0.0.0.0", port: 5199, fs: { allow: [".."] } },
});
