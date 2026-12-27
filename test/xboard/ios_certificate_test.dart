import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:fl_clash/common/constant.dart';
import 'package:fl_clash/common/mitm_trust.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/xboard/ios_certificate.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xml/xml.dart';

const _channel = MethodChannel('com.follow.clash/app');

const _pem = '''-----BEGIN CERTIFICATE-----
MIIBxjCCAW2gAwIBAgIUE7mKNCkR6iuATGzZPqCqjJNFbKswCgYIKoZIzj0EAwIw
MDEQMA4GA1UECgwHRmxDbGFzaDEcMBoGA1UEAwwTRmxDbGFzaCBDQSBURVNUMDAw
MTAgFw0yNjEwMjQxNjUzMTRaGA8yMTI2MDkzMDE2NTMxNFowMDEQMA4GA1UECgwH
RmxDbGFzaDEcMBoGA1UEAwwTRmxDbGFzaCBDQSBURVNUMDAwMTBZMBMGByqGSM49
AgEGCCqGSM49AwEHA0IABNn15sIzPbxvIn77jfHEL4v74KwWE39G7UhONuQavnNQ
Z8ozH+LJNXhfZ6E990ijPShyDUPcbGz8IUs0FkW46qWjYzBhMB0GA1UdDgQWBBTB
xMV0LGSPvHhH2n4Mg4I8o7ZSYjAfBgNVHSMEGDAWgBTBxMV0LGSPvHhH2n4Mg4I8
o7ZSYjAPBgNVHRMBAf8EBTADAQH/MA4GA1UdDwEB/wQEAwIBBjAKBggqhkjOPQQD
AgNHADBEAiBjQdoVkwyA4Zdcrh1gSvx2PDQO6AxrH90fxTt4ZvNEIAIgBg80krDn
billN9o10i2kxHN/yZkuSW4xpVUtd6kxP2s=
-----END CERTIFICATE-----
''';

final _der = base64Decode(
  _pem
      .replaceAll('-----BEGIN CERTIFICATE-----', '')
      .replaceAll('-----END CERTIFICATE-----', '')
      .replaceAll(RegExp(r'\s'), ''),
);

final _ca = MitmCertificate(
  pem: _pem,
  fingerprint: sha256
      .convert(_der)
      .bytes
      .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
      .join(':'),
  subject: 'ToWorld CA TEST0001',
  notBefore: DateTime.utc(2026, 10, 24),
  notAfter: DateTime.utc(2126, 9, 30),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  HttpOverrides? previousOverrides;

  setUp(() {
    previousOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
  });

  tearDown(() {
    HttpOverrides.global = previousOverrides;
    messenger.setMockMethodCallHandler(_channel, null);
  });

  test(
    'check verifies the issued leaf with the platform trust store',
    () async {
      final calls = <MethodCall>[];
      var trusted = false;
      messenger.setMockMethodCallHandler(_channel, (call) async {
        calls.add(call);
        return trusted;
      });

      const store = IosCertificateStore();
      expect(
        (await store.check(_ca, () async => _pem)).trust,
        MitmTrust.untrusted,
      );
      trusted = true;
      expect((await store.check(_ca, () async => _pem)).trust, MitmTrust.ready);

      expect(calls, hasLength(2));
      final arguments = calls.last.arguments as Map<Object?, Object?>;
      expect(calls.last.method, 'verifyRootCertificate');
      expect(arguments['root'], _der);
      expect(arguments['leaf'], _der);
      expect(arguments['host'], mitmCheckHost);
    },
  );

  test('a fingerprint mismatch never reaches the platform channel', () async {
    var called = false;
    messenger.setMockMethodCallHandler(_channel, (call) async {
      called = true;
      return true;
    });
    final bad = _ca.copyWith(fingerprint: '00:11');

    await expectLater(
      const IosCertificateStore().check(bad, () async => _pem),
      throwsFormatException,
    );
    expect(called, isFalse);
  });

  test(
    'export passes the validated DER to the native document picker',
    () async {
      Uint8List? exported;
      messenger.setMockMethodCallHandler(_channel, (call) async {
        expect(call.method, 'exportRootCertificate');
        exported = call.arguments as Uint8List;
        return true;
      });

      expect(await exportIosCertificate(_ca), isTrue);
      expect(exported, _der);
    },
  );

  test(
    'install opens a one-time root-only profile and reports prompted',
    () async {
      Uri? profileUrl;
      var status = 0;
      String? contentType;
      String? disposition;
      var body = '';
      var reused = false;
      var delivered = false;
      messenger.setMockMethodCallHandler(_channel, (call) async {
        if (call.method == 'certificateProfileDelivered') {
          delivered = true;
          return true;
        }
        expect(call.method, 'openCertificateProfile');
        profileUrl = Uri.parse(call.arguments as String);
        expect(profileUrl!.scheme, 'http');
        expect(profileUrl!.host, '127.0.0.1');
        expect(profileUrl!.path, endsWith('/$appName.mobileconfig'));

        final client = HttpClient();
        try {
          final response = await (await client.getUrl(profileUrl!)).close();
          status = response.statusCode;
          contentType = response.headers.contentType?.mimeType;
          disposition = response.headers.value('content-disposition');
          body = await utf8.decoder.bind(response).join();
          try {
            final repeated = await (await client.getUrl(profileUrl!)).close();
            reused = repeated.statusCode != HttpStatus.notFound;
            await repeated.drain<void>();
          } on SocketException {
            reused = false;
          }
        } finally {
          client.close(force: true);
        }
        return true;
      });

      expect(
        await const IosCertificateStore().install(_ca),
        MitmInstallOutcome.prompted,
      );
      for (var i = 0; i < 20 && !delivered; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      expect(delivered, isTrue);
      expect(iosProfileProgress.value?.stage, ProfileStage.sent);
      expect(status, HttpStatus.ok);
      expect(contentType, 'application/x-apple-aspen-config');
      expect(disposition, 'attachment; filename="$appName.mobileconfig"');
      expect(reused, isFalse);

      final document = XmlDocument.parse(body);
      expect(
        document.findAllElements('data').map((element) => element.innerText),
        [base64Encode(_der)],
      );
      expect(body, contains('com.apple.security.root'));
      expect(body, contains('$appName MITM CA'));
      expect(body, isNot(contains('PRIVATE KEY')));
      expect(body, isNot(contains('com.apple.security.pkcs12')));
    },
  );

  test('a failed handoff closes the profile server', () async {
    Uri? profileUrl;
    messenger.setMockMethodCallHandler(_channel, (call) async {
      profileUrl = Uri.parse(call.arguments as String);
      return false;
    });

    await expectLater(
      const IosCertificateStore().install(_ca),
      throwsStateError,
    );
    expect(iosProfileProgress.value?.stage, ProfileStage.retry);
    expect(profileUrl, isNotNull);
    await expectLater(
      HttpClient().getUrl(profileUrl!).timeout(const Duration(seconds: 1)),
      throwsA(isA<SocketException>()),
    );
  });

  test('opens the downloaded-profile and trust settings pages', () async {
    final targets = <String>[];
    messenger.setMockMethodCallHandler(_channel, (call) async {
      expect(call.method, 'openCertificateSettings');
      targets.add(call.arguments as String);
      return true;
    });

    expect(
      await openIosCertificateSettings(IosCertificateSettingsTarget.profile),
      isTrue,
    );
    expect(
      await openIosCertificateSettings(IosCertificateSettingsTarget.trust),
      isTrue,
    );
    expect(targets, ['profile', 'trust']);
  });

  test('delivers native settings-return events to the panel', () async {
    final received = <IosCertificateSettingsTarget>[];
    final subscription = iosCertificateSettingsReturns.listen(received.add);
    addTearDown(subscription.cancel);

    for (final target in ['profile', 'trust']) {
      await messenger.handlePlatformMessage(
        'com.follow.clash/ios_certificate',
        const StandardMethodCodec().encodeMethodCall(
          MethodCall('settingsReturned', target),
        ),
        (_) {},
      );
    }
    await Future<void>.delayed(Duration.zero);

    expect(received, [
      IosCertificateSettingsTarget.profile,
      IosCertificateSettingsTarget.trust,
    ]);
  });

  test(
    'profile URLs are random and links expire only for a failed request',
    () async {
      final first = await IosCertificateProfile.start(_ca);
      final second = await IosCertificateProfile.start(_ca);
      addTearDown(() async {
        await first.close();
        await second.close();
      });

      expect(first.url, isNot(second.url));
      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      final wrongPath = first.url.replace(path: '/wrong.mobileconfig');
      expect(
        (await (await client.getUrl(wrongPath)).close()).statusCode,
        HttpStatus.notFound,
      );
      expect(
        (await (await client.getUrl(first.url)).close()).statusCode,
        HttpStatus.ok,
      );
    },
  );

  test('only the current certificate gets a reminder after eight minutes', () {
    final now = DateTime.utc(2026);
    final progress = ProfileProgress(_ca.fingerprint, ProfileStage.sent, now);
    expect(progress.forCertificate('other', now), isNull);
    expect(
      progress.forCertificate(
        _ca.fingerprint,
        now.add(const Duration(seconds: 479)),
      ),
      ProfileStage.sent,
    );
    expect(
      progress.forCertificate(
        _ca.fingerprint,
        now.add(const Duration(minutes: 8)),
      ),
      ProfileStage.expired,
    );
  });

  test('a HEAD probe followed by expiry is not a transfer', () async {
    final profile = await IosCertificateProfile.start(_ca);
    addTearDown(profile.close);
    final client = HttpClient();
    addTearDown(() => client.close(force: true));
    final response = await (await client.headUrl(profile.url)).close();
    await response.drain<void>();
    await profile.close();
    expect(await profile.delivery, isNull);
  });

  test('iOS removal always directs the user to Settings', () async {
    expect(
      await const IosCertificateStore().remove(_ca),
      MitmRemoveOutcome.userStore,
    );
  });
}
