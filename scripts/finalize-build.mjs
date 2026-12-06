import { readFile, writeFile } from 'node:fs/promises';

const html = (await readFile('dist/app.html', 'utf8')).replace(/\r+\n/g, '\n');
await writeFile('dist/app.html', html);
await writeFile('dist/index.html', html);
await writeFile('dist/.nojekyll', '');
const { version } = JSON.parse(await readFile('dist/version.json', 'utf8'));
if (!html.includes(`pwa-launch.js?build=${version}`) || !html.includes(`pwa-launch.css?build=${version}`)) {
  throw new Error('The PWA intro must use this build version so installed clients cannot reuse an outdated launcher.');
}
const worker = await readFile('dist/sw.js', 'utf8');
await writeFile('dist/sw.js', worker.replaceAll('__GALAXY_BUILD_ID__', version));
console.log('Static entry created: dist/index.html');
