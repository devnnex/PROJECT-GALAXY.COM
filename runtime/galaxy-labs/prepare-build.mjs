// Build-only adapter. Never publish the private strategy or compiled EX5.
import { readFile, writeFile, mkdir, realpath } from 'node:fs/promises';
import { resolve, sep } from 'node:path';
import { fileURLToPath } from 'node:url';

export function prepareLabsStrategy(source) {
  const pattern = /^\s*input\s+double\s+LoteDeseado\s*=\s*[^;]+;/gm;
  const matches = [...source.matchAll(pattern)];
  if (matches.length !== 1 || source.includes('LabsRequestedLot')) throw new Error('Unsupported private strategy shape');
  const declaration = matches[0], end = declaration.index + declaration[0].length;
  const tail = source.slice(end);
  if ((tail.match(/\bLoteDeseado\b/g) || []).length < 2 || !tail.includes('LoteAceptable')) throw new Error('Strategy risk sizing unavailable');
  return source.slice(0, end) + '\ndouble LabsRequestedLot=0.0;' + tail.replace(/\bLoteDeseado\b/g, 'LabsRequestedLot');
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const [sourcePath, outputPath] = process.argv.slice(2);
  if (!sourcePath || !outputPath) throw new Error('Supply private original source and private build directory');
  const repo = await realpath(fileURLToPath(new URL('../..', import.meta.url)));
  await mkdir(resolve(outputPath), { recursive: true });
  const output = await realpath(resolve(outputPath));
  if (output === repo || output.startsWith(repo + sep)) throw new Error('Private build must stay outside the repository');
  const source = await readFile(resolve(sourcePath), 'utf8');
  await writeFile(resolve(output, 'DevnexOriginal.mqh'), prepareLabsStrategy(source));
  await writeFile(resolve(output, 'GalaxyLabs.mq5'), await readFile(new URL('./GalaxyLabs.mq5', import.meta.url)));
  console.log('Private community build prepared; original source unchanged.');
}
