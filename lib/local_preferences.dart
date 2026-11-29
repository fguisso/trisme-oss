import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

abstract interface class LocalPreferences {
  String? getString(String key);
  Future<bool> setString(String key, String value);
  Future<bool> remove(String key);
}

class SharedLocalPreferences implements LocalPreferences {
  final SharedPreferences _preferences;
  SharedLocalPreferences(this._preferences);

  @override
  String? getString(String key) => _preferences.getString(key);
  @override
  Future<bool> setString(String key, String value) =>
      _preferences.setString(key, value);
  @override
  Future<bool> remove(String key) => _preferences.remove(key);
}

/// Keeps values in a file under Application Support.
///
/// iOS has no per-key backup exclusion for NSUserDefaults, while AppDelegate
/// excludes Application Support from device backups.
class FileLocalPreferences implements LocalPreferences {
  final File _file;
  final Map<String, String> _values;
  Future<bool> _lastWrite = Future.value(true);

  FileLocalPreferences._(this._file, this._values);

  static Future<FileLocalPreferences> open([Directory? directory]) async {
    final parent = directory ?? await getApplicationSupportDirectory();
    await parent.create(recursive: true);
    final file = File('${parent.path}/local-preferences.json');
    return FileLocalPreferences._(file, await _read(file));
  }

  static Future<Map<String, String>> _read(File file) async {
    if (!await file.exists()) return {};
    try {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is Map<String, dynamic>) {
        return {
          for (final entry in decoded.entries)
            if (entry.value is String) entry.key: entry.value as String,
        };
      }
    } on FormatException {
      // A damaged local cache must not prevent the app from starting.
    }
    return {};
  }

  @override
  String? getString(String key) => _values[key];

  @override
  Future<bool> setString(String key, String value) {
    _values[key] = value;
    return _write();
  }

  @override
  Future<bool> remove(String key) {
    _values.remove(key);
    return _write();
  }

  Future<bool> _write() =>
      _lastWrite = _lastWrite.then((_) => _replaceFile());

  Future<bool> _replaceFile() async {
    try {
      final temporary = File('${_file.path}.tmp');
      await temporary.writeAsString(jsonEncode(_values), flush: true);
      await temporary.rename(_file.path);
      return true;
    } on FileSystemException {
      return false;
    }
  }
}
