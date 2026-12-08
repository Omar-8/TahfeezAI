#!/usr/bin/env python3
"""Builds the Warsh 'an Nafi' text for the app (assets/quran/riwayat/warsh.json)
from quran-ws/quran-text (vendored in sources/quran-ws/, commit in COMMIT).

quran-ws reads the King Fahd Complex's Warsh release (UthmanicWarsh v3.0) and
numbers every word with an identity shared across riwayat: a Warsh word and
the Hafs word it corresponds to carry the same number. Its Hafs edition splits
the words as the app's Tanzil text does in every ayah but 15:7 (it writes
«لَّوۡمَا» as one word; the app has two). So each of the app's words (Hafs ayah,
word index) is given the Warsh word(s) with its number(s), marks re-attached as
the release prints them (the Warsh general stop sign and ۩ after the word, ۞
before it). Warsh lacks two Hafs words (3:133 «وَسَارِعُوٓاْ»'s و is in the
word; 57:24 «هُوَ», 2:… — whatever the numbering says): they get "".

Ayah boundaries follow Warsh's own (Last Madani) count, 6,214 ayahs: for each
app ayah, the number of the Warsh ayah its first word is in (0: Al-Fatihah's
unnumbered basmalah) and the word indexes after which a Warsh ayah ends.

The Quran text is never changed: every string is the release's own code
points. Fails loudly when a check does not hold.

  python3 tool/quran_data/build_warsh.py
"""
import difflib, gzip, hashlib, json, re, sys, unicodedata
from collections import defaultdict
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SRC = ROOT / 'tool/quran_data/sources/quran-ws'
APP = ROOT / 'assets/quran/quran_dataset.json'
OUT = ROOT / 'assets/quran/riwayat/warsh.json'
PAGES_OUT = ROOT / 'assets/quran/riwayat/warsh_pages.json'
FONT_OUT = ROOT / 'assets/fonts/UthmanicWarsh-v-3.0.ttf'
FONT_SHA = 'b644f1c6665baa95c9c0ab40b01a7f3e89edc42a0f50d3b244318a843bec81a9'


def fail(msg):
    sys.exit(f'build_warsh: {msg}')


def numbers_of(edition):
    """Each word's shared number(s), in order."""
    n = edition['numbering']
    missing = set(n['missing'])
    joined = {j['position']: j['numbers'] for j in n['written_joined']}
    free = (k for k in range(1, n['total'] + 1) if k not in missing)
    out = []
    for i in range(len(edition['words'])):
        if i in joined:
            nums = joined[i]
            for k in nums:
                if next(free) != k:
                    fail(f'joined word {i}: numbers out of order')
            out.append(nums)
        else:
            out.append([next(free)])
    if next(free, None) is not None:
        fail('numbers left over')
    return out


def ayah_spans(edition):
    starts = edition['ayah_starts'] + [len(edition['words'])]
    return [(starts[i], starts[i + 1]) for i in range(len(starts) - 1)]


LETTERS = re.compile(r'[ء-يٱ]')
FOLD = str.maketrans({'ٱ': 'ا', 'أ': 'ا', 'إ': 'ا', 'آ': 'ا', 'ى': 'ي',
                      'ئ': 'ي', 'ؤ': 'و', 'ة': 'ه', 'ء': ''})


def skeleton(text):
    """Letters only, alef/hamza seats folded — for alignment checks."""
    return ''.join(LETTERS.findall(unicodedata.normalize('NFC', text))
                   ).translate(FOLD)


def main():
    font = (SRC / 'UthmanicWarsh-v-3.0.ttf').read_bytes()
    if hashlib.sha256(font).hexdigest() != FONT_SHA:
        fail('font hash changed')
    hafs = json.load(gzip.open(SRC / 'hafs.json.gz'))
    warsh = json.load(gzip.open(SRC / 'warsh.json.gz'))
    if warsh['counting']['ayah_count'] != 6214:
        fail('Warsh ayah count is not 6,214')
    app = json.load(open(APP))
    app_words = defaultdict(list)
    for w in app['ayahWords']:
        app_words[w['ayahId']].append(w['text'])
    ids = sorted(app_words)
    if len(ids) != 6236:
        fail('app ayahs')

    # The app's words → shared numbers, through quran-ws's Hafs.
    h_nums = numbers_of(hafs)
    h_spans = ayah_spans(hafs)
    if len(h_spans) != 6236:
        fail('Hafs ayahs')
    app_nums = {}  # (ayahId, wordIndex) -> [number]
    mismatched = []
    for ayah_id, (a, b) in zip(ids, h_spans):
        mine = app_words[ayah_id]
        theirs = list(range(a, b))
        if len(mine) == len(theirs):
            for k, i in enumerate(theirs):
                app_nums[(ayah_id, k)] = h_nums[i]
                x, y = skeleton(mine[k]), skeleton(hafs['words'][i])
                if x != y:
                    mismatched.append((ayah_id, k, mine[k], hafs['words'][i],
                                       difflib.SequenceMatcher(None, x, y).ratio()))
        elif ayah_id == 15007 and len(mine) == len(theirs) + 1:
            # «لَّوْ مَا»: the release's one word, the app's two.
            for k in range(len(mine)):
                i = theirs[min(k, len(theirs) - 1)] if k < 1 else theirs[k - 1]
                app_nums[(ayah_id, k)] = h_nums[i] if k != 1 else []
        else:
            fail(f'{ayah_id}: {len(mine)} words, Hafs release {len(theirs)}')
    # Spelling differs (Tanzil vs the Complex: a hamza on a tatweel, a
    # madda) in a few hundred words, each still close; a misalignment would
    # put unrelated words side by side everywhere after it.
    unlike = [m for m in mismatched if m[4] < 0.6]
    if len(mismatched) > 600 or len(unlike) > 5:
        for m in unlike[:20] or mismatched[:20]:
            print(m)
        fail(f'{len(mismatched)} Hafs words differ, {len(unlike)} unlike')

    # Warsh numbers → text, marks re-attached.
    w_nums = numbers_of(warsh)
    words = list(warsh['words'])
    for pos, t in warsh['marks']:
        kind = warsh['mark_types'][t]
        if kind['side'] == 'after':
            words[pos] += kind['sign']
        else:
            words[pos] = kind['sign'] + ' ' + words[pos]
    text_of = {}
    index_of = {}
    for i, nums in enumerate(w_nums):
        if len(nums) != 1:
            fail('a joined Warsh word')
        text_of[nums[0]] = words[i]
        index_of[nums[0]] = i

    # Warsh ayahs: which one each Warsh word is in, and the last word of each.
    w_spans = ayah_spans(warsh)
    surah_of_ayah = []
    for s in warsh['surahs']:
        surah_of_ayah += [(s['number'], k + 1) for k in range(s['ayah_count'])]
    if len(surah_of_ayah) != len(w_spans):
        fail('Warsh surah ayah counts')
    ayah_of_word = [None] * len(words)  # (surah, ayah) or None (basmalah)
    last_word = set()
    for (a, b), ref in zip(w_spans, surah_of_ayah):
        for i in range(a, b):
            ayah_of_word[i] = ref
        last_word.add(b - 1)

    used = set()
    app_word_of = [None] * len(words)  # Warsh index -> (ayahId, k)
    ayahs = []
    for ayah_id in ids:
        n_words = len(app_words[ayah_id])
        texts, ends, first = [], [], None
        for k in range(n_words):
            nums = [n for n in app_nums[(ayah_id, k)] if n in text_of]
            texts.append(' '.join(text_of[n] for n in nums))
            for n in nums:
                i = index_of[n]
                used.add(i)
                app_word_of[i] = (ayah_id, k)
                ref = ayah_of_word[i]
                if ref is not None and ref[0] != ayah_id // 1000:
                    fail(f'{ayah_id}:{k} in Warsh surah {ref[0]}')
                if first is None:
                    first = 0 if ref is None else ref[1]
                if i in last_word and k not in ends:
                    ends.append(k)
        if first is None:
            fail(f'{ayah_id}: no Warsh word')
        ayahs.append({'id': ayah_id, 'w': texts, 'first': first, 'ends': ends})
    if len(used) != len(words):
        fail(f'{len(words) - len(used)} Warsh words not placed')
    if sum(len(a['ends']) for a in ayahs) != 6214:
        fail('Warsh ayah ends')
    # Each surah's ayahs number 1, 2, … in order.
    expect = {}
    for a in ayahs:
        s = a['id'] // 1000
        nxt = expect.get(s, None)
        if nxt is not None and a['first'] not in (nxt, nxt - 1):
            fail(f"{a['id']}: Warsh ayah {a['first']} after {nxt - 1}")
        expect[s] = (a['first'] or 1) + len(a['ends']) if a['first'] else \
            1 + len(a['ends'])
    missing = [(a['id'], k) for a in ayahs for k, t in enumerate(a['w'])
               if not t]
    print(f'{len(mismatched)} spelling differences Tanzil/Complex (Hafs); '
          f'{len(missing)} app words without a Warsh word: {missing}')

    out = {
        'riwayah': 'warsh',
        'source': {
            'name': 'quran-ws/quran-text',
            'commit': (SRC / 'COMMIT').read_text().strip(),
            'text': warsh['provenance']['text']['package'],
            'text_sha256': warsh['provenance']['text']['sha256'],
            'counting': warsh['counting']['system'],
            'font': FONT_OUT.name,
            'font_sha256': FONT_SHA,
        },
        'ayahs': ayahs,
    }
    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_text(json.dumps(out, ensure_ascii=False, separators=(',', ':')))
    pages = build_pages(warsh, words, app_word_of, ayah_of_word, last_word)
    PAGES_OUT.write_text(json.dumps(pages, ensure_ascii=False,
                                    separators=(',', ':')))
    print(f'{PAGES_OUT.relative_to(ROOT)}: {PAGES_OUT.stat().st_size:,} '
          f'bytes, {len(pages["pages"])} pages')
    for name in ('ayah-marker', 'surah-header'):
        svg = (SRC / f'warsh-{name}.svg').read_text()
        (OUT.parent / f'warsh-{name}.svg').write_text(svg)
    FONT_OUT.parent.mkdir(parents=True, exist_ok=True)
    FONT_OUT.write_bytes(font)
    print(f'{OUT.relative_to(ROOT)}: {OUT.stat().st_size:,} bytes, '
          f'{len(ayahs)} ayahs')


def build_pages(warsh, words, app_word_of, ayah_of_word, last_word):
    """The Warsh printed pages (quran-ws's page breaks, read from the
    release; lines reconstructed from its line breaks): each page's 15 slots
    — a surah's header, its basmalah (not Al-Fatihah's, a numbered line of
    words; not At-Tawbah's), lines of words. A word is the app word it
    stands on ([ayahId, word index, Warsh text]: Warsh words on one app word
    joined); a number after a word is the Warsh ayah ending there."""
    n = len(words)
    page_starts = warsh['page_starts'] + [n]
    line_starts = warsh['line_starts']
    surah_at = {w: k + 1 for k, w in enumerate(warsh['surah_starts'])}
    line_set = set(line_starts)
    for w in surah_at:
        if w not in line_set:
            fail(f'surah starting mid-line at word {w}')
    pages, ayah_page = [], {}
    line_bounds = line_starts + [n]
    li = 0
    for p in range(len(warsh['page_starts'])):
        a, b = page_starts[p], page_starts[p + 1]
        slots = []
        while li < len(line_starts) and line_starts[li] < b:
            s, e = line_bounds[li], line_bounds[li + 1]
            if s < a:
                fail(f'line {li} before page {p + 1}')
            if s in surah_at:
                surah = surah_at[s]
                slots.append(['h', surah])
                if surah not in (1, 9):
                    slots.append(['b'])
            items = []
            for i in range(s, e):
                ref = app_word_of[i]
                if ref is None:
                    fail(f'Warsh word {i} on no app word')
                ayah_page.setdefault(ref[0], p + 1)
                if items and isinstance(items[-1], list) and \
                        tuple(items[-1][:2]) == ref:
                    items[-1][2] += ' ' + words[i]
                else:
                    items.append([ref[0], ref[1], words[i]])
                if i in last_word:
                    items.append(ayah_of_word[i][1])
            slots.append(['t', items])
            li += 1
        pages.append(slots)
    if len(pages) != 604 or len(ayah_page) != 6236:
        fail(f'{len(pages)} pages, {len(ayah_page)} ayahs paged')

    def page_of(word):
        return next(p for p in range(604) if page_starts[p + 1] > word) + 1

    return {
        'pages': pages,
        'ayahPage': {str(k): v for k, v in sorted(ayah_page.items())},
        'juzPages': [page_of(w) for w in warsh['juz_starts']],
        'hizbPages': [page_of(w) for w in warsh['hizb_starts']],
    }


main()
