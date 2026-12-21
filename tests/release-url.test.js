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
          fileSize: '',
          minimumAndroid: '',
          compatibilityNotice: '',
          downloadLabel: 'Download unavailable',
          downloadStatus: 'Checking release details',
        }[id] || '',
        setAttribute(name, value) { this.attributes[name] = String(value); },
        removeAttribute(name) { delete this.attributes[name]; },
        closest() { return element('compatibilityNoticeRow'); },
        replaceChildren(...children) { this.children = children; },
      });
    }
    return elements.get(id);
  };
  [
    'releaseState', 'releaseVersion', 'releaseDate', 'detailsVersion',
    'architecture', 'checksum', 'fileSize', 'minimumAndroid', 'compatibilityNotice',
    'downloadLabel', 'downloadStatus', 'releaseNotes', 'downloadLink', 'fileSizeRow',
    'minimumAndroidRow', 'compatibilityNoticeRow',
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
  assert.match(elements.get('downloadStatus').textContent, /No account needed/);
  assert.match(elements.get('downloadStatus').textContent, /Google Drive may ask you to confirm/);
  assert.equal(elements.get('releaseNotes').children.length, 1);
  assert.equal(elements.get('releaseState').attributes['data-state'], undefined);
});

test('renders a validated schema-v2 release without exposing internal build code', async () => {
  const apkUrl = 'https://drive.google.com/uc?export=download&id=synthetic-file-id';
  const fixture = {
    schemaVersion: 2,
    available: true,
    applicationId: 'app.shiftstudy.mobile',
    version: '0.4.2',
    versionCode: 62024,
    signingCertificateSha256: 'b'.repeat(64),
    minimumSdk: 26,
    architectures: ['arm64-v8a', 'armeabi-v7a', 'x86_64'],
    apkUrl,
    apkSha256: 'c'.repeat(64),
    apkSizeBytes: 52_428_800,
    releaseNotes: ['Synthetic v2 release note.'],
    compatibilityNotice: 'Synthetic compatibility notice.',
  };
  const { link, elements } = await loadReleaseUrl(apkUrl, 'https:', fixture);

  assert.equal(link.href, apkUrl);
  assert.equal(link.attributes['aria-disabled'], undefined);
  assert.equal(elements.get('releaseVersion').textContent, 'Version 0.4.2');
  assert.equal(elements.get('detailsVersion').textContent, '0.4.2');
  assert.equal(elements.get('architecture').textContent, 'Universal Android');
  assert.equal(elements.get('fileSize').textContent, '50 MB');
  assert.equal(elements.get('minimumAndroid').textContent, 'Android 8.0 and later');
  assert.equal(elements.get('checksum').textContent, 'C'.repeat(64));
  assert.equal(elements.get('releaseNotes').children[0].textContent, 'Synthetic v2 release note.');
  assert.equal(elements.get('compatibilityNotice').textContent, 'Synthetic compatibility notice.');
  assert.doesNotMatch(elements.get('downloadStatus').textContent, /62024/);
});

test('serves the current 0.4.10 manifest through its direct Drive URL', async () => {
  const manifest = JSON.parse(
    fs.readFileSync(path.join(__dirname, '..', 'release.json'), 'utf8'),
  );
  const { link, elements } = await loadReleaseUrl(
    manifest.apkUrl,
    'https:',
    manifest,
  );

  assert.equal(elements.get('driveFallback').href,
    'https://drive.google.com/file/d/1kQHizzS5oL1V4sj4POducHd3cY6c5Cym/view');
  assert.equal(manifest.version, '0.4.10');
  assert.equal(manifest.versionCode, 62232);
  assert.equal(
    manifest.apkUrl,
    'https://drive.usercontent.google.com/download?id=1kQHizzS5oL1V4sj4POducHd3cY6c5Cym&export=download&confirm=t',
  );
  assert.equal(link.href, manifest.apkUrl);
  assert.equal(link.attributes['aria-disabled'], undefined);
  assert.equal(elements.get('releaseVersion').textContent, 'Version 0.4.10');
});

test('rejects schema-v2 manifests with invalid package identity or artifact metadata', async (t) => {
  const apkUrl = 'https://drive.google.com/uc?export=download&id=synthetic-file-id';
  const fixture = {
    schemaVersion: 2,
    available: true,
    applicationId: 'app.shiftstudy.mobile',
    version: '0.4.2',
    versionCode: 62024,
    signingCertificateSha256: 'b'.repeat(64),
    minimumSdk: 26,
    architectures: ['arm64-v8a'],
    apkUrl,
    apkSha256: 'c'.repeat(64),
    apkSizeBytes: 52_428_800,
    releaseNotes: ['Synthetic v2 release note.'],
  };
  for (const overrides of [
    { applicationId: 'com.example.other' },
    { apkSha256: 'not-a-checksum' },
    { apkSizeBytes: 0 },
    { apkUrl: 'https://evil.example/app.apk' },
    { architectures: ['invented-abi'] },
  ]) {
    await t.test(JSON.stringify(overrides), async () => {
      const { link, elements } = await loadReleaseUrl(apkUrl, 'https:', {
        ...fixture,
        ...overrides,
      });
      assert.equal(link.attributes.href, undefined);
      assert.equal(link.attributes['aria-disabled'], 'true');
      assert.equal(elements.get('releaseVersion').textContent, 'No verified release');
      assert.equal(elements.get('releaseNotes').children.length, 0);
    });
  }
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

  assert.match(html, /assets\/studyshift-approved-favicon-512\.png\?v=20261205-mark2" type="image\/png" sizes="512x512"/);
  assert.match(html, /assets\/studyshift-approved-favicon-48\.png\?v=20261205-mark2" type="image\/png" sizes="48x48"/);
  assert.match(html, /assets\/studyshift-approved-favicon-32\.png\?v=20261205-mark2" type="image\/png" sizes="32x32"/);
  assert.match(html, /studyshift-approved-touch-icon-180\.png\?v=20261205-mark2" sizes="180x180"/);
  assert.match(html, /studyshift-symbol-approved\.png\?v=20261205-mark3" width="1024" height="1024" alt=""/);
  assert.doesNotMatch(html, /studyshift-approved-mark\.png/);
  assert.doesNotMatch(html, /studyshift-symbol\.svg/);
  assert.match(html, /studyshift-wordmark\.svg\?v=20261205-mark2/);
  assert.match(html, /release\.js\?v=20261221-visitor/);
  assert.match(html, /id="downloadLink"/);
  assert.match(html, /id="releaseNotes"/);
  assert.match(html, /id="fileSize"/);
  assert.match(html, /id="minimumAndroid"/);
  assert.match(html, /id="compatibilityNotice"/);
  assert.match(html, /id="install"/);
  assert.match(html, /Not available yet/);
  assert.doesNotMatch(html, /Build\s*\d+/i);
  assert.doesNotMatch(html, /class="desktop-nav"|class="mobile-nav"/);
  assert.match(css, /@media \(max-width: 820px\)/);
  assert.match(css, /@media \(max-width: 520px\)/);
  assert.match(css, /html\[data-theme="dark"\]/);
  assert.match(css, /\.brand-logo[^}]*max-width: 100%;[^}]*height: auto;[^}]*aspect-ratio: 290 \/ 90;[^}]*object-fit: contain;/);
  assert.match(css, /\.brand-symbol-frame[^}]*width: 42px;[^}]*height: 42px;[^}]*overflow: hidden;[^}]*border-radius: 10px;[^}]*background: #0B1F5B;/);
  assert.match(css, /\.brand-symbol[^}]*width: 100%;[^}]*height: 100%;[^}]*object-fit: contain;/);
  assert.doesNotMatch(css, /\.brand-symbol[^}]*transform:\s*scale\(/);
});

test('site logo uses the owner-approved mark and favicon files have the declared sizes', () => {
  const approved = fs.readFileSync(path.join(__dirname, '..', 'assets', 'studyshift-symbol-approved.png'));
  assert.equal(approved.toString('ascii', 1, 4), 'PNG');
  assert.equal(approved.readUInt32BE(16), 1024);
  assert.equal(approved.readUInt32BE(20), 1024);
  for (const [name, expectedSize] of [
    ['studyshift-approved-favicon-32.png', 32],
    ['studyshift-approved-favicon-48.png', 48],
    ['studyshift-approved-touch-icon-180.png', 180],
    ['studyshift-approved-favicon-512.png', 512],
  ]) {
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

  assert.match(wordmark, /viewBox="0 0 290 90"/);
  assert.match(wordmark, /<tspan fill="#0B1F5B">Study<\/tspan><tspan fill="#0D5BFF">Shift<\/tspan>/);
  assert.match(html, /studyshift-wordmark\.svg\?v=20261205-mark2" width="290" height="90"/);
  assert.equal((html.match(/studyshift-wordmark\.svg\?v=20261205-mark2/g) || []).length, 2);
  assert.match(css, /\.brand-logo[^}]*height: auto;[^}]*object-fit: contain;/);
});
