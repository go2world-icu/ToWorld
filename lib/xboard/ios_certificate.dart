import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:fl_clash/common/constant.dart';
import 'package:fl_clash/common/mitm_trust.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/mitm.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:uuid/uuid.dart';

final iosCertificateOverride = mitmTrustStoreProvider.overrideWithValue(
  const IosCertificateStore(),
);

const _channel = MethodChannel('com.follow.clash/app');
const _eventChannel = MethodChannel('com.follow.clash/ios_certificate');

Uint8List _certificateBytes(String pem) {
  final match = RegExp(
    r'^-----BEGIN CERTIFICATE-----([a-zA-Z0-9+/=\s]+)-----END CERTIFICATE-----$',
  ).firstMatch(pem.trim());
  if (match == null) throw const FormatException('Invalid certificate');
  return base64Decode(match[1]!.replaceAll(RegExp(r'\s'), ''));
}

Uint8List _publicRoot(MitmCertificate ca) {
  final der = _certificateBytes(ca.pem);
  if (sha256.convert(der).toString().toUpperCase() != mitmSha256Hex(ca)) {
    throw const FormatException('Certificate fingerprint mismatch');
  }
  return der;
}

Future<bool> exportIosCertificate(MitmCertificate ca) async =>
    await _channel.invokeMethod<bool>(
      'exportRootCertificate',
      _publicRoot(ca),
    ) ==
    true;

enum IosCertificateSettingsTarget { profile, trust }

Future<bool> openIosCertificateSettings(
  IosCertificateSettingsTarget target,
) async =>
    await _channel.invokeMethod<bool>('openCertificateSettings', target.name) ==
    true;

final _settingsReturns =
    StreamController<IosCertificateSettingsTarget>.broadcast();
var _settingsReturnHandlerInstalled = false;

Stream<IosCertificateSettingsTarget> get iosCertificateSettingsReturns {
  if (!_settingsReturnHandlerInstalled) {
    _settingsReturnHandlerInstalled = true;
    _eventChannel.setMethodCallHandler((call) async {
      if (call.method != 'settingsReturned') {
        throw MissingPluginException();
      }
      final target = switch (call.arguments) {
        'profile' => IosCertificateSettingsTarget.profile,
        'trust' => IosCertificateSettingsTarget.trust,
        _ => null,
      };
      if (target != null) {
        _settingsReturns.add(target);
      }
    });
  }
  return _settingsReturns.stream;
}

Future<void> _notifyProfileDelivered() async {
  try {
    await _channel.invokeMethod<bool>('certificateProfileDelivered');
  } on MissingPluginException {
    // A host without the auto-open extension still serves the profile.
  } on PlatformException {
    // The profile remains downloadable from the per-certificate page.
  }
}

enum ProfileStage { waiting, sent, retry, expired }

class ProfileProgress {
  const ProfileProgress(this.fingerprint, this.stage, [this.sentAt]);

  final String fingerprint;
  final ProfileStage stage;
  final DateTime? sentAt;

  ProfileStage? forCertificate(String current, DateTime now) {
    if (current != fingerprint) return null;
    if (sentAt != null &&
        now.difference(sentAt!) >= const Duration(minutes: 8)) {
      return ProfileStage.expired;
    }
    return stage;
  }
}

final _progress = ValueNotifier<ProfileProgress?>(null);
ValueListenable<ProfileProgress?> get iosProfileProgress => _progress;

class IosCertificateStore implements MitmTrustStore {
  const IosCertificateStore();

  @override
  Future<MitmTrustCheck> check(
    MitmCertificate ca,
    Future<String> Function() issueLeaf,
  ) async {
    final trusted = await _channel.invokeMethod<bool>('verifyRootCertificate', {
      'root': _publicRoot(ca),
      'leaf': _certificateBytes(await issueLeaf()),
      'host': mitmCheckHost,
    });
    return MitmTrustCheck(
      trusted == true ? MitmTrust.ready : MitmTrust.untrusted,
    );
  }

  @override
  Future<MitmInstallOutcome> install(MitmCertificate ca) async {
    final pending = ProfileProgress(ca.fingerprint, ProfileStage.waiting);
    final profile = await IosCertificateProfile.start(ca);
    _progress.value = pending;
    unawaited(
      profile.delivery.then((sentAt) {
        if (_progress.value != pending) return;
        _progress.value = ProfileProgress(
          ca.fingerprint,
          sentAt == null ? ProfileStage.retry : ProfileStage.sent,
          sentAt,
        );
        if (sentAt != null) {
          unawaited(_notifyProfileDelivered());
        }
      }),
    );
    try {
      if (await _channel.invokeMethod<bool>(
            'openCertificateProfile',
            profile.url.toString(),
          ) !=
          true) {
        throw StateError('Unable to open certificate profile');
      }
      return MitmInstallOutcome.prompted;
    } catch (_) {
      await profile.close();
      rethrow;
    }
  }

  @override
  Future<MitmRemoveOutcome> remove(MitmCertificate ca) async =>
      MitmRemoveOutcome.userStore;
}

class IosCertificateProfile {
  IosCertificateProfile._(this._server, this.url);
  final HttpServer _server;
  final Uri url;
  final _delivery = Completer<DateTime?>();
  Future<DateTime?> get delivery => _delivery.future;
  Timer? _expiry;
  bool _sent = false;
  bool _closed = false;

  static Future<IosCertificateProfile> start(MitmCertificate ca) async {
    final data = base64Encode(_publicRoot(ca));
    const uuid = Uuid();
    final payload = utf8.encode('''<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
<key>PayloadType</key><string>Configuration</string>
<key>PayloadVersion</key><integer>1</integer>
<key>PayloadIdentifier</key><string>uk.toworld.clash.mitm</string>
<key>PayloadUUID</key><string>${uuid.v4()}</string>
<key>PayloadDisplayName</key><string>$appName MITM CA</string>
<key>PayloadContent</key><array>
<dict>
<key>PayloadType</key><string>com.apple.security.root</string>
<key>PayloadVersion</key><integer>1</integer>
<key>PayloadIdentifier</key><string>uk.toworld.clash.mitm.root</string>
<key>PayloadUUID</key><string>${uuid.v4()}</string>
<key>PayloadDisplayName</key><string>$appName MITM CA</string>
<key>PayloadCertificateFileName</key><string>$appName CA.cer</string>
<key>PayloadContent</key><data>$data</data>
</dict>
</array>
</dict>
</plist>
''');
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final url = Uri.http(
      '127.0.0.1:${server.port}',
      '/${uuid.v4()}/$appName.mobileconfig',
    );
    final profile = IosCertificateProfile._(server, url);
    profile._expiry = Timer(const Duration(minutes: 3), profile.close);
    server.listen(
      (request) => profile._serve(request, payload),
      onError: (Object _) => unawaited(profile.close()),
    );
    return profile;
  }

  Future<void> _serve(HttpRequest request, Uint8List payload) async {
    final response = request.response;
    final valid =
        !_sent &&
        request.headers.host == url.host &&
        request.headers.port == url.port &&
        request.uri.path == url.path &&
        !request.uri.hasQuery &&
        (request.method == 'GET' || request.method == 'HEAD');
    final send = valid && request.method == 'GET';
    if (send) _sent = true;
    try {
      response.persistentConnection = false;
      if (!valid) {
        response.statusCode = HttpStatus.notFound;
      } else {
        response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
        response.headers.set(
          'content-disposition',
          'attachment; filename="$appName.mobileconfig"',
        );
        response.headers.contentType = ContentType(
          'application',
          'x-apple-aspen-config',
        );
        response.contentLength = payload.length;
        if (send) response.add(payload);
      }
      await response.close();
      if (send && !_closed) _delivery.complete(DateTime.now());
    } on IOException {
      // The browser can drop the download while handing it to Settings.
    } finally {
      if (send) await close();
    }
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    if (!_delivery.isCompleted) _delivery.complete(null);
    _expiry?.cancel();
    _expiry = null;
    await _server.close(force: true);
  }
}
