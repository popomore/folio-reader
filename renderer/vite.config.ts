import { defineConfig } from "vite-plus";

export default defineConfig({
  fmt: { ignorePatterns: ["node_modules/**", "dist/**"], sortPackageJson: false },
  lint: {
    ignorePatterns: ["node_modules/**", "dist/**"],
    env: { browser: true, node: true, es2022: true },
    jsPlugins: [{ name: "vite-plus", specifier: "vite-plus/oxlint-plugin" }],
    rules: { "vite-plus/prefer-vite-plus-imports": "error" },
    options: { typeAware: true, typeCheck: true },
  },
  run: {
    cache: { tasks: true, scripts: false },
    tasks: {
      bundle: {
        command: "vp pack",
        cache: {
          env: ["NODE_ENV"],
          input: [
            { auto: true },
            "*.js",
            "tsconfig.json",
            "package-lock.json",
            "vite.config.ts",
            "!dist/**",
          ],
          output: ["dist/**"],
        },
      },
    },
  },
  // Separate output folders let the self-contained IIFEs build without a clean race.
  pack: ["reader", "model-viewer", "model-checks", "web-import"].map((name) => ({
    entry: { [name]: `${name}.js` },
    outDir: `dist/${name}`,
    clean: true,
    platform: "browser",
    format: "iife",
    target: "safari17",
    dts: false,
    sourcemap: false,
    minify: true,
    define: { "process.env.NODE_ENV": JSON.stringify("production") },
    deps: { alwaysBundle: [/.*/], onlyBundle: false },
    outputOptions: { comments: { legal: true }, entryFileNames: "[name].js" },
  })),
});
