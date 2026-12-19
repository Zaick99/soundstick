// Usage: node desktop/smoke-test.mjs <url> <ffmpeg>
// Checks a running desktop build: page, bundled tools and a real sticker with a chosen area.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

const [url, ffmpeg] = process.argv.slice(2);
const deadline = Date.now() + 120_000;
let status = null;
while (!status) {
  try {
    status = await (await fetch(`${url}/api/status`)).json();
  } catch {
    if (Date.now() > deadline) throw new Error(`Nothing answers on ${url}`);
    await new Promise((r) => setTimeout(r, 500));
  }
}
console.log('version', status.version, '·', status.ffmpeg.ffmpeg, '· yt-dlp', status.ytdlp.version);
assert.equal(status.ffmpeg.ok, true, 'ffmpeg');
assert.equal(status.ytdlp.ok, true, 'yt-dlp');
assert.match(await (await fetch(url)).text(), /id="cropBox"/);

const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'soundstick-smoke-'));
try {
  const clip = path.join(dir, 'clip.mp4');
  execFileSync(ffmpeg, ['-v', 'error', '-f', 'lavfi', '-i', 'testsrc2=s=640x360:r=24:d=2', '-f', 'lavfi', '-i', 'sine=d=2', '-c:v', 'libx264', '-pix_fmt', 'yuv420p', '-c:a', 'aac', '-shortest', clip]);
  const form = new FormData();
  form.append('visual', new Blob([fs.readFileSync(clip)], { type: 'video/mp4' }), 'clip.mp4');
  form.append('options', JSON.stringify({ title: 'smoke', fitMode: 'cover', cropRect: { x: 0.5, y: 0.2, w: 0.25, h: 0.25 * (640 / 360) } }));
  const res = await fetch(`${url}/api/stickers/build`, { method: 'POST', body: form });
  const body = await res.json();
  assert.equal(res.status, 200, JSON.stringify(body));
  assert.equal(body.sticker.visual.width, 512);
  assert.equal(body.sticker.verified.exifSoundSha256Match, true);
  await fetch(`${url}/api/stickers/${body.sticker.id}`, { method: 'DELETE' });
  console.log('sticker ok:', body.sticker.visual.fps, 'fps,', body.sticker.visual.sizeBytes, 'bytes');
} finally {
  fs.rmSync(dir, { recursive: true, force: true });
}
