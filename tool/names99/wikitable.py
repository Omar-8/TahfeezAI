"""Wiki tables as rows of plain-text cells (the markup taken out): the
99 names' build reads each Wikipedia's list with it."""
import html
import re

_TAKE_LAST = re.compile(r'^(lang(-[a-z0-9]+)?|ar|huge|big|nowrap|transl|lang-ar2|nobr|small|ar-latn|rtl-lang|font-family|arabic)$', re.I)
_TAKE_SECOND = re.compile(r'^(audio|inline audio|অডিও|آواز)$', re.I)


def _template(body: str) -> str:
    parts = [p.strip() for p in body.split('|')]
    name = parts[0].strip()
    args = [p for p in parts[1:] if p and not re.match(r'^[\w-]+\s*=', p)]
    if _TAKE_SECOND.match(name):
        return args[1] if len(args) > 1 else ''
    if _TAKE_LAST.match(name):
        return args[-1] if args else ''
    return ''


def clean(text: str) -> str:
    t = re.sub(r'<!--.*?-->', '', text, flags=re.S)
    t = re.sub(r'<ref[^>/]*/>', '', t)
    t = re.sub(r'<ref[^>]*>.*?</ref>', '', t, flags=re.S)
    # Links first (their | would split templates), innermost templates on.
    for _ in range(6):
        t = re.sub(r'\[\[(?:File|Image|Datei|Fichier|চিত্র|Berkas|ملف|파일|Файл):[^\[\]]*\]\]', '', t, flags=re.I)
        t = re.sub(r'\[\[([^\[\]|]*)\|([^\[\]]*)\]\]', r'\2', t)
        t = re.sub(r'\[\[([^\[\]|]*)\]\]', r'\1', t)
        t2 = re.sub(r'\{\{([^{}]*)\}\}', lambda m: _template(m.group(1)), t)
        if t2 == t:
            break
        t = t2
    t = re.sub(r'\[https?://\S+\s+([^\]]*)\]', r'\1', t)
    t = re.sub(r'\[https?://\S+\]', '', t)
    t = re.sub(r"'{2,}", '', t)
    t = re.sub(r'<br\s*/?>', ' ', t)
    t = re.sub(r'</?[a-zA-Z][^>]*>', '', t)
    t = html.unescape(t).replace('‎', '').replace('‏', '')
    return t


def _cell(c: str) -> str:
    # "align="right" | value": the attributes dropped.
    m = re.match(r'^\s*((?:[\w-]+\s*=\s*("[^"]*"|\S+)\s*)+)\|(.*)$', c, re.S)
    if m:
        c = m.group(3)
    return re.sub(r'\s+', ' ', c).strip().lstrip('|').strip()


def tables(wikitext: str) -> list[list[list[str]]]:
    """Every wikitable: its rows (headers left out), each its cells."""
    out = []
    for m in re.finditer(r'\{\|(.*?)\n\|\}', wikitext, re.S):
        body = clean(m.group(1))
        rows = []
        for raw in re.split(r'\n\|-[^\n]*', body)[1:]:
            cells: list[str] = []
            header = False
            for line in raw.split('\n'):
                if line.startswith('!'):
                    header = True
                    continue
                if line.startswith('|'):
                    cells.extend(line[1:].split('||'))
                elif cells and not header:
                    cells[-1] += ' ' + line
            cells = [_cell(c) for c in cells]
            if cells and not header:
                rows.append(cells)
        out.append(rows)
    return out
