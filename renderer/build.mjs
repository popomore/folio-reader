import { execFileSync } from "node:child_process";
import { copyFile, mkdir } from "node:fs/promises";
import { resolve } from "node:path";
import { fileURLToPath } from "node:url";

const output = process.argv[2];
if (!output) throw new Error("Provide the resource output directory.");
const root = fileURLToPath(new URL(".", import.meta.url));
// Cache portable bundles; copy them to each native build's staging directory on every invocation.
execFileSync("npm", ["run", "pack"], { cwd: root, stdio: "inherit" });
await mkdir(output, { recursive: true });
for (const name of ["reader", "static-html", "model-viewer", "web-import"]) {
  await copyFile(resolve(root, "dist", name, `${name}.js`), resolve(output, `${name}.js`));
}
