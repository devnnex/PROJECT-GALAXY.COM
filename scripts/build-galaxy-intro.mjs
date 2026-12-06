// Rebuild from traced curves, never by enlarging the old compressed pixels.
// Usage: GALAXY_MEDIA_TOOLS=<directory with sharp installed> FFMPEG=<binary> node scripts/build-galaxy-intro.mjs
import { createRequire } from 'node:module';
import { readFile, writeFile, mkdir } from 'node:fs/promises';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { resolve, join } from 'node:path';

const root = resolve(import.meta.dirname, '..');
const require = createRequire(join(resolve(process.env.GALAXY_MEDIA_TOOLS || join(root, 'artifacts/pwa-cinematic')), 'package.json'));
const sharp = require('sharp'); sharp.concurrency(1);
const ffmpeg = process.env.FFMPEG || 'ffmpeg';
const motion = JSON.parse(await readFile(join(root, 'assets/galaxy-intro/motion.json'), 'utf8'));
const publicDir = join(root, 'public'); await mkdir(publicDir, { recursive: true });
const frameSvg = path => `<svg xmlns="http://www.w3.org/2000/svg" width="7680" height="4320" viewBox="${motion.viewBox}"><rect x="0" y="70" width="720" height="405" fill="#000"/><path fill="#fff" fill-rule="evenodd" d="${path}"/></svg>`;
const vectorFrames = [...motion.frames, motion.frames.at(-1)].map(path => path || 'M0 0');
const animated = `<svg xmlns="http://www.w3.org/2000/svg" width="7680" height="4320" viewBox="${motion.viewBox}"><rect x="0" y="70" width="720" height="405" fill="#000"/><path fill="#fff" fill-rule="evenodd" d="${vectorFrames[0]}"><animate attributeName="d" dur="${motion.duration}s" calcMode="discrete" repeatCount="1" fill="freeze" values="${vectorFrames.join(';')}"/></path></svg>`;
await writeFile(join(publicDir, 'galaxy-launch-motion.svg'), animated);
await sharp(Buffer.from(frameSvg(motion.frames[50]))).resize(1920, 1080).webp({ lossless: true }).toFile(join(publicDir, 'galaxy-launch-poster.webp'));
if (process.argv.includes('--vectors-only')) { console.log('Scalable animation and poster generated.'); process.exit(0); }
const bell = shift => `if(gte(t,${motion.chimeAt}),0.17*(1-exp(-700*(t-${motion.chimeAt})))*exp(-6*(t-${motion.chimeAt}))*(sin(2*PI*1318.51*(t-${motion.chimeAt}))+${shift}*sin(2*PI*2637.02*(t-${motion.chimeAt}))),0)`;
const audio = `aevalsrc=exprs='${bell('.28')}|${bell('.24')}':s=48000:d=${motion.duration}`;
const master = spawn(ffmpeg, ['-hide_banner', '-loglevel', 'error', '-y', '-f', 'image2pipe', '-framerate', String(motion.fps), '-i', 'pipe:0', '-f', 'lavfi', '-i', audio,
  '-map', '0:v:0', '-map', '1:a:0', '-c:v', 'libx264', '-preset', 'ultrafast', '-crf', '18', '-profile:v', 'high', '-level:v', '6.2', '-pix_fmt', 'yuv420p', '-threads', '2', '-c:a', 'aac', '-b:a', '192k', '-ar', '48000', '-movflags', '+faststart', '-t', String(motion.duration), join(publicDir, 'galaxy-launch-8k.mp4')], { windowsHide: true, stdio: ['pipe', 'ignore', 'pipe'] });
let failure = ''; master.stderr.on('data', data => { failure += data; });
master.stdin.on('error', () => {});
const completed = once(master, 'close');
for (let index = 0; index < motion.frames.length; index++) {
  const png = await sharp(Buffer.from(frameSvg(motion.frames[index]))).png({ compressionLevel: 1 }).toBuffer();
  if (!master.stdin.write(png)) await once(master.stdin, 'drain');
  if (index % 25 === 0) console.log(`8K render: ${index + 1}/${motion.frames.length}`);
}
master.stdin.end();
if ((await completed)[0] !== 0) throw new Error(`8K render failed: ${failure}`);
const hd = spawn(ffmpeg, ['-hide_banner', '-loglevel', 'error', '-y', '-i', join(publicDir, 'galaxy-launch-8k.mp4'), '-vf', 'scale=1920:1080:flags=lanczos', '-c:v', 'libx264', '-preset', 'slow', '-crf', '15', '-profile:v', 'high', '-level:v', '4.1', '-pix_fmt', 'yuv420p', '-threads', '2', '-c:a', 'copy', '-movflags', '+faststart', join(publicDir, 'galaxy-launch.mp4')], { windowsHide: true, stdio: ['ignore', 'ignore', 'pipe'] });
hd.stderr.on('data', data => { failure += data; });
if ((await once(hd, 'close'))[0] !== 0) throw new Error(`HD render failed: ${failure}`);
await writeFile(join(publicDir, 'galaxy-launch-media.json'), JSON.stringify({ duration: motion.duration, fps: motion.fps, chimeAt: motion.chimeAt, audio: { codec: 'aac', sampleRate: 48000, channels: 2 }, hd: { file: 'galaxy-launch.mp4', width: 1920, height: 1080 }, master: { file: 'galaxy-launch-8k.mp4', width: 7680, height: 4320 }, vector: 'galaxy-launch-motion.svg', source: 'frame-by-frame curve reconstruction of the supplied animation' }));
console.log('8K master, compatible Full HD, scalable motion and embedded stereo bell generated.');
