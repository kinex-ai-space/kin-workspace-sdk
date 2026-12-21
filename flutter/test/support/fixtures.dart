import 'dart:convert';
import 'dart:io';

// Fixtures shared with the TS SDK live in the repo's contract/ folder.
// `flutter test` runs from the package root (flutter/).
Object? _load(String file) =>
    jsonDecode(File('../contract/fixtures/$file').readAsStringSync());

List<Map<String, Object?>> loadCases(String file) =>
    (_load(file) as List).cast<Map<String, Object?>>();

Map<String, Object?> loadObject(String file) =>
    (_load(file) as Map).cast<String, Object?>();
