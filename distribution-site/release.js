(() => {
  const root = document.documentElement;
  const toggle = document.getElementById('themeToggle');
  const themeLabel = document.getElementById('themeLabel');
  const themeColor = document.querySelector('meta[name="theme-color"]');
  const storageKey = 'studyshift-download-theme';

  function setTheme(theme) {
    const dark = theme === 'dark';
    root.dataset.theme = dark ? 'dark' : 'light';
    root.style.colorScheme = dark ? 'dark' : 'light';
    themeColor?.setAttribute('content', dark ? '#000000' : '#FFFFFF');
    if (toggle) {
      toggle.setAttribute('aria-pressed', String(dark));
      toggle.setAttribute(
        'aria-label',
        dark ? 'Switch to light mode' : 'Switch to dark mode',
      );
    }
    if (themeLabel) themeLabel.textContent = dark ? 'Light mode' : 'Dark mode';
  }

  let savedTheme;
  try {
    savedTheme = window.localStorage.getItem(storageKey);
  } catch (_) {
    savedTheme = null;
  }
  setTheme(savedTheme === 'dark' ? 'dark' : 'light');

  toggle?.addEventListener('click', () => {
    const nextTheme = root.dataset.theme === 'dark' ? 'light' : 'dark';
    setTheme(nextTheme);
    try {
      window.localStorage.setItem(storageKey, nextTheme);
    } catch (_) {
      // The toggle still works for this visit if storage is unavailable.
    }
  });

  const text = (id, value) => {
    const element = document.getElementById(id);
    if (element && value != null) element.textContent = String(value);
  };

  const fallback = document.getElementById('driveFallback');
  const retry = document.getElementById('retryRelease');
  const pageUrl = 'https://kurojay246.github.io/StudyShift/';
  // Disabled unless the published page explicitly configures a counter.
  const usage = root.dataset.usageOrigin;
  if (usage && /^https:\/\/studyshift-usage\.[a-z0-9-]+\.workers\.dev$/.test(usage) &&
      window.location.origin === new URL(pageUrl).origin &&
      !window.navigator?.globalPrivacyControl && window.navigator?.doNotTrack !== '1') {
    for (const button of [document.getElementById('downloadLink'), fallback]) {
      button?.addEventListener('click', () => {
        if (!button.hasAttribute('href')) return;
        void fetch(usage + '/download', {
          method: 'POST', credentials: 'omit', referrerPolicy: 'no-referrer',
          redirect: 'error', keepalive: true,
        }).catch(() => {});
      });
    }
    document.getElementById('usageNotice')?.removeAttribute('hidden');
  }
  const share = document.getElementById('sharePage');
  const address = document.getElementById('pageAddress');

  function manualCopy() {
    address.value = pageUrl;
    address.hidden = false;
    address.focus();
    address.select();
    text('shareStatus', 'Select and copy this link to share StudyShift.');
  }

  if (typeof window.navigator?.share === 'function') {
    share.hidden = false;
    share.addEventListener('click', async () => {
      try {
        await window.navigator.share({ title: 'StudyShift', url: pageUrl });
      } catch (error) {
        if (error.name !== 'AbortError') manualCopy();
      }
    });
  }
  document.getElementById('copyPage')?.addEventListener?.('click', async () => {
    try {
      await window.navigator.clipboard.writeText(pageUrl);
      address.hidden = true;
      text('shareStatus', 'Page link copied.');
    } catch (_) {
      manualCopy();
    }
  });
  retry?.addEventListener?.('click', () => {
    retry.hidden = true;
    text('downloadStatus', 'Checking the Android download…');
    void loadRelease();
  });

  function showUnavailable(message) {
    fallback?.setAttribute('hidden', '');
    fallback?.removeAttribute('href');
    retry?.removeAttribute('hidden');
    text('releaseState', 'Unavailable');
    text('releaseVersion', 'No verified release');
    text('releaseDate', 'Release details are unavailable.');
    text('detailsVersion', '');
    text('architecture', '');
    text('fileSize', '');
    text('minimumAndroid', '');
    text('checksum', '');
    text('downloadLabel', 'Download unavailable');
    text('downloadStatus', message);

    const link = document.getElementById('downloadLink');
    link?.removeAttribute('href');
    link?.setAttribute('aria-disabled', 'true');
    document.getElementById('releaseState')?.setAttribute('data-state', 'unavailable');

    document.getElementById('releaseNotes')?.replaceChildren();
    document.getElementById('fileSizeRow')?.setAttribute('hidden', '');
    document.getElementById('minimumAndroidRow')?.setAttribute('hidden', '');
    text('compatibilityNotice', '');
    document.getElementById('compatibilityNotice')?.closest('.compatibility-notice')?.setAttribute('hidden', '');
  }

  function isAllowedDriveUrl(value) {
    if (typeof value !== 'string') return false;
    try {
      const url = new URL(value);
      return url.protocol === 'https:' &&
        url.hostname === 'drive.google.com' &&
        (url.port === '' || url.port === '443') &&
        url.username === '' &&
        url.password === '' &&
        /^\/file\/d\/[A-Za-z0-9_-]+\/view\/?$/.test(url.pathname);
    } catch (_) {
      return false;
    }
  }

  function isAllowedArtifactUrl(value) {
    if (typeof value !== 'string') return false;
    try {
      const url = new URL(value);
      const baseIsSafe = url.protocol === 'https:' &&
        (url.port === '' || url.port === '443') &&
        url.username === '' && url.password === '';
      if (!baseIsSafe) return false;

      if (url.hostname === 'drive.google.com' && url.pathname === '/uc') {
        return url.searchParams.get('export') === 'download' &&
          /^[A-Za-z0-9_-]+$/.test(url.searchParams.get('id') || '');
      }
      if (url.hostname === 'drive.usercontent.google.com' && url.pathname === '/download') {
        return url.searchParams.get('export') === 'download' &&
          /^[A-Za-z0-9_-]+$/.test(url.searchParams.get('id') || '');
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  function isValidReleaseDate(value) {
    const releaseDate = typeof value === 'string'
      ? new Date(`${value}T12:00:00Z`)
      : null;
    return releaseDate &&
      Number.isFinite(releaseDate.getTime()) &&
      releaseDate.toISOString().slice(0, 10) === value;
  }

  function normalizeRelease(release) {
    if (release?.schemaVersion === 2) {
      const supportedArchitectures = ['arm64-v8a', 'armeabi-v7a', 'x86_64'];
      const validDate = release.releaseDate == null || isValidReleaseDate(release.releaseDate);
      if (release.available !== true ||
          release.applicationId !== 'app.shiftstudy.mobile' ||
          typeof release.version !== 'string' || !/^\d+\.\d+\.\d+$/.test(release.version) ||
          !Number.isSafeInteger(release.versionCode) || release.versionCode <= 0 ||
          typeof release.signingCertificateSha256 !== 'string' || !/^[A-Fa-f0-9]{64}$/.test(release.signingCertificateSha256) ||
          !Number.isSafeInteger(release.minimumSdk) || release.minimumSdk <= 0 ||
          !Array.isArray(release.architectures) || release.architectures.length === 0 ||
          release.architectures.some((abi) => !supportedArchitectures.includes(abi)) ||
          !isAllowedArtifactUrl(release.apkUrl) ||
          typeof release.apkSha256 !== 'string' || !/^[A-Fa-f0-9]{64}$/.test(release.apkSha256) ||
          !Number.isSafeInteger(release.apkSizeBytes) || release.apkSizeBytes <= 0 || release.apkSizeBytes > 200 * 1024 * 1024 ||
          !Array.isArray(release.releaseNotes) || release.releaseNotes.length === 0 ||
          release.releaseNotes.some((note) => typeof note !== 'string' || !note.trim()) ||
          (release.compatibilityNotice != null && typeof release.compatibilityNotice !== 'string') ||
          (release.status != null && typeof release.status !== 'string') || !validDate) {
        return null;
      }

      return {
        status: release.status,
        version: release.version,
        releaseDate: release.releaseDate,
        architecture: release.architectures.length === supportedArchitectures.length
          ? 'universal'
          : release.architectures.length === 1 ? release.architectures[0] : 'multi-architecture',
        apk: release.apkUrl,
        sha256: release.apkSha256,
        notes: release.releaseNotes,
        fileSizeBytes: release.apkSizeBytes,
        minimumSdk: release.minimumSdk,
        compatibilityNotice: release.compatibilityNotice || '',
      };
    }

    const releaseDate = typeof release?.releaseDate === 'string'
      ? new Date(`${release.releaseDate}T12:00:00Z`)
      : null;
    const hasValidDate = releaseDate && Number.isFinite(releaseDate.getTime()) &&
      releaseDate.toISOString().slice(0, 10) === release.releaseDate;

    if (!(release &&
      release.available === true &&
      typeof release.version === 'string' && /^\d+\.\d+\.\d+$/.test(release.version) &&
      hasValidDate &&
      ['universal', 'arm64-v8a'].includes(release.architecture) &&
      typeof release.sha256 === 'string' && /^[A-Fa-f0-9]{64}$/.test(release.sha256) &&
      Array.isArray(release.notes) &&
      isAllowedDriveUrl(release.apk))) return null;

    return { ...release, fileSizeBytes: null, minimumSdk: null, compatibilityNotice: '' };
  }

  async function loadRelease() {
    if (window.location.protocol === 'file:') {
      showUnavailable('Open the hosted page to check the current release.');
      return;
    }

    try {
      const response = await fetch('release.json', { cache: 'no-store' });
      if (!response.ok) {
        showUnavailable('Current release information could not be loaded.');
        return;
      }
      const release = normalizeRelease(await response.json());
      if (!release) {
        showUnavailable('A verified Android release is not available right now.');
        return;
      }

      const releaseStatus = release.status === 'Current release'
        ? 'Current'
        : (release.status || 'Android release');
      text('releaseState', releaseStatus);
      document.getElementById('releaseState')?.removeAttribute('data-state');
      text('releaseVersion', `Version ${release.version}`);
      text('detailsVersion', release.version);

      const date = new Date(`${release.releaseDate}T12:00:00Z`).toLocaleDateString(
        undefined,
        { year: 'numeric', month: 'long', day: 'numeric', timeZone: 'UTC' },
      );
      const architecture = release.architecture === 'arm64-v8a'
        ? 'ARM64 only'
        : release.architecture === 'universal'
          ? 'Universal Android'
          : release.architecture === 'multi-architecture'
            ? 'Multiple Android architectures'
            : 'Android APK';
      text('architecture', architecture);
      text('releaseDate', release.releaseDate ? `Released ${date}` : 'Latest Android release');
      const sizeInMb = release.fileSizeBytes == null ? null : release.fileSizeBytes / (1024 * 1024);
      text('fileSize', sizeInMb == null ? '' : `${Number.isInteger(sizeInMb) ? sizeInMb : sizeInMb.toFixed(1)} MB`);
      text('minimumAndroid', release.minimumSdk == null ? '' : release.minimumSdk === 26
        ? 'Android 8.0 and later'
        : `Android API ${release.minimumSdk} and later`);
      const fileSizeRow = document.getElementById('fileSizeRow');
      const minimumAndroidRow = document.getElementById('minimumAndroidRow');
      if (fileSizeRow) {
        if (release.fileSizeBytes == null) fileSizeRow.setAttribute('hidden', '');
        else fileSizeRow.removeAttribute('hidden');
      }
      if (minimumAndroidRow) {
        if (release.minimumSdk == null) minimumAndroidRow.setAttribute('hidden', '');
        else minimumAndroidRow.removeAttribute('hidden');
      }

      const link = document.getElementById('downloadLink');
      if (link) {
        link.href = release.apk;
        link.removeAttribute('aria-disabled');
      }
      const fileId = new URL(release.apk).searchParams.get('id');
      if (fallback && fileId && isAllowedArtifactUrl(release.apk)) {
        fallback.href = 'https://drive.google.com/file/d/' + fileId + '/view';
        fallback.removeAttribute('hidden');
      }
      text('downloadLabel', 'Download Android APK');
      text(
        'downloadStatus',
        'No account needed. Google Drive may ask you to confirm the download.',
      );

      text('checksum', release.sha256.toUpperCase());
      text('compatibilityNotice', release.compatibilityNotice);
      const notice = document.getElementById('compatibilityNotice')?.closest('.compatibility-notice');
      if (notice) {
        if (release.compatibilityNotice) notice.removeAttribute('hidden');
        else notice.setAttribute('hidden', '');
      }
      const notes = document.getElementById('releaseNotes');
      if (notes && Array.isArray(release.notes)) {
        notes.replaceChildren(
          ...release.notes
            .filter((note) => typeof note === 'string' && note.trim())
            .map((note) => {
              const item = document.createElement('li');
              item.textContent = note;
              return item;
            }),
        );
      }
    } catch (_) {
      showUnavailable('Current release information could not be loaded.');
    }
  }

  void loadRelease();
})();
