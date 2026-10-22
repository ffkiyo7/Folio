// Bundles the npm dependencies into Folio/Web/vendor so the app works offline and builds without node.
// Run `npm install && npm run build` here after changing a dependency, then commit the output.
import { build } from 'esbuild';
import { cpSync, mkdirSync, readdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const out = join(here, '../../Folio/Web/vendor');
rmSync(out, { recursive: true, force: true });
mkdirSync(join(out, 'fonts'), { recursive: true });

await build({
  entryPoints: [join(here, 'vendor-entry.js')],
  bundle: true,
  minify: true,
  format: 'iife',
  target: 'safari18',
  legalComments: 'eof',
  outfile: join(out, 'vendor.js')
});

// KaTeX: keep only the woff2 fonts and drop the woff/ttf fallbacks from the stylesheet.
const katexDist = join(here, 'node_modules/katex/dist');
const css = readFileSync(join(katexDist, 'katex.min.css'), 'utf8')
  .replace(/,url\(fonts\/[^)]+\.woff\) format\("woff"\)/g, '')
  .replace(/,url\(fonts\/[^)]+\.ttf\) format\("truetype"\)/g, '');
writeFileSync(join(out, 'katex.min.css'), css);
for (const f of readdirSync(join(katexDist, 'fonts'))) {
  if (f.endsWith('.woff2')) cpSync(join(katexDist, 'fonts', f), join(out, 'fonts', f));
}
console.log('vendor written to', out);
