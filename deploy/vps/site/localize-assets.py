#!/usr/bin/env python3
"""Serve site dependencies locally without changing its pages or PHP behavior."""
from __future__ import annotations

import argparse
import os
import re
import shutil
import tempfile
from pathlib import Path

VERSION = "vendor-v1"
BASE = f"/assets/{VERSION}/"
PAGES = (
    "index.html", "dogovor-arendy.html", "politika-konfidencialnosti.html",
    "politika-obrabotki-dannyh.html", "otchety.html",
)


def rewrite(text: str) -> str:
    # Only replace the exact dependencies of the exported site.
    text = re.sub(
        r'^[ \t]*<link\b[^>]*rel="preconnect"[^>]*href="https://fonts\.googleapis\.com"[^>]*>\s*\n',
        "", text, flags=re.M,
    )
    text = re.sub(
        r'^[ \t]*<link\b[^>]*rel="preconnect"[^>]*href="https://fonts\.gstatic\.com"[^>]*>\s*\n',
        "", text, flags=re.M,
    )
    text = re.sub(
        r'https://fonts\.googleapis\.com/css2\?[^"\']+',
        BASE + "fonts.css", text,
    )
    text = text.replace(
        "https://cdnjs.cloudflare.com/ajax/libs/font-awesome/6.4.0/css/all.min.css",
        BASE + "fontawesome/css/all.min.css",
    ).replace(
        "https://unpkg.com/aos@2.3.1/dist/aos.css",
        BASE + "aos/aos.css",
    ).replace(
        "https://unpkg.com/aos@2.3.1/dist/aos.js",
        BASE + "aos/aos.js",
    )

    # If the animation library fails, display the content and run the other
    # handlers instead of leaving the page invisible.
    if 'AOS.init({' in text and 'if (window.AOS)' not in text:
        text = text.replace(
            '        AOS.init({',
            '        if (window.AOS) { try { AOS.init({',
            1,
        )
        marker = '        });\n        \n        // FAQ accordion'
        if text.count(marker) != 1:
            raise ValueError("Unexpected animation initialization block")
        text = text.replace(
            marker,
            '        }); } catch (err) { console.warn("Animation unavailable", err); } }'
            '\n        \n        // FAQ accordion',
            1,
        )
        css = ('<style>[data-aos]:not(.aos-init) {'
               'opacity:1!important;transform:none!important;}</style>')
        text = text.replace('</head>', css + '\n</head>', 1)
    return text


def atomic_write(path: Path, text: str) -> None:
    with tempfile.NamedTemporaryFile(
        mode="w", encoding="utf-8", dir=path.parent, delete=False,
    ) as tmp:
        tmp.write(text)
        name = tmp.name
    os.chmod(name, 0o644)
    os.replace(name, path)


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--site", type=Path, default=Path("/opt/silomery-site"))
    args = parser.parse_args()
    site = args.site
    public = site / "public"
    private = site / "private"
    source = Path(__file__).resolve().parent / "vendor"
    required = (
        "fonts.css", "aos/aos.css", "aos/aos.js",
        "fontawesome/css/all.min.css", "fontawesome/webfonts/fa-solid-900.woff2",
        "fonts/manrope.ttf", "fonts/space-grotesk.ttf",
    )
    if not public.is_dir() or not private.is_dir():
        raise SystemExit("Website not prepared")
    for item in required:
        if not (source / item).is_file():
            raise SystemExit(f"Missing vendored asset: {item}")
    changes = {}
    for name in PAGES:
        before = (public / name).read_text(encoding="utf-8")
        after = rewrite(before)
        if re.search(r'https://(?:fonts\.googleapis\.com/css2|unpkg\.com/aos|cdnjs\.cloudflare\.com/ajax/libs/font-awesome)', after):
            raise SystemExit(f"External dependency remains in {name}")
        changes[name] = (before, after)

    assets = public / "assets"
    assets.mkdir(mode=0o755, exist_ok=True)
    target = assets / VERSION
    if not target.exists():
        with tempfile.TemporaryDirectory(prefix=".vendor-stage-", dir=assets) as stage:
            dest = Path(stage) / VERSION
            shutil.copytree(source, dest)
            for item in dest.rglob("*"):
                item.chmod(0o755 if item.is_dir() else 0o644)
            dest.chmod(0o755)
            dest.rename(target)
    else:
        # This release path is immutable; never overwrite a different release.
        for item in source.rglob("*"):
            if item.is_file():
                installed = target / item.relative_to(source)
                if not installed.is_file() or installed.read_bytes() != item.read_bytes():
                    raise SystemExit("Installed assets differ; use a new version")

    backup = private / "html-before-local-assets"
    backup.mkdir(mode=0o700, exist_ok=True)
    for name, (before, after) in changes.items():
        if before == after:
            continue
        snapshot = backup / name
        if not snapshot.exists():
            atomic_write(snapshot, before)
        atomic_write(public / name, after)
        print(f"Localized {name}")
    print("READY: local website assets; PHP, VPN, DNS and Mini App unchanged.")


if __name__ == "__main__":
    main()
