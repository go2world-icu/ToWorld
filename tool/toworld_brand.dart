import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/xboard/l10n/brand_message.dart';

export 'package:fl_clash/xboard/l10n/brand_message.dart';

Iterable<File> get catalogs => Directory(
  'lib/xboard/l10n/arb',
).listSync().whereType<File>().where((file) => file.path.endsWith('.arb'));

Iterable<String> unbrandedMessages(File file) sync* {
  final data = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
  for (final MapEntry(:key, :value) in data.entries) {
    if (!key.startsWith('@') &&
        value is String &&
        brandMessage(value) != value) {
      yield '${file.path} → $key';
    }
  }
}

void main() {
  final entry = RegExp(
    r'^(\s*"[^@"][^"]*"\s*:\s*)("(?:[^"\\]|\\.)*")',
    multiLine: true,
  );
  for (final file in catalogs) {
    final before = file.readAsStringSync();
    final after = before.replaceAllMapped(entry, (match) {
      final value = jsonDecode(match[2]!) as String;
      final branded = brandMessage(value);
      return branded == value ? match[0]! : '${match[1]}${jsonEncode(branded)}';
    });
    if (after != before) file.writeAsStringSync(after);
    for (final issue in unbrandedMessages(file)) {
      stderr.writeln(issue);
      exitCode = 1;
    }
  }
}
