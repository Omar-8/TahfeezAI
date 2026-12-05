import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/data/gunzip.dart';
import '../domain/allah_names.dart';

/// The 99 names, bundled (built by tool/names99/build_names99.py from
/// Wikipedia's lists, CC BY-SA 4.0).
const kAllahNamesAsset = 'assets/names99/names99.json.gz';

AllahNames _parse(String raw) =>
    AllahNames.fromJson(jsonDecode(raw) as Map<String, Object?>);

/// The names, read once (off the main isolate).
final allahNamesProvider = FutureProvider<AllahNames>((ref) async {
  final data = await rootBundle.load(kAllahNamesAsset);
  final raw = await gunzipText(data.buffer.asUint8List());
  return compute(_parse, raw);
});
