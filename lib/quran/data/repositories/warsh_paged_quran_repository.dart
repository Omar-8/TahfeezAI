import '../../application/riwayah.dart';
import '../../application/warsh_pages.dart';
import '../../domain/models/ayah_models.dart';
import '../../domain/models/mushaf_models.dart';
import '../../domain/models/quran_refs.dart';
import '../../domain/models/mushaf_token_models.dart';
import 'drift_quran_repository.dart';

/// The Quran read in Warsh: the app's ayahs and words ([DriftQuranRepository])
/// with Warsh's text on them ([RiwayahText]: every screen showing an ayah's
/// words — its sheet, sharing, bookmarks, a word's pop-up — shows Warsh's),
/// paged as the Warsh mushaf is ([WarshPages]) — which page an ayah is on, a
/// page's lines and words (its title, its translations), its juz and hizbs.
/// Warsh's pages are 604 too. The search index keeps the app's own text
/// ([getAllWordsForScript]).
class WarshPagedQuranRepository extends DriftQuranRepository {
  WarshPagedQuranRepository(super.db, this._pages, {this.text});

  final Future<WarshPages> Function() _pages;

  /// Warsh's text over the app's words; `null`: the app's own.
  final Future<RiwayahText?> Function()? text;

  /// [words] with Warsh's text — without the words Warsh does not have.
  Future<List<AyahWord>> _warsh(List<AyahWord> words) async {
    final riwayah = await text?.call();
    if (riwayah == null) return words;
    return [
      for (final w in words)
        if (riwayah.ayahs[w.ayahId]?.words case final ws?
            when w.wordIndex < ws.length && ws[w.wordIndex].isNotEmpty)
          w.copyWith(text: ws[w.wordIndex]),
    ];
  }

  @override
  Future<List<AyahWord>> getWordsForAyah(
    int ayahId, {
    required String scriptCode,
  }) async =>
      _warsh(await super.getWordsForAyah(ayahId, scriptCode: scriptCode));

  @override
  Future<List<AyahWithWords>> getVerseRangeWithWords(
    VerseRangeRef range, {
    required String scriptCode,
  }) async => [
    for (final a in await super.getVerseRangeWithWords(
      range,
      scriptCode: scriptCode,
    ))
      a.copyWith(words: await _warsh(a.words)),
  ];

  /// A page's token ids: distinct across the mushaf.
  static int _tokenId(int pageNumber, int index) => pageNumber * 1000 + index;

  @override
  Future<int?> getPageForAyah({
    required int mushafId,
    required int ayahId,
  }) async => (await _pages()).ayahPages[ayahId];

  @override
  Future<Map<int, int>> getAyahPages({required int mushafId}) async =>
      (await _pages()).ayahPages;

  @override
  Future<int?> getJuzForPage({
    required int mushafId,
    required int pageNumber,
  }) async {
    final pages = await _pages();
    if (pageNumber < 1 || pageNumber > pages.pageCount) return null;
    return pages.juzOf(pageNumber);
  }

  @override
  Future<List<int>> getHizbsForPage({
    required int mushafId,
    required int pageNumber,
  }) async {
    final pages = await _pages();
    if (pageNumber < 1 || pageNumber > pages.pageCount) return const [];
    return pages.hizbsOf(pageNumber);
  }

  @override
  Future<List<MushafLine>> getPageLines({
    required int mushafId,
    required int pageNumber,
  }) async {
    final pages = await _pages();
    if (pageNumber < 1 || pageNumber > pages.pageCount) return const [];
    final lines = <MushafLine>[];
    var token = 0;
    for (final (n, slot) in pages.page(pageNumber).indexed) {
      final base = MushafLine(
        mushafId: mushafId,
        pageNumber: pageNumber,
        lineNumber: n + 1,
        lineType: MushafLineType.quranText,
        isCentered: false,
      );
      lines.add(switch (slot) {
        WarshSurahHeader(:final surahNo) => base.copyWith(
          lineType: MushafLineType.surahHeader,
          isCentered: true,
          surahNo: surahNo,
        ),
        WarshBasmalah() => base.copyWith(
          lineType: MushafLineType.bismillah,
          isCentered: true,
        ),
        WarshLine(:final words) => base.copyWith(
          firstTokenId: _tokenId(pageNumber, token),
          lastTokenId: _tokenId(pageNumber, (token += _tokensOf(words)) - 1),
        ),
      });
    }
    return lines;
  }

  static int _tokensOf(List<WarshWord> words) =>
      words.length + words.where((w) => w.ayahEnd != null).length;

  @override
  Future<List<MushafToken>> getPageTokens({
    required int mushafId,
    required int pageNumber,
  }) async {
    final pages = await _pages();
    if (pageNumber < 1 || pageNumber > pages.pageCount) return const [];
    final tokens = <MushafToken>[];
    for (final word in pages.wordsOn(pageNumber)) {
      final i = tokens.length;
      tokens.add(
        MushafToken(
          mushafId: mushafId,
          sourceTokenId: _tokenId(pageNumber, i),
          sequenceIndex: _tokenId(pageNumber, i),
          tokenType: MushafTokenType.quranWord,
          displayText: word.text,
          surahNumber: word.ref.ayahId ~/ 1000,
          ayahNumber: word.ref.ayahId % 1000,
          canonicalAyahId: word.ref.ayahId,
          canonicalWordIndex: word.ref.wordIndex,
        ),
      );
      if (word.ayahEnd case final end?) {
        final j = tokens.length;
        tokens.add(
          MushafToken(
            mushafId: mushafId,
            sourceTokenId: _tokenId(pageNumber, j),
            sequenceIndex: _tokenId(pageNumber, j),
            tokenType: MushafTokenType.ayahMarker,
            displayText: '$end',
            surahNumber: word.ref.ayahId ~/ 1000,
            ayahNumber: end,
          ),
        );
      }
    }
    return tokens;
  }
}
