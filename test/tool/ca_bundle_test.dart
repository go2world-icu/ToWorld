import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../../tool/ca_bundle.dart' as ca;

final _bundle = Uint8List.fromList(
  utf8.encode('-----BEGIN CERTIFICATE-----\nMIIB\n-----END CERTIFICATE-----\n'),
);

Directory _fixture() {
  final root = Directory.systemTemp.createTempSync('ca_bundle_test_');
  final workflow = File(p.join(root.path, ca.caBundleWorkflow));
  workflow.parent.createSync(recursive: true);
  workflow.writeAsStringSync(
    'env:\n  CA_BUNDLE: test.pem\n  CA_BUNDLE_SHA256: ${ca.sha256Hex(_bundle)}\n',
  );
  final bundle = File(p.join(root.path, ca.caBundleAsset));
  bundle.parent.createSync(recursive: true);
  bundle.writeAsBytesSync(const []);
  final cache = File(p.join(root.path, '.dart_tool/ca_bundle/test.pem'));
  cache.parent.createSync(recursive: true);
  cache.writeAsBytesSync(_bundle);
  return root;
}

Uint8List _zipBytes(Map<String, List<int>> entries) {
  final archive = Archive();
  for (final MapEntry(:key, :value) in entries.entries) {
    archive.addFile(ArchiveFile.bytes(key, value));
  }
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

void main() {
  test('the repository pins the documented CA bundle everywhere', () {
    final root = Directory.current;
    final pins = ca.loadCaBundlePins(root);
    expect(pins.name, 'cacert-2026-09-25.pem');
    expect(
      pins.sha256,
      'a41b5d356aea97a529fe27e0f7316d2f9d946d75927476cf9cf1b90637d00505',
    );
    final iosBuild = File('concord/tools/ios/build.sh').readAsStringSync();
    expect(iosBuild, contains('cacert-2026-09-25.pem'));
    expect(iosBuild, contains(pins.sha256));
    final workspaceWorkflow = File(
      '.github/workflows/build.yaml',
    ).readAsStringSync();
    final iosWorkflow = File(
      '.github/workflows/build-ios-fastlane.yaml',
    ).readAsStringSync();
    for (final workflow in [workspaceWorkflow, iosWorkflow]) {
      expect(workflow, contains(r'https://curl.se/ca/$CA_BUNDLE'));
      expect(workflow, contains(r'$CA_BUNDLE_SHA256'));
    }
    expect(
      File('pubspec.yaml').readAsStringSync(),
      contains('- concord/assets/ca-certificates.crt'),
    );
    expect(
      File('concord/crates/engine/src/trust.rs').readAsStringSync(),
      contains('include_bytes!("../../../assets/ca-certificates.crt")'),
    );
  });

  test('the checkout is either the empty placeholder or the pinned bundle', () {
    final file = File(ca.caBundleAsset);
    if (file.lengthSync() == 0) return;
    final pins = ca.loadCaBundlePins(Directory.current);
    expect(ca.verifyBundleBytes(file.readAsBytesSync(), pins), greaterThan(0));
  });

  test('bundle verification rejects empty, corrupt and non-PEM bytes', () {
    final pins = ca.CaBundlePins(
      name: 'test.pem',
      sha256: ca.sha256Hex(_bundle),
    );
    expect(ca.verifyBundleBytes(_bundle, pins), 1);
    expect(
      () => ca.verifyBundleBytes(Uint8List(0), pins),
      throwsA(isA<ca.CaBundleException>()),
    );
    expect(
      () => ca.verifyBundleBytes(utf8.encode('wrong'), pins),
      throwsA(isA<ca.CaBundleException>()),
    );
  });

  test('containsBundle requires the complete pinned byte sequence', () {
    expect(
      ca.containsBundle(utf8.encode('x${utf8.decode(_bundle)}y'), _bundle),
      isTrue,
    );
    expect(
      ca.containsBundle(
        utf8.encode(utf8.decode(_bundle).replaceAll('MIIB', 'MIIA')),
        _bundle,
      ),
      isFalse,
    );
  });

  test(
    'leases keep the bundle through nested builds and then restore it',
    () async {
      final root = _fixture();
      addTearDown(() => root.deleteSync(recursive: true));
      final bundle = File(p.join(root.path, ca.caBundleAsset));
      expect(await ca.ensureCaBundle(root, token: 'outer'), isTrue);
      expect(await ca.ensureCaBundle(root, token: 'inner'), isFalse);
      expect(bundle.readAsBytesSync(), _bundle);
      expect(await ca.restoreCaBundle(root, token: 'inner'), isFalse);
      expect(bundle.lengthSync(), greaterThan(0));
      expect(await ca.restoreCaBundle(root, token: 'outer'), isTrue);
      expect(bundle.lengthSync(), 0);
    },
  );

  test('a pre-populated bundle is verified but never truncated', () async {
    final root = _fixture();
    addTearDown(() => root.deleteSync(recursive: true));
    final bundle = File(p.join(root.path, ca.caBundleAsset));
    bundle.writeAsBytesSync(_bundle);
    expect(await ca.ensureCaBundle(root, token: 'ci'), isFalse);
    expect(await ca.restoreCaBundle(root, token: 'ci'), isFalse);
    expect(bundle.readAsBytesSync(), _bundle);
  });

  test(
    'APK verification checks every Core ABI and the Flutter asset',
    () async {
      final root = _fixture();
      addTearDown(() => root.deleteSync(recursive: true));
      final valid = File(p.join(root.path, 'valid.apk'))
        ..writeAsBytesSync(
          _zipBytes({
            'lib/arm64-v8a/libconcord.so': [1, 2, ..._bundle, 3, 4],
            'lib/x86_64/libconcord.so': [5, ..._bundle, 6],
            'assets/flutter_assets/concord/assets/ca-certificates.crt': _bundle,
          }),
        );
      expect(await ca.verifyApkCaBundle(valid, _bundle), hasLength(3));
      final bad = File(p.join(root.path, 'bad.apk'))
        ..writeAsBytesSync(
          _zipBytes({
            'lib/arm64-v8a/libconcord.so': [1, 2, 3],
            'assets/flutter_assets/concord/assets/ca-certificates.crt': _bundle,
          }),
        );
      await expectLater(
        ca.verifyApkCaBundle(bad, _bundle),
        throwsA(isA<ca.CaBundleException>()),
      );
    },
  );

  test(
    'IPA and iOS app verification check PacketTunnel and the App asset',
    () async {
      final root = _fixture();
      addTearDown(() => root.deleteSync(recursive: true));
      final app = Directory(p.join(root.path, 'Runner.app'));
      final binary = File(
        p.join(app.path, 'PlugIns/PacketTunnel.appex/PacketTunnel'),
      );
      binary.parent.createSync(recursive: true);
      binary.writeAsBytesSync([..._bundle, 9]);
      final asset = File(
        p.join(
          app.path,
          'Frameworks/App.framework/flutter_assets/concord/assets/ca-certificates.crt',
        ),
      );
      asset.parent.createSync(recursive: true);
      asset.writeAsBytesSync(_bundle);
      await ca.verifyIosAppCaBundle(app, _bundle);

      final ipa = File(p.join(root.path, 'Runner.ipa'))
        ..writeAsBytesSync(
          _zipBytes({
            'Payload/Runner.app/PlugIns/PacketTunnel.appex/PacketTunnel': [
              0,
              ..._bundle,
              9,
            ],
            'Payload/Runner.app/Frameworks/App.framework/flutter_assets/concord/assets/ca-certificates.crt':
                _bundle,
          }),
        );
      await ca.verifyIpaCaBundle(ipa, _bundle);
      asset.writeAsBytesSync(utf8.encode('wrong'));
      await expectLater(
        ca.verifyIosAppCaBundle(app, _bundle),
        throwsA(isA<ca.CaBundleException>()),
      );
    },
  );

  test('all build entry points install the CA guard', () {
    final ios = File('ios/scripts/build_ios.sh').readAsStringSync();
    expect(ios, contains('dart tool/ca_bundle.dart ensure --token'));
    expect(ios, contains('dart tool/ca_bundle.dart restore --token'));
    expect(ios, contains('dart tool/ca_bundle.dart inspect'));
    expect(ios, contains('profile'));

    final android = File('android/build.gradle.kts').readAsStringSync();
    expect(android, contains('tool/ca_bundle.dart'));
    expect(android, contains('"ensure"'));
    expect(android, contains('"restore"'));

    final desktop = File(
      'plugins/setup/setup_hooks/lib/src/core_builder.dart',
    ).readAsStringSync();
    expect(desktop, contains("'ca_bundle.dart'"));
    expect(desktop, contains('_ensureCaBundle'));

    final package = File('tool/package.dart').readAsStringSync();
    expect(package, contains('CaBundleLease.acquire'));
    expect(package, contains('verifyApkCaBundle'));
    expect(package, contains('verifyArtifactContainsBundle'));

    final release = File(
      'tool/distribution/release_tools.py',
    ).readAsStringSync();
    expect(release, contains('def verify_ios_ca'));
    expect(release, contains('def verify_ipa_ca'));
  });
}
