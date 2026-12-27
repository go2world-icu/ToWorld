import 'dart:io';

import 'package:fl_clash/common/constant.dart';
import 'package:fl_clash/common/mitm_trust.dart';
import 'package:fl_clash/common/release_asset.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../tool/toworld_brand.dart';

String _read(String path) => File(path).readAsStringSync();

void main() {
  test('the branding tool writes only member catalogs', () {
    expect(brand, 'ToWorld');
    expect(appName, brand);
    final files = catalogs.toList();
    expect(files, isNotEmpty);
    for (final file in files) {
      expect(
        file.path.replaceAll('\\', '/'),
        startsWith('lib/xboard/l10n/arb/'),
      );
    }
    expect(
      files.expand(unbrandedMessages),
      isEmpty,
      reason:
          'Run dart tool/toworld_brand.dart and bash tool/generate_xboard_l10n.sh',
    );
  });

  test('display names change without rewriting system identifiers or URLs', () {
    const identifiers =
        'FlClashCore FlClashCore.exe FlClashHelperService '
        'FlClashHelperService.exe FlClash.lock '
        'https://example.org/FlClash';
    expect(brandMessage('启动FlClash。 $identifiers'), '启动ToWorld。 $identifiers');
    expect(brandMessage('Open ToWorld'), 'Open ToWorld');
  });

  test('MITM roots, exports and installation labels carry the brand', () {
    expect(brandMessage('FlClash MITM CA'), '$brand MITM CA');
    expect(mitmCertificateFileName, '$brand CA.crt');
    expect(LinuxMitmTrustStore.nickname, '$brand MITM CA');
    expect(
      _read('android/app/src/main/assets/mitm_ca/module.prop').split('\n'),
      contains('name=$brand MITM CA'),
    );
    expect(
      _read('build_config.yaml').split('\n'),
      contains('product_name: $brand'),
    );
    expect(
      _read('.cargo/config.toml').split('\n'),
      contains('CONCORD_PRODUCT_NAME = "$brand"'),
    );
    expect(
      _read('plugins/setup/setup_hooks/lib/src/dist.dart'),
      contains("'CONCORD_PRODUCT_NAME': config.productName"),
    );
    expect(
      _read('android/core/build.gradle.kts'),
      contains('environment("CONCORD_PRODUCT_NAME", productName.get())'),
    );
    expect(
      _read('concord/crates/common/src/lib.rs'),
      contains('option_env!("CONCORD_PRODUCT_NAME")'),
    );
    expect(
      _read('concord/crates/mitm/src/ca.rs'),
      contains('"{PRODUCT_NAME} CA '),
    );
    final iosCertificate = _read('lib/xboard/ios_certificate.dart');
    expect(iosCertificate, contains(r'$appName MITM CA'));
    expect(iosCertificate, contains(r'$appName CA.cer'));
    expect(
      _read('ios/Runner/Channels/CertificateActions.swift'),
      contains('CFBundleDisplayName'),
    );
  });

  test('release names and update sources use the fork brand', () {
    expect(repository, 'go2world-icu/$brand');
    expect(releaseFilePrefix, brand);
    expect(releaseChecksumsName('1.0.0'), '$brand-1.0.0-SHA256SUMS');
    for (final os in ReleaseOs.values) {
      expect(
        releaseAssetName(
          version: '1.0.0',
          os: os,
          arch: ReleaseArch.arm64,
          extension: 'zip',
        ),
        '$brand-1.0.0-${os.name}-arm64.zip',
      );
    }
    expect(
      _read('.github/workflows/build-ios-fastlane.yaml'),
      contains('dist/$brand-\${RELEASE_TAG#v}-ios-arm64.ipa'),
    );
    final ios = _read('tool/distribution/release_tools.py');
    expect(ios, contains("'$brand-{label}-ios-arm64.ipa'"));
    expect(ios, contains("'$brand-ios-arm64-unsigned.zip'"));
    for (final path in [
      '.github/workflows/build.yaml',
      '.github/workflows/publish-cos.yaml',
      '.github/workflows/sync-gitee-gitcode.yaml',
      '.github/release_template.md',
      '.github/homebrew_cask_template.rb',
      'site/assets/shared.js',
      'tool/distribution/release_tools.py',
    ]) {
      expect(_read(path), contains(repository), reason: path);
      expect(
        _read(path),
        isNot(contains('go2world-icu/FlClash')),
        reason: path,
      );
    }
  });

  test('desktop app names and launchers use the fork name', () {
    expect(
      _read('lib/common/constant.dart'),
      contains("const appName = '$brand';"),
    );
    expect(_read('lib/common/protocol.dart'), contains('Name=\$appName'));

    final appInfo = _read('macos/Runner/Configs/AppInfo.xcconfig');
    expect(appInfo, contains('PRODUCT_NAME = $brand\n'));
    final project = _read('macos/Runner.xcodeproj/project.pbxproj');
    expect('PRODUCT_NAME = $brand;'.allMatches(project).length, 3);
    expect(project, contains('path = $brand.app;'));
    expect(
      'INFOPLIST_KEY_CFBundleDisplayName = $brand;'.allMatches(project).length,
      3,
    );
    expect(
      _read('macos/Runner.xcodeproj/xcshareddata/xcschemes/Runner.xcscheme'),
      contains('BuildableName = "$brand.app"'),
    );

    final windowsCmake = _read('windows/CMakeLists.txt');
    expect(windowsCmake, contains('project($brand '));
    expect(windowsCmake, contains('set(BINARY_NAME "$brand")'));
    final runner = _read('windows/runner/Runner.rc');
    expect(runner, contains('"FileDescription", "$brand"'));
    expect(runner, contains('"ProductName", "$brand"'));
    expect(runner, contains('"OriginalFilename", "$brand.exe"'));
    expect(
      _read('windows/runner/main.cpp'),
      contains('window.Create(L"$brand"'),
    );
    final windowsPackaging = _read('windows/packaging/exe/make_config.yaml');
    expect(windowsPackaging, contains('app_name: $brand'));
    expect(windowsPackaging, contains('display_name: $brand'));
    expect(windowsPackaging, contains('executable_name: $brand.exe'));
    expect(windowsPackaging, contains('output_base_file_name: $brand.exe'));

    expect(
      _read('linux/CMakeLists.txt'),
      contains('set(BINARY_NAME "$brand")'),
    );
    expect(
      '"$brand"'.allMatches(_read('linux/runner/my_application.cc')).length,
      2,
    );
    for (final format in ['deb', 'rpm', 'appimage']) {
      final config = _read('linux/packaging/$format/make_config.yaml');
      expect(config, contains('display_name: $brand'), reason: format);
      expect(config, contains('generic_name: $brand'), reason: format);
    }
  });

  test('iOS bundle and VPN display the fork name', () {
    final plist = _read('ios/Runner/Info.plist');
    for (final key in ['CFBundleDisplayName', 'CFBundleName']) {
      expect(
        plist,
        matches(RegExp('<key>$key</key>\\s*<string>$brand</string>')),
        reason: key,
      );
    }
    final channel = _read('ios/Runner/Channels/ServiceChannel.swift');
    expect(channel, contains('forInfoDictionaryKey: "CFBundleDisplayName"'));
    expect(channel, contains('?? "$brand"'));
    expect(
      channel,
      contains('manager.localizedDescription = Self.displayName'),
    );
  });

  test('Android launchers and locale overrides share the fork name', () {
    final manifest = _read('android/app/src/main/AndroidManifest.xml');
    expect(manifest, contains('android:label="@string/app_name"'));
    expect(manifest, isNot(contains('android:label="FlClash"')));
    expect(
      _read('android/common/src/main/res/values/strings.xml'),
      contains('<string name="app_name">$brand</string>'),
    );
    for (final module in ['app', 'common']) {
      for (final file in Directory(
        'android/$module/src',
      ).listSync(recursive: true).whereType<File>()) {
        if (!file.path.endsWith('.xml')) continue;
        final source = file.readAsStringSync();
        for (final match in RegExp(
          r'<string\b[^>]*name="app_name"[^>]*>([^<]*)</string>',
        ).allMatches(source)) {
          expect(match[1], brand, reason: file.path);
        }
      }
    }
  });
}
