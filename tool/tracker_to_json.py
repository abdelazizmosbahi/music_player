"""Turns the "Justin Bieber's Unreleased Tracker - Unreleased songs" CSV
export into assets/tracker.json, the app's built-in reference.

    python tool/tracker_to_json.py "<tracker>.csv"

Links are left out on purpose: the app only ever points at your own files.
"""
import csv
import json
import re
import sys

# The era sections, in the order the tracker lists them (their names are
# pictures in the sheet, so they are named here from their descriptions).
ERAS = [
    ('Justin Bieber was first born', 'Before My World'),
    ('The very first EP', 'My World'),
    ('My World 2.0 is the first', 'My World 2.0'),
    ('Our World was a mixtape', 'Our World'),
    ('A week after the compilation album My Worlds', 'My Worlds Acoustic'),
    ('To accompany the release of the documentary', 'Never Say Never'),
    ('While working on Believe', 'Under The Mistletoe'),
    ('Believe marks an evolution', 'Believe'),
    ('Journals marks', 'Journals'),
    ('Throughout 2014', 'bizzle'),
    ('During the summer of 2014, Justin began working with Cody', 'JB X CS'),
    ('Purpose was the album', 'Purpose'),
    ('In a recent interview, Martin Garrix', 'Rumoured EDM Album'),
    ('Refers to era in between', 'Post-Purpose'),
    ('Changes brings back', 'Changes'),
    ('Just a year after the release of Changes', 'Justice'),
    ('After the release of Justice', 'Post-Justice'),
    ('After cancelling the Justice World Tour', 'Swag'),
]


def era_of(description):
    for start, name in ERAS:
        if description.strip().startswith(start):
            return name
    raise SystemExit('Unknown era section: ' + description[:80])


def clean(s):
    return re.sub(r'[ \t]+', ' ', (s or '').replace('\u2b50', '').replace('\u2728', '')).strip()


def main(path):
    rows = list(csv.reader(open(path, encoding='utf-8')))
    out = []
    era = None
    section = None
    for r in rows[1:]:
        r = (r + [''] * 10)[:10]
        if r[0].strip():  # era header: stats, description
            era = era_of(r[6])
            section = None
            continue
        name = r[2]
        if not name.strip():
            continue
        if not any(x.strip() for x in r[3:9]):  # "Features with Justin Bieber"
            section = clean(name)
            continue
        lines = [clean(l) for l in name.split('\n') if clean(l)]
        title = lines[0]
        version = re.search(r'\[(V\d+[^\]]*)\]', title)
        notes = r[3].strip()
        og = re.search(r'OG Filenames?:\s*([^\n]+)', notes + '\n' + name)
        entry = {
            'era': era,
            'title': title,
            'aka': [l for l in lines[1:] if not l.lower().startswith('(prod')],
            'prod': next((l.strip('()')[6:].strip() for l in lines[1:] if l.lower().startswith('(prod')), None),
            'v': version.group(1) if version else None,
            'notes': notes or None,
            'len': r[4].strip() or None,
            'rec': r[5].strip() or None,
            'leaked': r[6].strip() or None,
            'have': r[7].strip() or None,
            'hq': r[8].strip() or None,
            'og': og.group(1).strip() if og else None,
            'star': '\u2b50' in name,
        }
        if section:
            entry['section'] = section
        out.append({k: v for k, v in entry.items() if v not in (None, [], False)})
    json.dump(out, open('assets/tracker.json', 'w', encoding='utf-8'), ensure_ascii=False, separators=(',', ':'))
    print(len(out), 'songs')


if __name__ == '__main__':
    main(sys.argv[1])
