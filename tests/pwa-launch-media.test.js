import { readFileSync } from 'node:fs';
import { expect, it } from 'vitest';
const read = name => readFileSync(new URL(`../public/${name}`, import.meta.url));
const metadata = JSON.parse(read('galaxy-launch-media.json'));

it.each([['galaxy-launch-8k.mp4', 7680, 4320], ['galaxy-launch.mp4', 1920, 1080]])('ships %s with the declared resolution and an embedded stereo audio track', (name, width, height) => {
  const bytes = read(name), videoDescription = bytes.indexOf('stsd'), video = videoDescription + 16;
  expect(bytes.toString('ascii', video, video + 4)).toBe('avc1');
  expect(bytes.readUInt16BE(video + 28)).toBe(width); expect(bytes.readUInt16BE(video + 30)).toBe(height);
  const audioDescription = bytes.indexOf('stsd', videoDescription + 4), audio = audioDescription + 16;
  expect(audioDescription).toBeGreaterThan(videoDescription); expect(bytes.toString('ascii', audio, audio + 4)).toBe('mp4a');
  expect(bytes.readUInt16BE(audio + 20)).toBe(2); expect(bytes.readUInt32BE(audio + 28) >>> 16).toBe(48000);
  expect(bytes.indexOf('moov')).toBeLessThan(bytes.indexOf('mdat'));
  const movie = bytes.indexOf('mvhd'); expect(bytes.readUInt32BE(movie + 20) / bytes.readUInt32BE(movie + 16)).toBeCloseTo(metadata.duration, 1);
});
it('keeps the original motion as smooth curves and a complete finite vector animation', () => {
  const motion = JSON.parse(readFileSync(new URL('../assets/galaxy-intro/motion.json', import.meta.url), 'utf8'));
  const svg = read('galaxy-launch-motion.svg').toString('utf8');
  expect(motion.frames.length / motion.fps).toBe(metadata.duration); expect(motion.frames.length).toBe(190);
  expect(motion.frames.every((frame, index) => (index === 0 && frame === '') || (frame.length > 10 && /^[MLCZHVQSTA0-9e+.,\s-]+$/i.test(frame)))).toBe(true);
  expect(svg).toContain('width="7680" height="4320"'); expect(svg).toContain('dur="7.6s"'); expect(svg).toContain('repeatCount="1"');
  expect(svg).not.toMatch(/<script|<image|https?:\/\/(?!www.w3.org)/);
  expect(metadata.chimeAt).toBeGreaterThan(6); expect(metadata.chimeAt).toBeLessThan(metadata.duration - .7);
});
