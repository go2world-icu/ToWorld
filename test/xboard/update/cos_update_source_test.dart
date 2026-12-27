import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:fl_clash/xboard/update/cos_update_source.dart';
import 'package:flutter_test/flutter_test.dart';

class _RecordingAdapter implements HttpClientAdapter {
  _RecordingAdapter(this.handlers);

  final Map<String, ResponseBody Function()> handlers;
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return handlers[options.uri.toString()]?.call() ??
        ResponseBody.fromString('', HttpStatus.notFound);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _json(Map<String, Object?> body) {
  return ResponseBody.fromString(
    jsonEncode(body),
    200,
    headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    },
  );
}

Map<String, Object?> _channel({
  String tag = 'v1.2.3',
  String manifestUrl =
      'https://cdn.test/toworld/releases/v1.2.3/android/manifest.json',
  Map<String, String> headers = const {'Referer': 'https://toworld.uk/'},
}) {
  return {
    'schemaVersion': 1,
    'tag': tag,
    'manifestUrl': manifestUrl,
    'headers': headers,
  };
}

Map<String, Object?> _manifest({
  String tag = 'v1.2.3',
  String platform = 'android',
  String body = '- Fixed TCP fallback',
  List<Object?> assets = const [],
}) {
  return {
    'schemaVersion': 1,
    'tag': tag,
    'platform': platform,
    'body': body,
    'assets': assets,
  };
}

Map<String, Object?> _asset({
  String fileName = 'ToWorld-1.2.3-android-arm64.apk',
  String architecture = 'arm64',
  String format = 'apk',
  int size = 12,
  String sha256 =
      'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
  String url = 'https://cdn.test/toworld/releases/v1.2.3/android/arm64/app.apk',
  Map<String, String> headers = const {'Referer': 'https://toworld.uk/'},
}) {
  return {
    'fileName': fileName,
    'architecture': architecture,
    'format': format,
    'size': size,
    'sha256': sha256,
    'url': url,
    'headers': headers,
  };
}

void main() {
  test('COS defaults match the publisher configuration', () {
    final config =
        jsonDecode(File('tool/distribution/cos.json').readAsStringSync())
            as Map<String, dynamic>;

    expect(config['publicBaseUrl'], defaultCosPublicBaseUrl);
    expect(config['prefix'], defaultCosKeyPrefix);
    expect(config['referer'], defaultCosReferer);
  });

  test(
    'reads the channel and manifest once, then reuses the manifest',
    () async {
      const channelUrl =
          'https://cdn.test/toworld/channels/stable/android.json';
      const manifestUrl =
          'https://cdn.test/toworld/releases/v1.2.3/android/manifest.json';
      final adapter = _RecordingAdapter({
        channelUrl: () => _json(_channel()),
        manifestUrl: () => _json(_manifest(assets: [_asset()])),
      });
      final dio = Dio()..httpClientAdapter = adapter;
      final source = CosUpdateSource(
        publicBaseUrl: 'https://cdn.test',
        platform: 'android',
        architecture: 'arm64',
      );

      final release = await source.latestStable(dio);
      expect(release?.tag, 'v1.2.3');
      expect(release?.body, '- Fixed TCP fallback');
      final download = await source.downloadFor(
        'v1.2.3',
        'ToWorld-1.2.3-android-arm64.apk',
        dio,
      );

      expect(download?.fileName, 'ToWorld-1.2.3-android-arm64.apk');
      expect(download?.size, 12);
      expect(download?.sha256, 'a' * 64);
      expect(download?.uri.path, endsWith('/android/arm64/app.apk'));
      expect(download?.headers, {'Referer': 'https://toworld.uk/'});
      expect(adapter.requests, hasLength(2));
      expect(adapter.requests.first.headers['Referer'], 'https://toworld.uk/');
      expect(adapter.requests[1].headers['Referer'], 'https://toworld.uk/');
    },
  );

  test('normalizes architecture aliases from older manifests', () async {
    const channelUrl = 'https://cdn.test/toworld/channels/stable/android.json';
    const manifestUrl =
        'https://cdn.test/toworld/releases/v1.2.3/android/manifest.json';
    const fileName = 'ToWorld-1.2.3-android-armv7.apk';
    final adapter = _RecordingAdapter({
      channelUrl: () => _json(_channel()),
      manifestUrl: () => _json(
        _manifest(
          assets: [
            _asset(
              fileName: fileName,
              architecture: 'armeabi-v7a',
              url: 'https://cdn.test/toworld/app.apk',
            ),
          ],
        ),
      ),
    });
    final dio = Dio()..httpClientAdapter = adapter;
    final source = CosUpdateSource(
      publicBaseUrl: 'https://cdn.test',
      platform: 'android',
      architecture: 'armv7',
    );

    expect((await source.latestStable(dio))?.tag, 'v1.2.3');
    expect(await source.downloadFor('v1.2.3', fileName, dio), isNotNull);
    expect(normalizeCosArchitecture('x86_64'), 'amd64');
    expect(normalizeCosArchitecture('armv7'), 'armv7');
  });

  test('accepts legacy FlClash asset names from existing manifests', () async {
    const channelUrl = 'https://cdn.test/toworld/channels/stable/android.json';
    const manifestUrl =
        'https://cdn.test/toworld/releases/v1.2.3/android/manifest.json';
    final adapter = _RecordingAdapter({
      channelUrl: () => _json(_channel()),
      manifestUrl: () => _json(
        _manifest(
          assets: [_asset(fileName: 'FlClash-1.2.3-android-arm64.apk')],
        ),
      ),
    });
    final dio = Dio()..httpClientAdapter = adapter;
    final source = CosUpdateSource(
      publicBaseUrl: 'https://cdn.test',
      platform: 'android',
      architecture: 'arm64',
    );

    expect((await source.latestStable(dio))?.tag, 'v1.2.3');
    final download = await source.downloadFor(
      'v1.2.3',
      'ToWorld-1.2.3-android-arm64.apk',
      dio,
    );
    expect(download?.fileName, 'FlClash-1.2.3-android-arm64.apk');
  });

  test(
    'returns null when the channel or expected manifest asset is absent',
    () async {
      final dio = Dio()..httpClientAdapter = _RecordingAdapter({});
      final source = CosUpdateSource(
        publicBaseUrl: 'https://cdn.test',
        platform: 'android',
        architecture: 'arm64',
      );

      expect(await source.latestStable(dio), isNull);

      const channelUrl =
          'https://cdn.test/toworld/channels/stable/android.json';
      const manifestUrl =
          'https://cdn.test/toworld/releases/v1.2.3/android/manifest.json';
      final wrongPlatform = Dio()
        ..httpClientAdapter = _RecordingAdapter({
          channelUrl: () => _json(_channel()),
          manifestUrl: () =>
              _json(_manifest(platform: 'windows', assets: [_asset()])),
        });
      final wrong = CosUpdateSource(
        publicBaseUrl: 'https://cdn.test',
        platform: 'android',
        architecture: 'arm64',
      );

      expect(await wrong.latestStable(wrongPlatform), isNull);
    },
  );

  test('uses the manifest to choose a Linux release download link', () async {
    const manifestUrl =
        'https://cdn.test/toworld/releases/v1.2.3/linux/manifest.json';
    final rpmUrl =
        'https://cdn.test/toworld/releases/v1.2.3/linux/amd64/ToWorld-1.2.3-linux-amd64.rpm';
    final adapter = _RecordingAdapter({
      manifestUrl: () => _json(
        _manifest(
          platform: 'linux',
          assets: [
            _asset(
              fileName: 'ToWorld-1.2.3-linux-amd64.deb',
              architecture: 'amd64',
              format: 'deb',
              url: 'https://cdn.test/toworld/app.deb',
            ),
            _asset(
              fileName: 'ToWorld-1.2.3-linux-amd64.rpm',
              architecture: 'amd64',
              format: 'rpm',
              url: rpmUrl,
            ),
            _asset(
              fileName: 'ToWorld-1.2.3-linux-amd64.AppImage',
              architecture: 'amd64',
              format: 'AppImage',
              url: 'https://cdn.test/toworld/app.AppImage',
            ),
          ],
        ),
      ),
    });
    final dio = Dio()..httpClientAdapter = adapter;
    final source = CosUpdateSource(
      publicBaseUrl: 'https://cdn.test',
      platform: 'linux',
      architecture: 'amd64',
      linuxFormats: const ['rpm', 'AppImage', 'deb'],
    );

    expect(await source.releaseLink('v1.2.3', dio), Uri.parse(rpmUrl));
    expect(adapter.requests, hasLength(2));
    expect(adapter.requests.last.uri.toString(), manifestUrl);
    expect(adapter.requests.last.headers['Referer'], defaultCosReferer);
  });

  test(
    'iOS update targets prefer the configured link, then App Store, then site',
    () async {
      const testflight = 'https://testflight.apple.com/join/to-world';
      final unused = Dio()..httpClientAdapter = _RecordingAdapter({});
      expect(
        await CosUpdateSource(
          platform: 'ios',
          architecture: 'arm64',
          iosUpdateUrl: testflight,
        ).releaseLink('v1.2.3', unused),
        Uri.parse(testflight),
      );

      const lookup =
          'https://itunes.apple.com/lookup?bundleId=uk.toworld.clash';
      final appStore = Dio()
        ..httpClientAdapter = _RecordingAdapter({
          lookup: () => _json({
            'results': [
              {'trackViewUrl': 'https://apps.apple.com/app/id123456'},
            ],
          }),
        });
      expect(
        await CosUpdateSource(
          platform: 'ios',
          architecture: 'arm64',
          iosUpdateUrl: '',
        ).releaseLink('v1.2.3', appStore),
        Uri.parse('https://apps.apple.com/app/id123456'),
      );

      final missing = Dio()
        ..httpClientAdapter = _RecordingAdapter({
          lookup: () => _json({'results': []}),
        });
      expect(
        await CosUpdateSource(
          platform: 'ios',
          architecture: 'arm64',
          iosUpdateUrl: '',
        ).releaseLink('v1.2.3', missing),
        Uri.parse(defaultCosReferer),
      );
    },
  );

  test('rejects insecure manifest and asset URLs', () async {
    const channelUrl = 'https://cdn.test/toworld/channels/stable/android.json';
    final dio = Dio()
      ..httpClientAdapter = _RecordingAdapter({
        channelUrl: () =>
            _json(_channel(manifestUrl: 'http://cdn.test/manifest.json')),
      });
    final source = CosUpdateSource(
      publicBaseUrl: 'https://cdn.test',
      platform: 'android',
      architecture: 'arm64',
    );

    expect(await source.latestStable(dio), isNull);
  });
}
