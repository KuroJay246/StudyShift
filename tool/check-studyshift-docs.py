"""Check the source contracts in app/README.md without opening a user database."""
import argparse
import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
APP = ROOT / "app"
START = "<!-- source-contracts:start -->"
END = "<!-- source-contracts:end -->"


def read(path):
    return path.read_text(encoding="utf-8")


def number(path, pattern):
    values = re.findall(pattern, read(APP / path))
    if len(values) != 1:
        raise ValueError(f"Review the contract in {path} ({len(values)} matches)")
    return int(values[0])


def validate_design():
    tokens = json.loads(read(ROOT / "docs/design-tokens.json"))["componentsDp"]
    names = {"buttonMinHeight": "buttonHeight", "minTouchTarget": "touchTarget"}
    for token, expected in tokens.items():
        field = names.get(token, token)
        actual = number("lib/presentation/design/studyshift_spacing.dart",
                        rf"static const double {re.escape(field)} = (\d+);")
        if actual != expected:
            raise ValueError(f"Review {token}: design {expected}, Dart {actual}")


def table():
    database = number("lib/data/schedule_database.dart", r"get schemaVersion => (\d+);")
    versions = re.findall(r"static const _(\w+)Version = (\d+);",
                          read(APP / "lib/data/schedule_backup.dart"))
    if not versions:
        raise ValueError("No backup payload versions found")
    backups = ", ".join(f"{name} {value}" for name, value in versions)
    widget = number("lib/platform/widget_snapshot.dart", r"'schemaVersion': (\d+),")
    reader = read(APP / "android/app/src/main/kotlin/app/shiftstudy/mobile/ScheduleWidgetProvider.kt")
    low, high = re.findall(r"isSupportedWidgetSnapshotSchema.*?version in (\d+)\.\.(\d+)", reader)[0]
    if not int(low) <= widget <= int(high):
        raise ValueError("Android cannot read the current Flutter widget schema")
    reminder = "lib/platform/local_reminders.dart"
    cap = number(reminder, r"const maxPending = (\d+);")
    days = number(reminder, r"const horizonDays = (\d+);")
    gradle = "android/app/build.gradle.kts"
    sdk = [number(gradle, rf"\b{key}Sdk = (\d+)\b") for key in ("min", "target", "compile")]
    manifest = json.loads(read(ROOT / "distribution-site/release.json"))
    return f"""| Boundary | Current source | Authority |
| --- | --- | --- |
| Local database | Schema {database} | [Drift migrations](lib/data/schedule_database.dart) |
| Encrypted backup | {backups} | [Payload selection by content](lib/data/schedule_backup.dart) |
| Home widgets | Writer {widget}, Android reads {low} through {high} | [Snapshot](lib/platform/widget_snapshot.dart) |
| Local reminders | Up to {cap} pending, {days}-day horizon | [Planner](lib/platform/local_reminders.dart) |
| Android API | Minimum {sdk[0]}, target {sdk[1]}, compile {sdk[2]} | [Gradle](android/app/build.gradle.kts) |
| Direct feed | Manifest schema {manifest['schemaVersion']} | [Local distribution record](../distribution-site/release.json) |"""


def update(text, generated):
    if text.count(START) != 1 or text.count(END) != 1 or text.index(START) >= text.index(END):
        raise ValueError("Expected one delimited source contracts section")
    return text.partition(START)[0] + START + "\n" + generated + "\n" + END + text.partition(END)[2]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--write", action="store_true", help="Refresh only the README table")
    args = parser.parse_args()
    validate_design()
    path = APP / "README.md"
    current = read(path)
    expected = update(current, table())
    if current != expected:
        if not args.write:
            raise SystemExit("Stale contracts. Review changes and run with --write.")
        path.write_text(expected, encoding="utf-8")
    print("README source contracts, widget compatibility and design dimensions agree.")


if __name__ == "__main__":
    main()
