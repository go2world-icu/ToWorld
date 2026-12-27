import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:fl_clash/common/app_localizations.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/xboard/l10n/brand_message.dart';
import 'package:fl_clash/xboard/l10n/member_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

String _path(File file) => file.path.replaceAll('\\', '/');

Iterable<File> _files(String root) =>
    Directory(root).listSync(recursive: true).whereType<File>();

String _blob(File file) {
  final bytes = utf8.encode(file.readAsStringSync().replaceAll('\r\n', '\n'));
  return sha1.convert([
    ...utf8.encode('blob ${bytes.length}\u0000'),
    ...bytes,
  ]).toString();
}

void main() {
  test(
    'upstream catalogs, config and generated translations match the merge',
    () {
      final manifest = File('test/lint/upstream_l10n.tree').readAsLinesSync();
      final expected = {
        for (final row in manifest)
          row.split('\t').last: row.split('\t').first.split(' ').last,
      };
      final actual = {
        for (final file in [
          File('l10n.yaml'),
          ..._files('arb'),
          ..._files('lib/l10n'),
        ])
          _path(file): _blob(file),
      };
      expect(actual.keys, unorderedEquals(expected.keys));
      for (final entry in expected.entries) {
        expect(
          actual[entry.key],
          entry.value,
          reason:
              '${entry.key} must match upstream. Put fork messages in lib/xboard/l10n/.',
        );
      }
    },
  );

  test('shared widgets do not reference panel translations', () {
    for (final root in ['lib/views', 'lib/pages', 'lib/widgets', 'lib/ui']) {
      for (final file in _files(root).where((f) => f.path.endsWith('.dart'))) {
        expect(
          file.readAsStringSync(),
          isNot(
            matches(RegExp(r'xboard/|\bxboardL10n\b|\.iosMemberStrings\b')),
          ),
          reason: 'Adapt ${file.path} inside lib/xboard/',
        );
      }
    }
  });

  test(
    'XBoard covers all branded messages without changing arguments',
    () async {
      final overrides = File(
        'lib/xboard/l10n/member_localizations.dart',
      ).readAsStringSync();
      for (final locale in AppLocalizations.supportedLocales) {
        final original = lookupAppLocalizations(locale);
        final member = lookupMemberLocalizations(locale);
        final catalog = File('arb/intl_${locale.languageCode}.arb');
        final messages =
            jsonDecode(catalog.readAsStringSync()) as Map<String, dynamic>;
        for (final MapEntry(:key, :value) in messages.entries) {
          if (key.startsWith('@') ||
              value is! String ||
              brandMessage(value) == value) {
            continue;
          }
          expect(
            overrides,
            contains('super.$key'),
            reason: '${catalog.path} → $key',
          );
        }
        expect(original.mitmInstallSystemCaTip, contains('FlClash MITM CA'));
        expect(member.mitmInstallSystemCaTip, contains('$brand MITM CA'));
        expect(
          member.mitmRemoveSystemCertificateTip,
          contains('$brand MITM CA'),
        );
        const name = 'FlClash user CA';
        expect(member.mitmOldSystemCertificateLeftTip(name), contains(name));
        expect(
          member.mitmOldSystemCertificateLeftTip(name),
          contains('$brand MITM CA'),
        );
        expect(member.coreBlockedByPolicyTip(7), contains('FlClashCore.exe'));
        expect(
          member.tailnetSuspendedDesc,
          brandMessage(original.tailnetSuspendedDesc),
        );
        expect(
          member.updateInstallPermissionDesc,
          brandMessage(original.updateInstallPermissionDesc),
        );
      }
      expect(
        File('lib/xboard/startup.dart').readAsStringSync(),
        contains('appLocalizationLookup = lookupMemberLocalizations;'),
      );
      final previousLookup = appLocalizationLookup;
      appLocalizationLookup = lookupMemberLocalizations;
      addTearDown(() => appLocalizationLookup = previousLookup);
      final previous = currentAppLocalizations.localeName;
      addTearDown(() => loadAppLocalizations(getLocaleForString(previous)!));
      final loaded = await appLocalizationsDelegate.load(
        AppLocalizations.supportedLocales.first,
      );
      expect(loaded.mitmInstallSystemCaTip, contains('$brand MITM CA'));
      expect(
        currentAppLocalizations.mitmInstallSystemCaTip,
        loaded.mitmInstallSystemCaTip,
      );
    },
  );
}
