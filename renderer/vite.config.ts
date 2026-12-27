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
  // Separate output folders let the self-contained bundles build without a clean race.
  // web-import uses format "es" (with no exports) so webxtract's top-level await runs inside callAsyncJavaScript.
  pack: ["reader", "static-html", "model-viewer", "model-checks", "web-import"].map((name) => ({
    entry: { [name]: `${name}.js` },
    outDir: `dist/${name}`,
    clean: true,
    platform: "browser",
    format: name === "web-import" ? "es" : "iife",
    target: "safari17",
    dts: false,
    sourcemap: false,
    minify: true,
    define: { "process.env.NODE_ENV": JSON.stringify("production") },
    deps: { alwaysBundle: [/.*/], onlyBundle: false },
    outputOptions: { comments: { legal: true }, entryFileNames: "[name].js" },
  })),
});
