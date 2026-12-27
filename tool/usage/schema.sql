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
