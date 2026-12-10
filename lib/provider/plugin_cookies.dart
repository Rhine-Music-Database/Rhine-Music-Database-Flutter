// [file] plugin_cookies.dart - 区块索引: [decode-plugin-secrets]
import 'dart:convert';

// [decode-plugin-secrets] decodePluginSecrets
Map<String, Object?> decodePluginSecrets(String raw) {
  if (raw.isEmpty) return <String, Object?>{};
  try {
    final Object? decoded = jsonDecode(raw);
    if (decoded is Map<String, Object?>) return decoded;
  } on FormatException {
    // A damaged session can be recreated by logging in again.
  }
  return <String, Object?>{};
}

/// Decodes the shared plugin session, including the old Set-Cookie list.
Map<String, String> decodePluginCookies(String raw) {
  if (raw.isEmpty) {
    return const <String, String>{};
  }
  try {
    final Object? decoded = jsonDecode(raw);
    if (decoded is Map) {
      return <String, String>{
        for (final MapEntry<Object?, Object?> entry in decoded.entries)
          '${entry.key}': '${entry.value}',
      };
    }
    if (decoded is List) {
      // 兼容早期版本写下的 `Set-Cookie` 行数组：解析成 `name -> value`。
      final Map<String, String> jar = <String, String>{};
      for (final Object? line in decoded) {
        final RegExpMatch? match = RegExp(r'^\s*([^=;]+)=([^;]*)')
            .firstMatch('$line');
        if (match == null) {
          continue;
        }
        final String name = match.group(1)!.trim();
        if ('$line'.toLowerCase().contains('max-age=0')) {
          jar.remove(name);
        } else {
          jar[name] = match.group(2) ?? '';
        }
      }
      return jar;
    }
  } on FormatException {
    return const <String, String>{};
  }
  return const <String, String>{};
}
