const assert = require('node:assert/strict');
const crypto = require('node:crypto');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const vm = require('node:vm');

const script = fs.readFileSync(path.join(__dirname, '..', 'release.js'), 'utf8');

async function loadReleaseUrl(apk, protocol = 'https:', releaseOverrides = {}) {
  const elements = new Map();
  const element = (id) => {
    if (!elements.has(id)) {
      elements.set(id, {
        attributes: id === 'downloadLink' ? { 'aria-disabled': 'true' } : {},
        textContent: {
          releaseState: 'Checking current release',
          releaseVersion: 'Checking current release',
          releaseDate: 'Release details load from the website',
          detailsVersion: '',
          architecture: '',
          checksum: '',
          downloadLabel: 'Download unavailable',
          downloadStatus: 'Checking release details',
        }[id] || '',
        setAttribute(name, value) { this.attributes[name] = String(value); },
        removeAttribute(name) { delete this.attributes[name]; },
        replaceChildren(...children) { this.children = children; },
      });
    }
    return elements.get(id);
  };
  [
    'releaseState', 'releaseVersion', 'releaseDate', 'detailsVersion',
    'architecture', 'checksum', 'downloadLabel', 'downloadStatus', 'releaseNotes',
    'downloadLink',
  ].forEach(element);

  const context = {
    URL,
    document: {
      documentElement: { dataset: {}, style: {} },
      querySelector: () => ({ setAttribute() {} }),
      getElementById: (id) => id === 'themeToggle' ? null : element(id),
      createElement: () => ({ textContent: '' }),
    },
    window: {
      location: { protocol },
      localStorage: { getItem: () => null, setItem() {} },
    },
    fetch: async () => ({ ok: true, json: async () => ({
      available: true,
      status: 'Current release',
      version: '0.2.9',
      releaseDate: '2026-11-30',
      architecture: 'arm64-v8a',
      apk,
      sha256: 'a'.repeat(64),
      notes: ['Improved roster review.'],
      ...releaseOverrides,
    }) }),
  };

  vm.runInNewContext(script, context);
  await new Promise((resolve) => setImmediate(resolve));
  return { elements, link: element('downloadLink') };
}

test('accepts this project’s canonical Google Drive file link', async () => {
  const url = 'https://drive.google.com/file/d/Abc_123-Z/view?usp=drivesdk';
  const { link, elements } = await loadReleaseUrl(url);

  assert.equal(link.href, url);
  assert.equal(link.attributes['aria-disabled'], undefined);
  assert.equal(elements.get('releaseVersion').textContent, 'Version 0.2.9');
  assert.equal(elements.get('detailsVersion').textContent, '0.2.9');
  assert.equal(elements.get('architecture').textContent, 'ARM64 only');
  assert.match(elements.get('downloadStatus').textContent, /Private Android release/);
  assert.match(elements.get('downloadStatus').textContent, /Drive may show a safety warning before download/);
  assert.equal(elements.get('releaseNotes').children.length, 1);
  assert.equal(elements.get('releaseState').attributes['data-state'], undefined);
});

test('rejects non-Drive hosts and lookalike hosts', async (t) => {
  for (const url of [
    'https://example.com/file/d/Abc/view',
    'https://drive.google.com.evil.test/file/d/Abc/view',
    'https://drive.usercontent.google.com/file/d/Abc/view',
  ]) {
    await t.test(url, async () => {
      const { link, elements } = await loadReleaseUrl(url);
      assert.equal(link.attributes.href, undefined);
      assert.equal(link.attributes['aria-disabled'], 'true');
      assert.equal(elements.get('releaseVersion').textContent, 'No verified release');
      assert.equal(elements.get('releaseNotes').children.length, 0);
      assert.equal(elements.get('releaseState').attributes['data-state'], 'unavailable');
    });
  }
});

test('rejects insecure, credentialed, and non-file-view Drive URLs', async (t) => {
  for (const url of [
    'http://drive.google.com/file/d/Abc/view',
    'https://user:pass@drive.google.com/file/d/Abc/view',
    'https://drive.google.com/open?id=Abc',
    'https://drive.google.com/uc?id=Abc&export=download',
  ]) {
    await t.test(url, async () => {
      const { link, elements } = await loadReleaseUrl(url);
      assert.equal(link.attributes.href, undefined);
      assert.equal(link.attributes['aria-disabled'], 'true');
      assert.equal(elements.get('releaseVersion').textContent, 'No verified release');
      assert.equal(elements.get('checksum').textContent, '');
    });
  }
});

test('does not show a stale release when opened directly as a local file', async () => {
  const { link, elements } = await loadReleaseUrl(
    'https://drive.google.com/file/d/Abc_123-Z/view',
    'file:',
  );

  assert.equal(link.attributes.href, undefined);
  assert.equal(link.attributes['aria-disabled'], 'true');
  assert.equal(elements.get('releaseVersion').textContent, 'No verified release');
  assert.match(elements.get('downloadStatus').textContent, /Open the hosted page/);
});

test('does not expose metadata for a malformed manifest release date', async () => {
  const { link, elements } = await loadReleaseUrl(
    'https://drive.google.com/file/d/Abc_123-Z/view',
    'https:',
    { releaseDate: '2026-02-30' },
  );

  assert.equal(link.attributes.href, undefined);
  assert.equal(elements.get('releaseVersion').textContent, 'No verified release');
  assert.equal(elements.get('releaseState').attributes['data-state'], 'unavailable');
});

test('the page has no hard-coded version, build code, file checksum or APK link', () => {
  const html = fs.readFileSync(path.join(__dirname, '..', 'index.html'), 'utf8');

  assert.doesNotMatch(html, /Build\s*\d+/i);
  assert.doesNotMatch(html, /Version\s+\d+\.\d+\.\d+/i);
  assert.doesNotMatch(html, /[A-F0-9]{64}/i);
  assert.doesNotMatch(html, /https:\/\/drive\.google\.com\/file\/d\//i);
});

test('the download page keeps release information concise and manifest-driven', () => {
  const html = fs.readFileSync(path.join(__dirname, '..', 'index.html'), 'utf8');
  const css = fs.readFileSync(path.join(__dirname, '..', 'styles.css'), 'utf8');

  assert.match(html, /assets\/studyshift-symbol\.svg\?v=20261203-brand3" type="image\/svg\+xml" sizes="any"/);
  assert.match(html, /assets\/studyshift-favicon-32\.png\?v=20261203-brand3" type="image\/png" sizes="32x32"/);
  assert.match(html, /studyshift-touch-icon-180\.png\?v=20261203-brand3" sizes="180x180"/);
  assert.match(html, /assets\/studyshift-favicon\.svg\?v=20261203-brand3" width="80" height="80" alt=""/);
  assert.match(html, /assets\/studyshift-wordmark\.svg\?v=20261203-brand3/);
  assert.match(html, /release\.js\?v=20261203-brand3/);
  assert.match(html, /id="downloadLink"/);
  assert.match(html, /id="releaseNotes"/);
  assert.match(html, /id="install"/);
  assert.match(html, /Not available yet/);
  assert.doesNotMatch(html, /Build\s*\d+/i);
  assert.doesNotMatch(html, /class="desktop-nav"|class="mobile-nav"/);
  assert.match(css, /@media \(max-width: 820px\)/);
  assert.match(css, /@media \(max-width: 520px\)/);
  assert.match(css, /html\[data-theme="dark"\]/);
  assert.match(css, /\.brand-logo[^}]*height: auto;[^}]*aspect-ratio: auto;[^}]*object-fit: contain;/);
  assert.match(css, /\.brand-symbol-frame[^}]*width: 42px;[^}]*height: 42px;/);
  assert.match(css, /\.brand-symbol[^}]*width: 100%;[^}]*height: 100%;[^}]*object-fit: contain;/);
  assert.doesNotMatch(css, /\.brand-symbol-frame[^}]*overflow: hidden;/);
});

test('website brand artwork is an exact copy of canonical app artwork', () => {
  for (const name of ['studyshift-symbol.png', 'studyshift-symbol.svg']) {
    const websiteAsset = fs.readFileSync(path.join(__dirname, '..', 'assets', name));
    const canonicalAsset = fs.readFileSync(path.join(__dirname, '..', '..', 'app', 'assets', 'branding', name));
    assert.deepEqual(crypto.createHash('sha256').update(websiteAsset).digest(), crypto.createHash('sha256').update(canonicalAsset).digest(), name);
  }
});

test('favicon uses the exact square app icon artwork', () => {
  const canonical = fs.readFileSync(path.join(__dirname, '..', '..', 'app', 'assets', 'branding', 'studyshift-icon-512.png'));
  const favicon = fs.readFileSync(path.join(__dirname, '..', 'assets', 'studyshift-icon-512.png'));
  assert.deepEqual(favicon, canonical);
});

test('small browser and touch icons use correctly sized canonical artwork', () => {
  for (const [name, expectedSize] of [['studyshift-favicon-32.png', 32], ['studyshift-touch-icon-180.png', 180]]) {
    const icon = fs.readFileSync(path.join(__dirname, '..', 'assets', name));
    assert.equal(icon.toString('ascii', 1, 4), 'PNG', name);
    assert.equal(icon.readUInt32BE(16), expectedSize, `${name} width`);
    assert.equal(icon.readUInt32BE(20), expectedSize, `${name} height`);
  }
});

test('wordmark uses a content-sized viewBox and remains proportionally scaled', () => {
  const html = fs.readFileSync(path.join(__dirname, '..', 'index.html'), 'utf8');
  const wordmark = fs.readFileSync(path.join(__dirname, '..', 'assets', 'studyshift-wordmark.svg'), 'utf8');
  const css = fs.readFileSync(path.join(__dirname, '..', 'styles.css'), 'utf8');

  assert.match(wordmark, /viewBox="0 0 290 58"/);
  assert.match(wordmark, /<tspan fill="#0B1F5B">Study<\/tspan><tspan fill="#0D5BFF">Shift<\/tspan>/);
  assert.equal((html.match(/studyshift-wordmark\.svg\?v=20261203-brand3/g) || []).length, 2);
  assert.match(css, /\.brand-logo[^}]*height: auto;[^}]*object-fit: contain;/);
});
