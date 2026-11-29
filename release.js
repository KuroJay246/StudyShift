(() => {
  const root = document.documentElement;
  const toggle = document.getElementById('themeToggle');
  const themeLabel = document.getElementById('themeLabel');
  const themeColor = document.querySelector('meta[name="theme-color"]');
  const mobileMenu = document.querySelector('.mobile-nav');
  const mobileMenuSummary = mobileMenu?.querySelector('summary');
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

  mobileMenu?.addEventListener('toggle', () => {
    mobileMenuSummary?.setAttribute(
      'aria-label',
      mobileMenu.open ? 'Close navigation menu' : 'Open navigation menu',
    );
  });

  const text = (id, value) => {
    const element = document.getElementById(id);
    if (element && value != null) element.textContent = String(value);
  };

  async function loadRelease() {
    if (window.location.protocol === 'file:') return;

    try {
      const response = await fetch('release.json', { cache: 'no-store' });
      if (!response.ok) return;
      const release = await response.json();
      if (!release || release.available !== true) {
        text('releaseState', 'No current download');
        text('downloadLabel', 'Download unavailable');
        text('downloadStatus', 'A signed Android package is not available right now.');
        const link = document.getElementById('downloadLink');
        link?.removeAttribute('href');
        link?.setAttribute('aria-disabled', 'true');
        return;
      }

      text('releaseState', release.status || 'Android release');
      text('releaseVersion', `StudyShift ${release.version || ''}`.trim());
      text('buildNumber', release.build ? `Build ${release.build}` : '');

      const date = release.releaseDate
        ? new Date(`${release.releaseDate}T12:00:00Z`).toLocaleDateString(
            undefined,
            { year: 'numeric', month: 'long', day: 'numeric', timeZone: 'UTC' },
          )
        : '';
      const architecture = release.architecture === 'arm64-v8a'
        ? 'ARM64'
        : release.architecture === 'universal'
          ? 'Universal Android'
          : '';
      text(
        'releaseDate',
        [date && `Released ${date}`, architecture].filter(Boolean).join(' · '),
      );

      const link = document.getElementById('downloadLink');
      if (link && typeof release.apk === 'string' && /^https:\/\//i.test(release.apk)) {
        link.href = release.apk;
        link.removeAttribute('aria-disabled');
      } else if (link) {
        link.removeAttribute('href');
        link.setAttribute('aria-disabled', 'true');
      }

      text('checksum', release.sha256 || '');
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
      // Keep the readable, verified fallback already present in the HTML.
    }
  }

  void loadRelease();
})();
