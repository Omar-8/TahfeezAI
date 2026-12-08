import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../../../core/theme/lazy_fonts.dart';
import '../../../../quran/application/riwayah.dart' show warshFontFamily;
import '../../../../quran/application/warsh_pages.dart';
import '../../../../quran/domain/models/mushaf_token_models.dart';
import '../../../../quran/domain/models/quran_refs.dart';
import '../../../../quran/presentation/surah_name_calligraphy.dart';
import '../../domain/quran_engine/quran_engine_mushaf_backend.dart';
import '../../presentation/mushaf_token_hit_rect.dart';

/// The Warsh mushaf's pages: no engine pages exist for it, so each page is
/// drawn here from its lines ([WarshPages]: the King Fahd Complex's Warsh
/// page and line breaks) in the Complex's Warsh font, with the Complex's
/// Warsh surah-header frame and ayah marker (quran-ws/quran-assets). It is
/// told and reports what the engine's pages are (hide mode, a recitation's
/// marks, passages, taps) in the app's own word refs.
class WarshMushafBackend implements QuranEngineMushafBackend {
  WarshMushafBackend(this.pages);

  final WarshPages pages;

  @override
  Future<String> initialize() async {
    await ensureFontFamily(warshFontFamily);
    return 'warsh-text';
  }

  @override
  Future<QuranEngineMushafPage> loadPage(int pageNumber) async {
    if (pageNumber < 1 || pageNumber > pages.pageCount) {
      throw RangeError.range(pageNumber, 1, pages.pageCount, 'pageNumber');
    }
    return WarshMushafPage(pageNumber, pages);
  }

  @override
  void disposePage(QuranEngineMushafPage page) => page.dispose();

  @override
  Future<void> preloadAround(int pageNumber, {int radius = 1}) async {}
}

const _markerAsset = 'assets/quran/riwayat/warsh-ayah-marker.svg';
const _headerAsset = 'assets/quran/riwayat/warsh-surah-header.svg';

/// Where the number sits in the ayah marker, and the name in the header
/// (their SVGs' `data-slot`, over their view boxes).
const _markerBox = Size(72.043, 100);
const _markerSlot = Rect.fromLTWH(12.9032, 22.5806, 46.2366, 54.8387);
const _headerBox = Size(863.429, 100);
const _headerSlot = Rect.fromLTWH(180.8571, 8.5714, 501.4286, 83.1429);

class _Highlight {
  _Highlight(this.words, this.color);
  final Set<int> words;
  final Color color;
}

class WarshMushafPage extends ChangeNotifier
    implements QuranEngineMushafPage, MushafWordLocatingPage {
  WarshMushafPage(this.pageNumber, WarshPages pages)
    : slots = pages.page(pageNumber),
      words = pages.wordsOn(pageNumber),
      _surahEndsAtFoot =
          pageNumber == pages.pageCount ||
          pages.page(pageNumber + 1).first is WarshSurahHeader,
      _basmalah = pages
          .wordsOn(1)
          .where((w) => w.ref.ayahId == 1001)
          .map((w) => w.text)
          .join(' ');

  @override
  final int pageNumber;
  final List<WarshSlot> slots;
  final List<WarshWord> words;
  final String _basmalah;

  /// Whether a surah ends with the page's last line (the next page opens
  /// with a header).
  final bool _surahEndsAtFoot;

  /// Whether slot [n], a line, ends a surah: its last line, often short.
  bool _endsSurah(int n) => n + 1 == slots.length
      ? _surahEndsAtFoot
      : slots[n + 1] is WarshSurahHeader;

  @override
  double get aspectRatio => 0.62;

  @override
  int get wordCount => words.length;

  @override
  late final List<WordRef> wordRefs = [for (final w in words) w.ref];

  /// The app's (Hafs) ayahs on the page, as the engine's pages report them:
  /// Ayah mode's cards and hide mode go by them.
  @override
  late final List<int> ayahWordBoundaries = [
    for (var i = 0; i < words.length; i++)
      if (i + 1 == words.length ||
          words[i + 1].ref.ayahId != words[i].ref.ayahId)
        i + 1,
  ];

  @override
  ({VerseRef first, VerseRef last})? get verseSpan {
    if (words.isEmpty) return null;
    VerseRef v(int id) => (chapterNo: id ~/ 1000, verseNo: id % 1000);
    return (first: v(words.first.ref.ayahId), last: v(words.last.ref.ayahId));
  }

  // ── State the view draws ──
  Set<int> _hidden = const {};
  final _handles = <int, _Highlight>{};
  var _nextHandle = 1;
  List<({int word, Color color, bool ink})> _wordHighlights = const [];
  List<PageBand> _bands = const [];
  var _disposed = false;

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  Set<int> _wordsOf(bool Function(WordRef ref) test) => {
    for (var i = 0; i < words.length; i++)
      if (test(words[i].ref)) i,
  };

  static const _band = Color(0x552F80ED);

  int _add(_Highlight h) {
    final handle = _nextHandle++;
    _handles[handle] = h;
    _changed();
    return handle;
  }

  @override
  int highlightWord(WordRef target, {String mode = 'band'}) =>
      _add(_Highlight(_wordsOf((r) => r == target), _band));

  @override
  int highlightAyah(VerseRef target, {String mode = 'band'}) {
    final id = target.chapterNo * 1000 + target.verseNo;
    return _add(_Highlight(_wordsOf((r) => r.ayahId == id), _band));
  }

  @override
  int highlightWordAt(int wordIndex, {required Color color}) =>
      _add(_Highlight({wordIndex}, color));

  @override
  void clearHighlights() {
    _handles.clear();
    _wordHighlights = const [];
    _bands = const [];
    _changed();
  }

  @override
  void setWordHighlights(
    List<({int word, Color color, bool ink})> highlights, {
    List<PageBand> bands = const [],
  }) {
    _wordHighlights = highlights;
    _bands = bands;
    _changed();
  }

  @override
  void setHiddenWords(Set<int> hidden) {
    _hidden = {...hidden};
    _changed();
  }

  @override
  void setMemorizationMask({required bool hidden, int revealedWords = 0}) =>
      setHiddenWords({
        if (hidden)
          for (var i = revealedWords; i < words.length; i++) i,
      });

  @override
  void maskWord(WordRef target, {String mode = 'hide'}) =>
      setHiddenWords({..._hidden, ..._wordsOf((r) => r == target)});

  @override
  void maskAyah(VerseRef target, {String mode = 'hide'}) {
    final id = target.chapterNo * 1000 + target.verseNo;
    setHiddenWords({..._hidden, ..._wordsOf((r) => r.ayahId == id)});
  }

  @override
  void revealNext([int count = 1]) {
    final sorted = _hidden.toList()..sort();
    setHiddenWords(sorted.skip(count).toSet());
  }

  @override
  void unmask() => setHiddenWords(const {});

  /// Each word's colour behind it (a band) and of its letters (ink).
  ({Map<int, Color> band, Map<int, Color> ink}) _colours() {
    final band = <int, Color>{};
    final ink = <int, Color>{};
    for (final b in _bands) {
      final indices = b.isAyahs
          ? _wordsOf(
              (r) =>
                  r.ayahId ~/ 1000 == b.surah &&
                  r.ayahId % 1000 >= b.fromAyah &&
                  r.ayahId % 1000 <= b.toAyah,
            )
          : b.words;
      for (final i in indices) {
        band[i] = b.color;
      }
    }
    for (final h in _handles.values) {
      for (final i in h.words) {
        band[i] = h.color;
      }
    }
    for (final h in _wordHighlights) {
      (h.ink ? ink : band)[h.word] = h.color;
    }
    return (band: band, ink: ink);
  }

  // ── Where words are drawn ──
  final _viewKey = GlobalKey();
  List<Rect> _rects = const [];

  @override
  Rect? wordRectOnScreen(WordRef word) {
    final i = wordRefs.indexOf(word);
    final box = _viewKey.currentContext?.findRenderObject();
    if (i < 0 || i >= _rects.length || box is! RenderBox || !box.attached) {
      return null;
    }
    final r = _rects[i];
    return box.localToGlobal(r.topLeft) & r.size;
  }

  @override
  Widget buildView({
    required Color ink,
    required Color paper,
    ValueChanged<MushafTokenHitRect>? onWordHit,
    ValueChanged<MushafTokenHitRect>? onDecorationHit,
    VoidCallback? onEmptyHit,
    ValueChanged<MushafTokenHitRect>? onWordLongHit,
    String? Function(WordRef word)? hoverHint,
  }) => ListenableBuilder(
    listenable: this,
    builder: (context, _) => _WarshPageView(
      key: _viewKey,
      page: this,
      ink: ink,
      paper: paper,
      onWordHit: onWordHit,
      onDecorationHit: onDecorationHit,
      onEmptyHit: onEmptyHit,
      onWordLongHit: onWordLongHit,
    ),
  );

  MushafTokenHitRect _hit(int i) => MushafTokenHitRect(
    rect: i < _rects.length ? _rects[i] : Rect.zero,
    sourceTokenId: i,
    tokenType: MushafTokenType.quranWord,
    canonicalAyahId: words[i].ref.ayahId,
    canonicalWordIndex: words[i].ref.wordIndex,
    text: words[i].text,
  );

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// One laid-out item of a line: a word (its index on the page) or an ayah
/// marker (its number), right to left from [x] (its right edge).
class _Placed {
  _Placed.word(this.word, this.painter, this.x, this.width)
    : number = null,
      surah = 0;
  _Placed.marker(this.surah, this.number, this.x, this.width)
    : word = null,
      painter = null;
  final int? word;
  final int? number;
  final int surah;
  final TextPainter? painter;
  final double x, width;
}

class _WarshPageView extends StatelessWidget {
  const _WarshPageView({
    super.key,
    required this.page,
    required this.ink,
    required this.paper,
    this.onWordHit,
    this.onDecorationHit,
    this.onEmptyHit,
    this.onWordLongHit,
  });

  final WarshMushafPage page;
  final Color ink, paper;
  final ValueChanged<MushafTokenHitRect>? onWordHit;
  final ValueChanged<MushafTokenHitRect>? onDecorationHit;
  final VoidCallback? onEmptyHit;
  final ValueChanged<MushafTokenHitRect>? onWordLongHit;

  static const _slots = 15;

  TextPainter _measure(String text, double size) => TextPainter(
    text: TextSpan(
      text: text,
      style: TextStyle(
        fontFamily: warshFontFamily,
        fontSize: size,
        decoration: TextDecoration.none,
      ),
    ),
    textDirection: TextDirection.rtl,
  )..layout();

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final width = constraints.maxWidth;
      final height = constraints.maxHeight.isFinite
          ? constraints.maxHeight
          : width / page.aspectRatio;
      final margin = width * 0.045;
      final avail = width - 2 * margin;
      final pitch = (height / _slots).clamp(0.0, width * 0.13);
      // The short opening pages (Al-Fatihah, Al-Baqarah's start): their
      // lines centred in the page, as printed.
      final top = (height - pitch * page.slots.length) / 2;

      // One size for the page, as large as its lines allow: a typical
      // full line (the median) fills the width with room between words; a
      // longer one is drawn a little smaller on its own (lineSize) rather
      // than shrinking the page.
      final base = pitch * 0.58;
      double natural(WarshLine line, double s) {
        final markerW = s * 1.3 * _markerBox.width / _markerBox.height;
        var w = 0.0;
        for (final word in line.words) {
          w += _measure(word.text, s).width + s * 0.2;
          if (word.ayahEnd != null) w += markerW + s * 0.2;
        }
        return w - s * 0.2;
      }

      final full = [
        for (final (n, slot) in page.slots.indexed)
          if (slot is WarshLine && !page._endsSurah(n)) natural(slot, base),
      ]..sort();
      var size = base;
      if (full.isNotEmpty) {
        final typical = full[full.length ~/ 2];
        if (typical > avail * 0.94) size *= avail * 0.94 / typical;
      }

      final colours = page._colours();
      final children = <Widget>[];
      final rects = List<Rect>.filled(page.words.length, Rect.zero);
      var wordIndex = 0;
      for (final (n, slot) in page.slots.indexed) {
        final y = top + n * pitch;
        switch (slot) {
          case WarshSurahHeader(:final surahNo):
            final h = (avail / (_headerBox.width / _headerBox.height)).clamp(
              0.0,
              pitch * 0.95,
            );
            final w = h * _headerBox.width / _headerBox.height;
            final left = (width - w) / 2;
            final scale = h / _headerBox.height;
            children.add(
              Positioned(
                left: left,
                top: y + (pitch - h) / 2,
                width: w,
                height: h,
                child: GestureDetector(
                  key: ValueKey('warsh-header-$surahNo'),
                  onTap: onDecorationHit == null
                      ? null
                      : () => onDecorationHit!(
                          MushafTokenHitRect(
                            rect: Rect.fromLTWH(left, y, w, h),
                            sourceTokenId: -surahNo,
                            tokenType: MushafTokenType.otherMarker,
                            canonicalAyahId: null,
                            canonicalWordIndex: null,
                            text: '',
                            surahBanner: surahNo,
                          ),
                        ),
                  child: Stack(
                    children: [
                      Positioned.fill(
                        // (Its dense ornament a little lighter than the
                        // words.)
                        child: SvgPicture.asset(
                          _headerAsset,
                          colorFilter: ColorFilter.mode(
                            ink.withValues(alpha: ink.a * 0.7),
                            BlendMode.srcIn,
                          ),
                        ),
                      ),
                      Positioned(
                        left: _headerSlot.left * scale,
                        top: _headerSlot.top * scale,
                        width: _headerSlot.width * scale,
                        height: _headerSlot.height * scale,
                        child: Center(
                          child: SurahNameCalligraphy(
                            surahNo: surahNo,
                            height: _headerSlot.height * scale * 0.7,
                            maxWidth: _headerSlot.width * scale * 0.9,
                            color: ink,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          case WarshBasmalah():
            final p = _measure(page._basmalah, size);
            children.add(
              Positioned(
                left: (width - p.width) / 2,
                top: y + (pitch - p.height) / 2,
                child: Text(
                  page._basmalah,
                  textDirection: TextDirection.rtl,
                  style: TextStyle(
                    fontFamily: warshFontFamily,
                    decoration: TextDecoration.none,
                    fontSize: size,
                    color: ink,
                  ),
                ),
              ),
            );
          case WarshLine(:final words):
            // This line's size: the page's, smaller if it would overflow.
            final wide = natural(slot, size);
            final lineSize = wide > avail ? size * avail / wide : size;
            final gap = lineSize * 0.2;
            final marker =
                lineSize * 1.3 * _markerBox.width / _markerBox.height;
            final painters = [
              for (final w in words) _measure(w.text, lineSize),
            ];
            var content = 0.0;
            var items = 0;
            for (final (k, w) in words.indexed) {
              content += painters[k].width;
              items++;
              if (w.ayahEnd != null) {
                content += marker;
                items++;
              }
            }
            final used = content + gap * (items - 1);
            // Lines justified, as printed; a surah's short last line, a
            // line of a few words (not stretched into gaps), and the
            // opening pages' (Al-Fatihah, Al-Baqarah's start), centred.
            final justify =
                items > 1 &&
                page.pageNumber > 2 &&
                used >= avail * (page._endsSurah(n) ? 0.75 : 0.6);
            final space = justify ? (avail - content) / (items - 1) : gap;
            var x = justify ? width - margin : (width + used) / 2;
            final placed = <_Placed>[];
            for (final (k, w) in words.indexed) {
              placed.add(
                _Placed.word(wordIndex + k, painters[k], x, painters[k].width),
              );
              x -= painters[k].width + space;
              if (w.ayahEnd case final number?) {
                placed.add(
                  _Placed.marker(w.ref.ayahId ~/ 1000, number, x, marker),
                );
                x -= marker + space;
              }
            }
            for (final item in placed) {
              final left = item.x - item.width;
              if (item.word case final i?) {
                final p = item.painter!;
                final rect = Rect.fromLTWH(
                  left,
                  y + (pitch - p.height) / 2,
                  item.width,
                  p.height,
                );
                rects[i] = rect;
                children.add(
                  _word(i, rect, y, pitch, space, lineSize, colours),
                );
              } else {
                children.add(
                  _marker(item.surah, item.number!, left, y, pitch, marker),
                );
              }
            }
            wordIndex += words.length;
        }
      }
      page._rects = rects;
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onEmptyHit,
        child: ColoredBox(
          color: paper,
          child: SizedBox(
            width: width,
            height: height,
            child: Stack(children: children),
          ),
        ),
      );
    },
  );

  Widget _word(
    int i,
    Rect rect,
    double y,
    double pitch,
    double space,
    double size,
    ({Map<int, Color> band, Map<int, Color> ink}) colours,
  ) {
    final hidden = page._hidden.contains(i);
    final band = colours.band[i];
    final colour = hidden ? Colors.transparent : colours.ink[i] ?? ink;
    final pad = space / 2;
    return Positioned(
      key: ValueKey('warsh-word-$i'),
      left: rect.left - pad,
      top: y,
      width: rect.width + 2 * pad,
      height: pitch,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onWordHit == null ? null : () => onWordHit!(page._hit(i)),
        onLongPress: onWordLongHit == null
            ? null
            : () => onWordLongHit!(page._hit(i)),
        // In a browser, a right-click as a long press.
        onSecondaryTap: kIsWeb && onWordLongHit != null
            ? () => onWordLongHit!(page._hit(i))
            : null,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: band,
            borderRadius: BorderRadius.circular(pitch * 0.12),
          ),
          child: Center(
            child: Text(
              page.words[i].text,
              textDirection: TextDirection.rtl,
              softWrap: false,
              overflow: TextOverflow.visible,
              style: TextStyle(
                fontFamily: warshFontFamily,
                decoration: TextDecoration.none,
                fontSize: size,
                color: colour,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _marker(
    int surah,
    int number,
    double left,
    double y,
    double pitch,
    double width,
  ) {
    final height = width * _markerBox.height / _markerBox.width;
    final scale = height / _markerBox.height;
    const digits = '٠١٢٣٤٥٦٧٨٩';
    final arabic = [for (final d in '$number'.split('')) digits[int.parse(d)]]
        .join();
    final slot = Rect.fromLTWH(
      _markerSlot.left * scale,
      _markerSlot.top * scale,
      _markerSlot.width * scale,
      _markerSlot.height * scale,
    );
    return Positioned(
      key: ValueKey('warsh-ayah-end-$surah:$number'),
      left: left,
      top: y + (pitch - height) / 2,
      width: width,
      height: height,
      child: Stack(
        children: [
          Positioned.fill(
            child: SvgPicture.asset(
              _markerAsset,
              colorFilter: ColorFilter.mode(ink, BlendMode.srcIn),
            ),
          ),
          Positioned.fromRect(
            rect: slot,
            child: FittedBox(
              child: Text(
                arabic,
                textDirection: TextDirection.rtl,
                style: TextStyle(
                  fontFamily: warshFontFamily,
                  decoration: TextDecoration.none,
                  fontSize: slot.height,
                  color: ink,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
