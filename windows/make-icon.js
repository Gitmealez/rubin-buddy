// Builds windows/rick.ico from his idle frame: 16 to 256 pixels, every
// sprite pixel a whole number of icon pixels (nearest neighbour, never
// blurred), transparent around him. Small sizes show his face, middle ones
// his head and beard, large ones all of him.
//
//   node windows/make-icon.js            (writes windows/rick.ico)
//
// rick.exe gets it with csc's /win32icon:windows\rick.ico. Commit the .ico.

const fs = require('fs');
const path = require('path');
const zlib = require('zlib');
const { encodePNG } = require('../png');

const ROOT = path.join(__dirname, '..');

/// 8-bit RGBA, non-interlaced: what build.js writes.
function decodePNG(file) {
  const b = fs.readFileSync(file);
  if (b.readUInt32BE(0) !== 0x89504e47) throw new Error(file + ': not a PNG');
  let off = 8, width = 0, height = 0;
  const idat = [];
  while (off < b.length) {
    const len = b.readUInt32BE(off);
    const type = b.toString('ascii', off + 4, off + 8);
    const data = b.subarray(off + 8, off + 8 + len);
    if (type === 'IHDR') {
      width = data.readUInt32BE(0);
      height = data.readUInt32BE(4);
      if (data[8] !== 8 || data[9] !== 6 || data[12] !== 0) throw new Error(file + ': expected 8-bit RGBA, not interlaced');
    } else if (type === 'IDAT') {
      idat.push(data);
    }
    off += 12 + len;
  }
  const raw = zlib.inflateSync(Buffer.concat(idat));
  const stride = width * 4;
  const out = Buffer.alloc(height * stride);
  for (let y = 0; y < height; y++) {
    const filter = raw[y * (stride + 1)];
    for (let x = 0; x < stride; x++) {
      const v = raw[y * (stride + 1) + 1 + x];
      const a = x >= 4 ? out[y * stride + x - 4] : 0;
      const up = y > 0 ? out[(y - 1) * stride + x] : 0;
      const c = x >= 4 && y > 0 ? out[(y - 1) * stride + x - 4] : 0;
      let pred = 0;
      if (filter === 1) pred = a;
      else if (filter === 2) pred = up;
      else if (filter === 3) pred = (a + up) >> 1;
      else if (filter === 4) {
        const p = a + up - c, pa = Math.abs(p - a), pb = Math.abs(p - up), pc = Math.abs(p - c);
        pred = pa <= pb && pa <= pc ? a : pb <= pc ? up : c;
      }
      out[y * stride + x] = (v + pred) & 0xff;
    }
  }
  return { width, height, rgba: out };
}

const sprite = decodePNG(path.join(ROOT, 'frames', 'idle-0.png'));

// Him, without the faint ground shadow: every pixel at least half there.
let x0 = sprite.width, y0 = sprite.height, x1 = -1, y1 = -1;
for (let y = 0; y < sprite.height; y++) {
  for (let x = 0; x < sprite.width; x++) {
    if (sprite.rgba[(y * sprite.width + x) * 4 + 3] >= 128) {
      x0 = Math.min(x0, x); y0 = Math.min(y0, y); x1 = Math.max(x1, x); y1 = Math.max(y1, y);
    }
  }
}
const full = { x: x0, y: y0, w: x1 - x0 + 1, h: y1 - y0 + 1 };
const head = { x: full.x, y: full.y, w: full.w, h: Math.min(full.h, 23) };
const faceW = Math.min(full.w, 18);
const face = { x: full.x + Math.floor((full.w - faceW) / 2), y: full.y, w: faceW, h: 16 };
const face16 = { x: full.x + Math.floor((full.w - 16) / 2), y: full.y, w: 16, h: 16 };

// Size: which crop, at how many icon pixels per sprite pixel.
const PLAN = [
  [16, face16, 1], [20, face, 1], [24, head, 1], [32, full, 1], [40, full, 1],
  [48, head, 2], [64, full, 2], [128, full, 4], [256, full, 8],
];

function render(size, crop, k) {
  const out = Buffer.alloc(size * size * 4);
  const w = crop.w * k, h = crop.h * k;
  if (w > size || h > size) throw new Error(size + ': crop does not fit');
  const left = Math.floor((size - w) / 2), top = Math.floor((size - h) / 2);
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      const sx = crop.x + Math.floor(x / k), sy = crop.y + Math.floor(y / k);
      const s = (sy * sprite.width + sx) * 4, d = ((top + y) * size + left + x) * 4;
      if (sprite.rgba[s + 3] < 128) continue;  // the shadow stays out
      sprite.rgba.copy(out, d, s, s + 4);
    }
  }
  return out;
}

/// A 32-bit DIB with its AND mask, as icon directories want for small sizes.
function dib(size, rgba) {
  const header = Buffer.alloc(40);
  header.writeUInt32LE(40, 0);
  header.writeInt32LE(size, 4);
  header.writeInt32LE(size * 2, 8);
  header.writeUInt16LE(1, 12);
  header.writeUInt16LE(32, 14);
  const pixels = Buffer.alloc(size * size * 4);
  for (let y = 0; y < size; y++) {
    for (let x = 0; x < size; x++) {
      const s = (y * size + x) * 4, d = ((size - 1 - y) * size + x) * 4;
      pixels[d] = rgba[s + 2]; pixels[d + 1] = rgba[s + 1]; pixels[d + 2] = rgba[s]; pixels[d + 3] = rgba[s + 3];
    }
  }
  const maskStride = Math.ceil(size / 32) * 4;
  const mask = Buffer.alloc(maskStride * size);
  for (let y = 0; y < size; y++) {
    for (let x = 0; x < size; x++) {
      if (rgba[(y * size + x) * 4 + 3] === 0) mask[(size - 1 - y) * maskStride + (x >> 3)] |= 0x80 >> (x & 7);
    }
  }
  return Buffer.concat([header, pixels, mask]);
}

const images = PLAN.map(([size, crop, k]) => {
  const rgba = render(size, crop, k);
  return { size, data: size >= 256 ? encodePNG(size, size, rgba) : dib(size, rgba) };
});

const dir = Buffer.alloc(6 + 16 * images.length);
dir.writeUInt16LE(0, 0);
dir.writeUInt16LE(1, 2);
dir.writeUInt16LE(images.length, 4);
let offset = dir.length;
images.forEach((image, i) => {
  const e = 6 + i * 16;
  dir[e] = image.size >= 256 ? 0 : image.size;
  dir[e + 1] = image.size >= 256 ? 0 : image.size;
  dir.writeUInt16LE(1, e + 4);
  dir.writeUInt16LE(32, e + 6);
  dir.writeUInt32LE(image.data.length, e + 8);
  dir.writeUInt32LE(offset, e + 12);
  offset += image.data.length;
});
const ico = Buffer.concat([dir, ...images.map((image) => image.data)]);
const target = path.join(__dirname, 'rick.ico');
fs.writeFileSync(target, ico);
console.log('wrote ' + path.relative(ROOT, target) + ' (' + PLAN.map((p) => p[0]).join(', ') + ' px, ' + ico.length + ' bytes)');
