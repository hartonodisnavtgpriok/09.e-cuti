const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

const extension = path.join(__dirname, '..', 'extension');
const manifest = JSON.parse(fs.readFileSync(path.join(extension, 'manifest.json'), 'utf8'));

test('extension manifest declares a toolbar action with valid icons', () => {
  assert.equal(manifest.manifest_version, 3);
  assert.equal(manifest.name, 'e-Cuti');
  assert.equal(manifest.action.default_title, 'Buka e-Cuti');
  assert.equal(manifest.permissions, undefined);
  assert.equal(manifest.host_permissions, undefined);
  for (const size of [16, 48, 128]) {
    assert.equal(manifest.action.default_icon[size], manifest.icons[size]);
    const icon = fs.readFileSync(path.join(extension, manifest.icons[size]));
    assert.equal(icon.subarray(0, 8).toString('hex'), '89504e470d0a1a0a');
    assert.equal(icon.readUInt32BE(16), size);
    assert.equal(icon.readUInt32BE(20), size);
  }
});

test('clicking the extension opens the live application in a new tab', () => {
  let listener;
  let openedUrl;
  const chrome = {
    action: { onClicked: { addListener: callback => { listener = callback; } } },
    tabs: { create: options => { openedUrl = options.url; return Promise.resolve(); } },
  };
  const worker = fs.readFileSync(path.join(extension, manifest.background.service_worker), 'utf8');
  vm.runInNewContext(worker, { chrome, console });
  assert.equal(typeof listener, 'function');
  listener();
  assert.equal(openedUrl, 'https://09e-cuti-disnav.vercel.app/');
});
