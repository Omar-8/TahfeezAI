"""Builds assets/names99/names99.json.gz: the 99 names of Allah (al-Asmāʾ
al-Ḥusnā), in al-Tirmidhi's list as English Wikipedia gives it, with each
name's transliteration and meaning from the list of the Wikipedia in the
app's language, where it has one (owner's choice, 2026-11-30).

  python3 -I tool/names99/fetch_wiki.py <dir>
  python3 -I tool/names99/build_names99.py <dir>

fetch_wiki.py saves each language's article ("Names of God in Islam" and
its interlanguage links) as wikitext with its revision (recorded in the
output), and the Chinese list in simplified characters. Languages without
a list (Danish, Greek, Korean, Malayalam, Swahili, Tamil, Portuguese,
Pashto, Somali; Hausa's has no Arabic to match by) show the English;
Arabic shows the names alone.

Each wiki's rows are matched to the canonical list by their Arabic name
(diacritics, hamza seats, Persian letters and spacing evened out), not by
number: the wikis number and order their lists differently. A language's
text is kept as its wiki has it (only the markup taken out, spaces
trimmed). Checks: 99 names, each once; the languages' coverage reported.
"""
import gzip
import json
import re
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from wikitable import tables  # noqa: E402

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / 'assets/names99/names99.json.gz'

_MARKS = re.compile('[ً-ٟـۖ-ۭ]')
_FOLD = str.maketrans({
    'ٱ': 'ا', 'أ': 'ا', 'إ': 'ا', 'آ': 'ا', 'ی': 'ي', 'ى': 'ي', 'ک': 'ك',
    'ة': 'ه', 'ۃ': 'ه', 'ە': 'ه', 'ھ': 'ه', 'ؤ': 'و', 'ئ': 'ي', 'ء': None,
})
# Other spellings of a name in some wikis' lists.
ALIAS = {'المحي': 'المحيي', 'العالي': 'العلي', 'المتعال': 'المتعالي'}


def _fold(word: str, dagger: str) -> str:
    x = _MARKS.sub('', word.replace('\u0670', dagger)).translate(_FOLD)
    return re.sub(r'[^\u0621-\u064A]', '', x)


def forms(s: str) -> set[str]:
    """[s]'s names: every run of up to four of its words, letters folded
    and joined without spaces (a name is matched whole, never across a
    word's middle) — the dagger alif read both as an alif and as nothing
    (the wikis write «الرحمن» both ways)."""
    out = set()
    for dagger in ('', 'ا'):
        words = [w for w in (_fold(w, dagger) for w in re.split(r'[\s،,\\/()\[\]*]+', s)) if w]
        for i in range(len(words)):
            for j in range(i + 1, min(i + 4, len(words)) + 1):
                x = ''.join(words[i:j]).replace('رووف', 'روف')
                out.add(x)
                for a, b in ALIAS.items():
                    if x.endswith(a) and not x.endswith(b):
                        out.add(x[: -len(a)] + b)
    return out


def matcher(canon: list[str]):
    cs = [forms(c) for c in canon]

    def match(cells: list[str]) -> tuple[int, int] | None:
        """The canonical name in [cells] (the longest found) and its cell."""
        best = None
        for ci, cell in enumerate(cells):
            fs = forms(cell)
            for k, variants in enumerate(cs):
                for v in variants:
                    if v and v in fs and (best is None or len(v) > best[2]):
                        best = (k, ci, len(v))
        return best[:2] if best else None
    return match


def rows_by_name(wikitext: str, match) -> dict[int, list[str]]:
    """The table that matches most names: its rows by canonical index."""
    best: dict[int, list[str]] = {}
    for t in tables(wikitext):
        m: dict[int, list[str]] = {}
        for r in t:
            hit = match(r)
            if hit and hit[0] not in m:
                m[hit[0]] = r
        if len(m) > len(best):
            best = m
    return best


# Per language: the cells (after the markup is taken out) holding the
# transliteration and the meaning; None: the wiki has none (Arabic-script
# languages need no transliteration). Urdu's list gives English meanings
# (left out: Urdu shows the English); Hausa's has no Arabic to match by.
COLUMNS = {
    'en': (2, 3), 'bn': (3, 4), 'ckb': (None, 2), 'de': (2, 3), 'es': (1, 3),
    'fa': (None, 2), 'fr': (3, 4), 'hi': (3, 5), 'id': (4, 5), 'it': (2, 3),
    'ja': (2, 3), 'kk': (1, 3), 'ms': (1, 3), 'nl': (1, 3), 'ru': (3, 4),
    'tr': (1, 3), 'uz': (2, 4), 'zh': (2, 3),
}
# The script a language's own text is in (a meaning with none of it is
# another language's — some wikis kept the English for a few names).
SCRIPT = {
    'bn': 'ঀ-৿', 'ckb': '؀-ۿ', 'fa': '؀-ۿ',
    'hi': 'ऀ-ॿ', 'ja': '぀-ヿ一-鿿', 'kk': 'Ѐ-ӿ',
    'ru': 'Ѐ-ӿ', 'zh': '一-鿿',
}


# A wiki's cell that is not the name's meaning (Turkish's first: a note
# on the word's origin) — the English shown instead.
NOT_MEANINGS = {('tr', 1)}


def _short(text: str) -> str:
    """A meaning as its first sentence (some wikis follow it with notes,
    references, a long explanation), the quotes and the alternatives'
    slashes tidied."""
    t = text.strip().strip('"\'„“”«» ').strip()
    t = re.sub(r'\s*/\s*', ', ', t)
    t = re.sub(r'\s+–\s+.*$', '', t) if len(t) > 60 else t
    t = t.replace('\u00ad', '')  # soft hyphens (Malay's wiki)
    first = re.split(r'[.。]["”\']?\s+', t, maxsplit=1)[0]
    if len(first) >= 3:
        t = first
    t = t.strip(' ,;:"\'„“”«»').strip()
    return t[:-1] if t.endswith('.') and t.count('.') == 1 else t


def _translit(lang: str, text: str) -> str:
    t = text.strip()
    if lang == 'ru':  # "Al-Mu’min аль-Му’мин": the Cyrillic one
        cyr = re.findall(r'[Ѐ-ӿ][Ѐ-ӿ̀-ͯ’\'ʼ-]*', t)
        t = ' '.join(cyr) if cyr else t
    t = re.sub(r'\[.*?\]', '', t)  # "[Al-Maalik]": another spelling
    t = t.split('/')[0]  # "’अल-मालिक/ ’अल-मलिक": the first
    return t.strip(' ’,').strip()


# English Wikipedia's vowel marks corrected where they are wrong or
# inconsistent with the other names (checked against Russian Wikipedia's
# list, 2026-11-30): ar-Raḥmān's kasra (the basmala's case) a damma;
# sukūn on a long ī left out; a dotless yāʾ (ى) inside a word dotted; Dhū
# l-Jalāl's genitive kasra; al-Ghanī's missing kasra; al-Mughnī's stray
# shadda and damma; aḍ-Ḍārr's missing shadda.
ARABIC_FIXES = {
    1: 'اَلرَّحْمَـٰنُ', 2: 'اَلرَّحِيمُ', 57: 'ٱلْمُحْصِي', 62: 'ٱلْحَيُّ',
    85: 'ذُو ٱلْجَلَالِ وَٱلْإِكْرَامِ', 88: 'ٱلْغَنِيُّ', 89: 'ٱلْمُغْنِي', 91: 'ٱلضَّارُّ',
}


def canonical_arabic(n: int, text: str) -> str:
    """Name [n] as shown: English Wikipedia's ([text]) or its correction,
    the article's alif written plain (ٱ and اَ as ا: the calligraphy font
    has no waṣla, and the books of the names write it so)."""
    t = ARABIC_FIXES.get(n, text.strip())
    if forms(t) & forms(text) == set():
        raise SystemExit(f'name {n}: the correction {t} is not the name {text}')
    return re.sub(r'(^|\s|وَ)(ٱ|اَ)', r'\1ا', t)


def build(src: Path) -> dict:
    meta = {w: json.loads((src / f'{w}.meta.json').read_text()) for w in COLUMNS}
    en_rows = tables((src / 'en.wikitext').read_text())[0]
    assert len(en_rows) == 99, len(en_rows)
    canon = [r[1] for r in en_rows]
    match = matcher(canon)
    names = [{'n': k + 1, 'ar': canonical_arabic(k + 1, canon[k]), 'tr': {}, 'meaning': {}} for k in range(99)]
    assert len({next(iter(forms(n['ar']))) for n in names}) == 99, 'a name twice'
    coverage = {}
    for lang, (tcol, mcol) in COLUMNS.items():
        rows = rows_by_name((src / f'{lang}.wikitext').read_text(), match)
        if lang == 'zh':  # the app's Chinese is simplified (fetch_wiki.py)
            conv = json.loads((src / 'zh-hans.json').read_text())
            rows = {k: [conv.get(c, c) for c in r] for k, r in rows.items()}
        script = SCRIPT.get(lang)
        got = 0
        for k, cells in rows.items():
            n = names[k]
            if tcol is not None and tcol < len(cells):
                tr = _translit(lang, cells[tcol])
                if tr:
                    n['tr'][lang] = tr
            if mcol < len(cells):
                mean = _short(cells[mcol])
                if (lang, k + 1) in NOT_MEANINGS:
                    continue
                if mean and (not script or re.search(f'[{script}]', mean)) and \
                        (lang == 'en' or mean != n['meaning'].get('en')):
                    n['meaning'][lang] = mean
                    got += 1
        coverage[lang] = got
    for n in names:
        assert n['meaning'].get('en') and n['tr'].get('en'), n
    return {
        'source': {lang: {'title': m['title'], 'revid': m['revid']} for lang, m in meta.items()},
        'coverage': coverage,
        'names': names,
    }


if __name__ == '__main__':
    data = build(Path(sys.argv[1]))
    OUT.parent.mkdir(parents=True, exist_ok=True)
    raw = json.dumps(data, ensure_ascii=False, separators=(',', ':')).encode()
    OUT.write_bytes(gzip.compress(raw, mtime=0))
    print(f'{OUT.relative_to(ROOT)}: {len(raw)} bytes of JSON, {OUT.stat().st_size} gzipped')
    print('meanings per language:', data['coverage'])
