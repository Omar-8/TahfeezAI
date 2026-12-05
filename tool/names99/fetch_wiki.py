"""Fetches what build_names99.py reads: each language's Wikipedia article
on the names of Allah (English Wikipedia's "Names of God in Islam" and its
interlanguage links), as wikitext with its revision.

  python3 -I tool/names99/fetch_wiki.py <out dir> [--zh-only]

Writes <lang>.wikitext and <lang>.meta.json ({title, revid}) per language,
and zh-hans.json: the Chinese list's cells in simplified characters (the
app's Chinese) as Wikipedia's own conversion (variant zh-cn) gives them,
keyed by the text as written.
"""
import json
import sys
import time
import urllib.parse
import urllib.request
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from wikitable import tables  # noqa: E402

AGENT = {'User-Agent': 'TahfeezBuild/1.0 (offline app data build)'}
LANGS = 'en bn ckb de es fa fr hi id it ja kk ms nl ru tr uz zh'.split()


def api(lang: str, params: dict, post: bool = False) -> dict:
    url = f'https://{lang}.wikipedia.org/w/api.php'
    body = urllib.parse.urlencode({**params, 'format': 'json', 'formatversion': 2})
    for attempt in range(5):
        try:
            req = (urllib.request.Request(url, data=body.encode(), headers=AGENT) if post
                   else urllib.request.Request(f'{url}?{body}', headers=AGENT))
            return json.load(urllib.request.urlopen(req))
        except Exception:
            if attempt == 4:
                raise
            time.sleep(10 * (attempt + 1))
    raise AssertionError


def fetch(out: Path) -> None:
    links = api('en', {'action': 'query', 'titles': 'Names of God in Islam', 'prop': 'langlinks',
                       'lllimit': 500, 'redirects': 1})
    titles = {l['lang']: l['title'] for l in links['query']['pages'][0].get('langlinks', [])}
    titles['en'] = 'Names of God in Islam'
    for lang in LANGS:
        d = api(lang, {'action': 'parse', 'page': titles[lang], 'prop': 'wikitext|revid', 'redirects': 1})
        (out / f'{lang}.wikitext').write_text(d['parse']['wikitext'])
        (out / f'{lang}.meta.json').write_text(json.dumps(
            {'title': d['parse']['title'], 'revid': d['parse']['revid']}, ensure_ascii=False))
        print(lang, d['parse']['revid'])
        time.sleep(3)


def simplified(out: Path) -> None:
    """The Chinese table's cells, converted by zh.wikipedia (variant zh-cn)."""
    cells = sorted({c for t in tables((out / 'zh.wikitext').read_text()) for r in t for c in r if c})
    marked = '\n'.join(f'<p id="c{i}">{c}</p>' for i, c in enumerate(cells))
    d = api('zh', {'action': 'parse', 'text': marked, 'contentmodel': 'wikitext', 'variant': 'zh-cn',
                   'uselang': 'zh-cn', 'prop': 'text', 'disablelimitreport': 1}, post=True)
    html = d['parse']['text']
    import re
    got = dict(re.findall(r'<p id="c(\d+)">(.*?)\s*</p>', html, re.S))
    conv = {c: re.sub(r'<[^>]+>', '', got[str(i)]).strip() for i, c in enumerate(cells) if str(i) in got}
    assert len(conv) == len(cells), (len(conv), len(cells))
    (out / 'zh-hans.json').write_text(json.dumps(conv, ensure_ascii=False, indent=0))
    print('zh-hans:', sum(1 for k, v in conv.items() if k != v), 'of', len(conv), 'cells changed')


if __name__ == '__main__':
    out = Path(sys.argv[1])
    out.mkdir(parents=True, exist_ok=True)
    if '--zh-only' not in sys.argv:
        fetch(out)
    simplified(out)
