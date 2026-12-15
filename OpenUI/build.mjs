import { build } from "esbuild";
import { writeFile } from "node:fs/promises";
import { library } from "./library.mjs";
const out = "../Prism/Web/";
const prompt = library.prompt({
  bindings: true,
  examples: [],
});
await writeFile(out + "catalog.txt", prompt.slice(prompt.indexOf("## Syntax Rules")));
await build({
  entryPoints: ["runtime.jsx"], outfile: out + "openui.js",
  bundle: true, minify: true, target: "safari18", legalComments: "external",
  // Share the app’s bundled KaTeX fonts with PDF export.
  plugins: [{ name: "katex", setup(b) {
    b.onResolve({ filter: /katex[.]min[.]css$/ }, () => ({ path: "katex.css", namespace: "wisp" }));
    b.onLoad({ filter: /.*/, namespace: "wisp" }, () => ({ contents: "", loader: "empty" }));
  }}],
  define: { "process.env.NODE_ENV": '"production"' },
});
