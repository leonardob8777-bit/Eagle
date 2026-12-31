#!/usr/bin/env python3
"""Refresh the README stats card and download button from the live GitHub API.

Writes docs/badges/stats-{dark,light}.svg and docs/badges/download.svg, then
rewrites the README block between the eagle-stats markers. Nothing is written
when the release, download and star counts are unchanged, so the scheduled
workflow only commits real changes.

Set GITHUB_TOKEN to avoid the anonymous API rate limit.
"""
from datetime import datetime, timezone
from html import escape
from pathlib import Path
import argparse
import json
import os
import re
import sys
import urllib.request

REPO = os.environ.get('EAGLE_REPO', 'leonardob8777-bit/Eagle')
API = f'https://api.github.com/repos/{REPO}'
WEB = f'https://github.com/{REPO}'
ROOT = Path(__file__).resolve().parents[1]
BADGES = ROOT / 'docs/badges'
README = ROOT / 'README.md'
STATE = BADGES / 'stats.json'
START = '<!-- eagle-stats:start -->'
END = '<!-- eagle-stats:end -->'

FONT = "-apple-system, BlinkMacSystemFont, 'SF Pro Display', 'Segoe UI', Helvetica, Arial, sans-serif"

# Black and white, like Eagle since 2.0.
THEMES = {
    'dark': {'bg': '#000000', 'border': '#ffffff2e', 'line': '#ffffff1f', 'text': '#ffffff', 'muted': '#9b9b9f'},
    'light': {'bg': '#ffffff', 'border': '#0000002e', 'line': '#0000001a', 'text': '#000000', 'muted': '#66666b'},
}

# 24x24 stroke icon.
DOWNLOAD_ICON = '<path d="M21 15v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4"/><path d="m7 10 5 5 5-5"/><path d="M12 15V3"/>'


def get(url):
    request = urllib.request.Request(url, headers={
        'Accept': 'application/vnd.github+json',
        'User-Agent': 'eagle-readme-stats',
    })
    token = os.environ.get('GITHUB_TOKEN')
    if token:
        request.add_header('Authorization', f'Bearer {token}')
    with urllib.request.urlopen(request, timeout=30) as response:
        return json.load(response)


def fetch_stats():
    repo = get(API)
    latest = get(f'{API}/releases/latest')
    downloads = 0
    page = 1
    while True:
        releases = get(f'{API}/releases?per_page=100&page={page}')
        for release in releases:
            downloads += sum(a['download_count'] for a in release['assets'] if a['name'].lower().endswith('.ipa'))
        if len(releases) < 100:
            break
        page += 1
    ipa = next((a for a in latest['assets'] if a['name'].lower().endswith('.ipa')), None)
    version = latest['tag_name'].lstrip('v')
    build = re.search(r'-(\d+)\.ipa$', ipa['name']) if ipa else None
    return {
        'tag': latest['tag_name'],
        'version': version,
        'build': build.group(1) if build else None,
        'ipa_url': ipa['browser_download_url'] if ipa else f'{WEB}/releases/latest',
        'downloads': downloads,
        'stars': repo['stargazers_count'],
        'license': (repo.get('license') or {}).get('spdx_id') or 'AGPL-3.0',
    }


def stats_svg(stats, theme_name, updated):
    t = THEMES[theme_name]
    w, h = 720, 148
    columns = [
        ('Latest release', stats['version']),
        ('IPA downloads', f"{stats['downloads']:,}"),
        ('GitHub stars', f"{stats['stars']:,}"),
        ('License', stats['license']),
    ]
    body = []
    for i, (label, value) in enumerate(columns):
        x = i * w / 4
        if i:
            body.append(f'<path d="M{x:g} 28v58" stroke="{t["line"]}"/>')
        body.append(
            f'<text x="{x + w / 8:g}" y="60" fill="{t["text"]}" font-size="28" font-weight="700" '
            f'text-anchor="middle">{escape(value)}</text>'
            f'<text x="{x + w / 8:g}" y="84" fill="{t["muted"]}" font-size="13" text-anchor="middle">{escape(label)}</text>'
        )
    title = f"Eagle {stats['version']} · {stats['downloads']:,} IPA downloads · {stats['stars']:,} stars · {stats['license']}"
    return f'''<svg xmlns="http://www.w3.org/2000/svg" width="{w}" height="{h}" viewBox="0 0 {w} {h}" role="img" aria-label="{escape(title)}">
  <title>{escape(title)}</title>
  <g font-family="{FONT}">
    <rect x="1" y="1" width="{w - 2}" height="{h - 2}" rx="24" fill="{t['bg']}" stroke="{t['border']}"/>
    {''.join(body)}
    <text x="{w / 2:g}" y="{h - 20}" fill="{t['muted']}" font-size="12" text-anchor="middle">Downloads across every release · {escape(updated)}</text>
  </g>
</svg>
'''


def download_svg(stats):
    w, h = 340, 64
    sub = f"IPA · build {stats['build']}" if stats['build'] else 'IPA for sideloading'
    title = f"Download Eagle {stats['version']}"
    # The grey hairline keeps the black button visible on GitHub's dark theme.
    return f'''<svg xmlns="http://www.w3.org/2000/svg" width="{w}" height="{h}" viewBox="0 0 {w} {h}" role="img" aria-label="{escape(title)} IPA">
  <title>{escape(title)} IPA</title>
  <g font-family="{FONT}">
    <rect x="1" y="1" width="{w - 2}" height="{h - 2}" rx="18" fill="#000000" stroke="#7d7d82"/>
    <g transform="translate(24 20)" fill="none" stroke="#ffffff" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round">{DOWNLOAD_ICON}</g>
    <text x="66" y="29" fill="#ffffff" font-size="17" font-weight="700">{escape(title)}</text>
    <text x="66" y="47" fill="#9b9b9f" font-size="12">{escape(sub)}</text>
  </g>
</svg>
'''


def readme_block(stats):
    alt = f"Eagle v{stats['version']}: {stats['downloads']:,} IPA downloads, {stats['stars']:,} GitHub stars, {stats['license']} license"
    return f'''{START}
  <a href="{WEB}/releases">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="docs/badges/stats-dark.svg">
      <img src="docs/badges/stats-light.svg" alt="{escape(alt)}" width="720">
    </picture>
  </a>

  <br><br>

  <a href="{stats['ipa_url']}">
    <img src="docs/badges/download.svg" alt="Download Eagle {stats['version']} IPA" width="340">
  </a>

  <br><br>

  [Release notes]({WEB}/releases/tag/{stats['tag']})
  · [Star Eagle]({WEB}/stargazers)
  · [Report a bug]({WEB}/issues/new?template=bug_report.md)
  · [Request a feature]({WEB}/issues/new?template=feature_request.md)
  {END}'''


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--force', action='store_true', help='rewrite even when the counts are unchanged')
    args = parser.parse_args()

    stats = fetch_stats()
    previous = json.loads(STATE.read_text()) if STATE.exists() else {}
    if not args.force and {k: previous.get(k) for k in stats} == stats:
        print('Stats unchanged:', json.dumps(stats))
        return

    readme = README.read_text()
    if START not in readme or END not in readme:
        sys.exit(f'README is missing the {START} / {END} markers')

    now = datetime.now(timezone.utc)
    updated = f"Updated {now:%b} {now.day}, {now:%Y} · {now:%H:%M} UTC"
    BADGES.mkdir(parents=True, exist_ok=True)
    for theme in THEMES:
        (BADGES / f'stats-{theme}.svg').write_text(stats_svg(stats, theme, updated))
    (BADGES / 'download.svg').write_text(download_svg(stats))
    STATE.write_text(json.dumps({**stats, 'updated': now.isoformat(timespec='minutes')}, indent=2) + '\n')

    head, rest = readme.split(START, 1)
    README.write_text(head + readme_block(stats) + rest.split(END, 1)[1])
    print('Stats updated:', json.dumps(stats))


if __name__ == '__main__':
    main()
