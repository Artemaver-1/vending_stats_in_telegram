#!/bin/sh
# Run on the VPS, from a fresh clone. Never echo credentials or source the dotenv file.
set -eu
old=${1:-/opt/silomery-preview}
cd "$(dirname "$0")/../.."
umask 077
python3 - "$old" <<'PY'
import os
import re
import shutil
import sys
from pathlib import Path

old = Path(sys.argv[1])
source = old / ".env.preview"
ca = old / "supabase-ca.crt"
target = Path(".env.vps")
if target.exists():
    sys.exit(".env.vps already exists; not overwriting it")
if not source.is_file() or not ca.is_file():
    sys.exit("Missing source settings or Supabase CA certificate")
values = {}
for line in source.read_text().splitlines():
    match = re.fullmatch(r"([A-Z_]+)=(.*)", line)
    if match:
        values[match[1]] = match[2]
required = ("BOT_TOKEN", "DATABASE_URL", "ADMIN_IDS")
missing = [key for key in required if not values.get(key)]
if missing:
    sys.exit("Missing settings: " + ", ".join(missing))
if not re.fullmatch(r"\d+:[A-Za-z0-9_-]+", values["BOT_TOKEN"]):
    sys.exit("Invalid BOT_TOKEN format; check the source file privately")
if not re.fullmatch(r"\d+(?:\s*,\s*\d+)*", values["ADMIN_IDS"]):
    sys.exit("Invalid ADMIN_IDS format")
if not values["DATABASE_URL"].startswith(("postgresql://", "postgresql+asyncpg://", "postgres://")):
    sys.exit("DATABASE_URL must reference the existing Postgres database")
settings = {key: values[key] for key in required}
for key in ("SMARTVEND_API_KEY", "SMARTVEND_BASE_URL", "TIMEZONE", "LOG_LEVEL"):
    if values.get(key):
        settings[key] = values[key]
settings.update(
    DATABASE_CA_FILE="/srv/supabase-ca.crt",
    WEBAPP_URL="https://app.xn--e1afjejob0g.xn--p1ai:8443",
)
# The certificate is public trust material; the container runs as an unprivileged user.
if not Path("supabase-ca.crt").exists():
    shutil.copyfile(ca, "supabase-ca.crt")
    os.chmod("supabase-ca.crt", 0o644)
with target.open("x") as f:
    for key, value in settings.items():
        f.write(f"{key}={value}\n")
print("VPS settings prepared; credentials were not printed.")
PY
