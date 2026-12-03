const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const zlib = require('node:zlib');

const root = path.join(__dirname, '..');

test('Chrome installation uses the e-Cuti name and valid square icons', () => {
  const html = fs.readFileSync(path.join(root, 'index.html'), 'utf8');
  const manifest = JSON.parse(fs.readFileSync(path.join(root, 'manifest.webmanifest'), 'utf8'));

  assert.match(html, /<title>e-Cuti<\/title>/);
  assert.match(html, /<link rel="manifest" href="manifest\.webmanifest">/);
  assert.equal(manifest.name, 'e-Cuti');
  assert.equal(manifest.short_name, 'e-Cuti');
  assert.equal(manifest.start_url, './');
  assert.equal(manifest.display, 'standalone');

  for (const size of [192, 512]) {
    const icon = manifest.icons.find(item => item.sizes === `${size}x${size}`);
    assert.ok(icon);
    assert.equal(icon.type, 'image/png');
    const image = fs.readFileSync(path.join(root, icon.src));
    assert.equal(image.subarray(0, 8).toString('hex'), '89504e470d0a1a0a');
    assert.equal(image.readUInt32BE(16), size);
    assert.equal(image.readUInt32BE(20), size);
    assert.equal(image[24], 8);
    assert.equal(image[25], 6);
    const data = [];
    for (let offset = 8; offset < image.length;) {
      const length = image.readUInt32BE(offset);
      if (image.toString('ascii', offset + 4, offset + 8) === 'IDAT') {
        data.push(image.subarray(offset + 8, offset + 8 + length));
      }
      offset += 12 + length;
    }
    const pixels = zlib.inflateSync(Buffer.concat(data));
    assert.equal(pixels[4], 0, 'top-left corner must be transparent');
  }
});
