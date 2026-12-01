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

  function showUnavailable(message) {
    text('releaseState', 'Unavailable');
    text('releaseVersion', 'No verified release');
    text('releaseDate', 'Release details are unavailable.');
    text('detailsVersion', '');
    text('architecture', '');
    text('checksum', '');
    text('downloadLabel', 'Download unavailable');
    text('downloadStatus', message);

    const link = document.getElementById('downloadLink');
    link?.removeAttribute('href');
    link?.setAttribute('aria-disabled', 'true');
    document.getElementById('releaseState')?.setAttribute('data-state', 'unavailable');

    document.getElementById('releaseNotes')?.replaceChildren();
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

  function isVerifiedRelease(release) {
    const releaseDate = typeof release?.releaseDate === 'string'
      ? new Date(`${release.releaseDate}T12:00:00Z`)
      : null;
    const hasValidDate = releaseDate &&
      Number.isFinite(releaseDate.getTime()) &&
      releaseDate.toISOString().slice(0, 10) === release.releaseDate;

    return release &&
      release.available === true &&
      typeof release.version === 'string' && /^\d+\.\d+\.\d+$/.test(release.version) &&
      hasValidDate &&
      ['universal', 'arm64-v8a'].includes(release.architecture) &&
      typeof release.sha256 === 'string' && /^[A-Fa-f0-9]{64}$/.test(release.sha256) &&
      Array.isArray(release.notes) &&
      isAllowedDriveUrl(release.apk);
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
      const release = await response.json();
      if (!isVerifiedRelease(release)) {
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
        : 'Universal Android';
      text('architecture', architecture);
      text('releaseDate', `Released ${date}`);

      const link = document.getElementById('downloadLink');
      if (link) {
        link.href = release.apk;
        link.removeAttribute('aria-disabled');
      }
      text('downloadLabel', 'Download Android APK');
      text(
        'downloadStatus',
        'Private Android release. Drive may show a safety warning before download.',
      );

      text('checksum', release.sha256.toUpperCase());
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
