"""Exercise real host process exits around a disposable Drift transaction."""
import os
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
flutter = root / '.devtools/flutter/bin' / ('flutter.bat' if os.name == 'nt' else 'flutter')
with tempfile.TemporaryDirectory(prefix='ss79-probe-') as temp:
    marker = Path(temp) / 'stage'
    for stage in ('inside', 'committed', 'reopen'):
        result = subprocess.run(
            [str(flutter), 'test', '--no-pub', '-r', 'expanded', 'tool/import_process_probe.dart'],
            cwd=root / 'app', capture_output=True, timeout=120,
            env=dict(os.environ, STUDYSHIFT_IMPORT_PROBE=temp, STUDYSHIFT_IMPORT_STAGE=stage),
        )
        if (not marker.exists() or marker.read_text() != stage or
                (result.returncode == 0) != (stage == 'reopen')):
            print((result.stdout + result.stderr).decode(errors='replace')[-2200:])
            raise SystemExit(f'Failed to verify {stage}')
        print(f'{stage} boundary verified')
