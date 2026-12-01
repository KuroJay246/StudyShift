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

  assert.match(html, /assets\/studyshift-favicon\.svg\?v=20261201-logo3/);
  assert.match(html, /assets\/studyshift-symbol\.png/);
  assert.match(html, /assets\/studyshift-wordmark\.svg/);
  assert.match(html, /studyshift-favicon\.svg\?v=20261201-logo3" type="image\/svg\+xml" sizes="any"/);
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
  assert.match(css, /\.brand-symbol-frame[^}]*overflow: hidden;/);
  assert.match(css, /\.brand-symbol-frame[^}]*--mark-image-size: 70px;[^}]*--mark-left: -16px;[^}]*--mark-top: -14px;/);
  assert.match(css, /\.brand-symbol[^}]*width: var\(--mark-image-size\);[^}]*height: var\(--mark-image-size\);/);
});

test('website brand artwork is an exact copy of canonical app artwork', () => {
  for (const name of ['studyshift-symbol.png', 'studyshift-symbol.svg']) {
    const websiteAsset = fs.readFileSync(path.join(__dirname, '..', 'assets', name));
    const canonicalAsset = fs.readFileSync(path.join(__dirname, '..', '..', 'app', 'assets', 'branding', name));
    assert.deepEqual(crypto.createHash('sha256').update(websiteAsset).digest(), crypto.createHash('sha256').update(canonicalAsset).digest(), name);
  }
});

test('favicon uses the exact canonical mark with a compact view box', () => {
  const canonical = fs.readFileSync(path.join(__dirname, '..', '..', 'app', 'assets', 'branding', 'studyshift-symbol.svg'), 'utf8');
  const favicon = fs.readFileSync(path.join(__dirname, '..', 'assets', 'studyshift-favicon.svg'), 'utf8');
  assert.equal(favicon, canonical.replace('viewBox="0 0 108 108"', 'viewBox="14 14 80 80"'));
});
