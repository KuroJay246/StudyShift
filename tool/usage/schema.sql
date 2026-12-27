CREATE TABLE IF NOT EXISTS monthly_usage (
  month TEXT PRIMARY KEY NOT NULL,
  active_installations INTEGER NOT NULL DEFAULT 0,
  download_clicks INTEGER NOT NULL DEFAULT 0
) WITHOUT ROWID;

CREATE TABLE IF NOT EXISTS monthly_tokens (
  month TEXT NOT NULL,
  token TEXT NOT NULL,
  PRIMARY KEY (month, token)
) WITHOUT ROWID;

-- A duplicate insert does not fire the trigger. SQLite commits both writes together.
CREATE TRIGGER IF NOT EXISTS count_new_installation
AFTER INSERT ON monthly_tokens
BEGIN
  INSERT INTO monthly_usage (month, active_installations)
  VALUES (NEW.month, 1)
  ON CONFLICT (month) DO UPDATE SET active_installations = active_installations + 1;
END;

CREATE TABLE IF NOT EXISTS build_usage (
  month TEXT NOT NULL,
  build INTEGER NOT NULL,
  installs INTEGER NOT NULL DEFAULT 0,
  updates INTEGER NOT NULL DEFAULT 0,
  PRIMARY KEY (month, build)
) WITHOUT ROWID;

-- Each first open has its own random receipt, independent of monthly activity.
CREATE TABLE IF NOT EXISTS build_receipts (
  month TEXT NOT NULL,
  token TEXT NOT NULL,
  build INTEGER NOT NULL CHECK (build BETWEEN 1 AND 999999),
  kind TEXT NOT NULL CHECK (kind IN ('i', 'u')),
  PRIMARY KEY (month, token)
) WITHOUT ROWID;

CREATE TRIGGER IF NOT EXISTS count_first_open
AFTER INSERT ON build_receipts
BEGIN
  INSERT INTO build_usage (month, build, installs, updates)
  VALUES (NEW.month, NEW.build, NEW.kind = 'i', NEW.kind = 'u')
  ON CONFLICT (month, build) DO UPDATE SET
    installs = installs + excluded.installs,
    updates = updates + excluded.updates;
END;
