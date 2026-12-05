import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/storage/storage_providers.dart';
import 'meaning_defaults.dart';

part 'tafsir_selection_controller.g.dart';

const _activeTafsirIdPrefKey = 'tafsir.active_id';
const _tafsirTextScalePrefKey = 'tafsir.text_scale';

/// The tafsirs shown under each ayah, in the order they were chosen; empty
/// for none. Several at once since 2026-12-05 (owner) — at first one only
/// (`docs/reference/13_TRANSLATION_TAFSIR_SPEC.md` §5).
///
/// Stored comma-joined under the key the single choice used, so that choice
/// is read back as a list of one; '' is a chosen "none".
@Riverpod(keepAlive: true)
class TafsirSelectionController extends _$TafsirSelectionController {
  @override
  List<String> build() {
    _restored = _restore();
    // Until a choice is made: the default for the user's language.
    return [?defaultTafsirId(meaningLanguage(ref))];
  }

  late Future<void> _restored;

  /// Done once the stored choice is read.
  Future<void> get restored => _restored;

  /// The app's language changed from [from] to [to]: each tafsir in [from]
  /// (or [from]'s default) becomes [to]'s default; one in another language
  /// stays, and so does none.
  Future<void> follow(String from, String to) async {
    await _restored;
    if (!ref.mounted) return;
    final next = defaultTafsirId(to);
    final changed = <String>[
      for (final id in state)
        if (id.split('-').first == from || id == defaultTafsirId(from))
          ?next
        else
          id,
    ];
    final unique = [
      ...{...changed},
    ];
    if (!_same(unique, state)) await _persist(unique);
  }

  static bool _same(List<String> a, List<String> b) =>
      a.length == b.length &&
      [for (var i = 0; i < a.length; i++) a[i] == b[i]].every((x) => x);

  Future<void> _restore() async {
    final stored = await ref
        .read(browserStorageProvider)
        .getString(_activeTafsirIdPrefKey);
    if (stored == null || !ref.mounted) return;
    final chosen = stored.isEmpty ? const <String>[] : stored.split(',');
    if (!_same(chosen, state)) state = chosen;
  }

  Future<void> _persist(List<String> ids) async {
    state = ids;
    await ref
        .read(browserStorageProvider)
        .setString(_activeTafsirIdPrefKey, ids.join(','));
  }

  /// Only [tafsirId], or none for `null` (kept as a choice, unlike never
  /// choosing).
  Future<void> select(String? tafsirId) => _persist([?tafsirId]);

  /// [tafsirId] added after the others, or taken away.
  Future<void> toggle(String tafsirId) => state.contains(tafsirId)
      ? remove(tafsirId)
      : _persist([...state, tafsirId]);

  /// [tafsirId] no longer shown (the others stay).
  Future<void> remove(String tafsirId) async {
    if (!state.contains(tafsirId)) return;
    await _persist([...state]..remove(tafsirId));
  }
}

/// The tafsir reader's text-size multiplier — this milestone's "adjustable
/// text size" requirement. `1.0` is the base size; the tafsir reader screen
/// multiplies its body text style by this value.
@Riverpod(keepAlive: true)
class TafsirTextScaleController extends _$TafsirTextScaleController {
  @override
  double build() {
    _restore();
    return 1.0;
  }

  Future<void> _restore() async {
    final stored = await ref
        .read(browserStorageProvider)
        .getString(_tafsirTextScalePrefKey);
    final parsed = stored == null ? null : double.tryParse(stored);
    if (parsed != null && parsed != state) {
      state = parsed;
    }
  }

  Future<void> setScale(double scale) async {
    state = scale;
    await ref
        .read(browserStorageProvider)
        .setString(_tafsirTextScalePrefKey, scale.toString());
  }
}
