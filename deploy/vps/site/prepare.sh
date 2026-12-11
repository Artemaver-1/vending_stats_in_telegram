#!/usr/bin/env bash
# Install the exported public website, without touching the live domain, VPN or email.
set -Eeuo pipefail
cd "$(dirname "$0")/../../.."
archive=${1:?Usage: prepare.sh /path/to/silomery-rf-project.zip}
[[ $EUID == 0 ]] || { echo "Run as root on the VPS"; exit 1; }
[[ -f $archive ]] || { echo "Archive not found"; exit 1; }

python3 - "$archive" <<'PY'
import hashlib
import os
import shutil
import sys
import tempfile
import zipfile
from pathlib import Path

source = Path(sys.argv[1])
target = Path('/opt/silomery-site')
digest = hashlib.sha256(source.read_bytes()).hexdigest()
if target.exists():
    if (target / 'archive.sha256').is_file() and (target / 'archive.sha256').read_text().strip() == digest:
        print('Website already unpacked from this archive.')
        sys.exit(0)
    sys.exit('Existing website directory differs; refusing to overwrite.')

allowed = {'index.html', 'dogovor-arendy.html', 'politika-konfidencialnosti.html',
    'politika-obrabotki-dannyh.html', 'otchety.html', 'yandex_86007e9693859266.html',
    'api-proxy.php', 'widget-data.php', 'smartvend-key.php',
    'silomer-main.png', 'logo.png', 'pushkina_case.jpg', 'pushkina_case.png', 'dinamo_case.jpg'}
stage = Path(tempfile.mkdtemp(prefix='.silomery-site-', dir='/opt'))
try:
    public = stage / 'public'
    private = stage / 'private'
    public.mkdir(mode=0o755)
    private.mkdir(mode=0o700)
    with zipfile.ZipFile(source) as archive:
        names = archive.namelist()
        if len(names) != len(allowed) or set(names) != allowed:
            raise ValueError('Unexpected archive entries; check the exact website archive.')
        if sum(i.file_size for i in archive.infolist()) > 100_000_000:
            raise ValueError('Archive is unexpectedly large.')
        for name in names:
            folder = private if name == 'smartvend-key.php' else public
            (folder / name).write_bytes(archive.read(name))
    secret = private / 'smartvend-key.php'
    os.chown(secret, 33, 33) # www-data in the PHP image
    secret.chmod(0o400)
    widget = public / 'widget-data.php'
    text = widget.read_text()
    old = "__DIR__ . '/smartvend-key.php'"
    if text.count(old) != 1:
        raise ValueError('Unexpected SmartVend credential path.')
    widget.write_text(text.replace(old, "'/run/secrets/smartvend-key.php'"))
    for item in public.iterdir():
        item.chmod(0o644)
    stage.chmod(0o755)
    (stage / 'archive.sha256').write_text(digest + '\n')
    stage.rename(target)
except Exception:
    shutil.rmtree(stage, ignore_errors=True)
    raise
print('Website unpacked; SmartVend credentials are outside the document root.')
PY

docker network inspect silomery-vps_default >/dev/null
docker compose -f compose.site.yml config --quiet
docker compose -f compose.site.yml pull web front
docker compose -f compose.site.yml up -d --no-deps web
docker compose -f compose.site.yml exec -T web php -r 'exit(extension_loaded("curl") ? 0 : 1);'
for attempt in $(seq 1 20); do
    if curl -fsS --max-time 3 http://127.0.0.1:18083/ -o /dev/null; then
        break
    fi
    sleep 1
done
for path in / /logo.png /silomer-main.png /otchety.html /politika-konfidencialnosti.html; do
    curl -fsS --max-time 10 "http://127.0.0.1:18083$path" -o /dev/null
done
code=$(curl -sS --max-time 10 -o /dev/null -w '%{http_code}' http://127.0.0.1:18083/smartvend-key.php)
[[ $code == 403 || $code == 404 ]]
code=$(curl -sS --max-time 10 -o /dev/null -w '%{http_code}' http://127.0.0.1:18083/api-proxy.php)
[[ $code == 405 ]]
docker compose -f compose.site.yml exec -T --user www-data web php -r 'exit(is_readable("/run/secrets/smartvend-key.php") ? 0 : 1);'
docker compose -f compose.site.yml run --rm --no-deps front haproxy -c -f /usr/local/etc/haproxy/haproxy.cfg
# Validate the new Caddy configuration without replacing its running config.
docker compose -f compose.vps.yml exec -T proxy sh -c     'cat >/tmp/silomery-site.Caddyfile && caddy validate --config /tmp/silomery-site.Caddyfile --adapter caddyfile'     < deploy/vps/Caddyfile
echo "READY: website passed local checks; VPN and DNS are unchanged."
