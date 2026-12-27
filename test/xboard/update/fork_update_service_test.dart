import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:fl_clash/common/constant.dart';
import 'package:fl_clash/common/release_asset.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/xboard/update/fork_update_service.dart';
import 'package:fl_clash/xboard/update/update_source.dart';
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

ResponseBody _json(Object body) {
  return ResponseBody.fromString(
    jsonEncode(body),
    200,
    headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    },
  );
}

class _FakeStableSource implements ForkStableReleaseSource {
  _FakeStableSource({this.release, this.download, this.link, this.error});

  final ForkRelease? release;
  final ForkReleaseDownload? download;
  final Uri? link;
  final Object? error;
  var latestCalls = 0;
  var downloadCalls = 0;

  @override
  Future<ForkRelease?> latestStable(Dio client) async {
    latestCalls++;
    if (error != null) throw error!;
    return release;
  }

  @override
  Future<ForkReleaseDownload?> downloadFor(
    String tag,
    String fileName,
    Dio client,
  ) async {
    downloadCalls++;
    if (error != null) throw error!;
    return download;
  }

  @override
  Future<Uri?> releaseLink(String tag, Dio client) async {
    if (error != null) throw error!;
    return link;
  }
}

void main() {
  const githubLatest =
      'https://api.github.com/repos/$repository/releases/latest';
  const githubReleases = 'https://api.github.com/repos/$repository/releases';

  test('stable checks prefer COS and fall back to GitHub', () async {
    final dio = Dio()
      ..httpClientAdapter = _RecordingAdapter({
        githubLatest: () => _json({'tag_name': 'v1.2.0', 'body': 'github'}),
      });
    final source = _FakeStableSource(
      release: const ForkRelease(tag: 'v1.3.0', body: 'cos'),
    );
    final service = ForkUpdateService(dio: dio, stableSource: source);

    final release = await service.checkForUpdate(
      channel: UpdateChannel.stable,
      installedVersion: '1.2.5',
    );
    expect(release?.tag, 'v1.3.0');
    expect(release?.body, 'cos');

    final fallback = ForkUpdateService(
      dio: dio,
      stableSource: _FakeStableSource(),
    );
    final github = await fallback.checkForUpdate(
      channel: UpdateChannel.stable,
      installedVersion: '1.1.0',
    );
    expect(github?.tag, 'v1.2.0');

    final failed = ForkUpdateService(
      dio: dio,
      stableSource: _FakeStableSource(error: StateError('COS down')),
    );
    expect(
      (await failed.checkForUpdate(
        channel: UpdateChannel.stable,
        installedVersion: '1.1.0',
      ))?.tag,
      'v1.2.0',
    );
  });

  test('prerelease checks use GitHub and ignore the stable source', () async {
    final dio = Dio()
      ..httpClientAdapter = _RecordingAdapter({
        '$githubReleases?per_page=100&page=1': () => _json([
          {
            'tag_name': 'v1.3.0-pre.2',
            'draft': false,
            'body': 'pre notes',
            'assets': [
              {'name': updateChecksumsName('v1.3.0-pre.2')},
            ],
          },
        ]),
      });
    final source = _FakeStableSource(release: const ForkRelease(tag: 'v9.9.9'));
    final service = ForkUpdateService(dio: dio, stableSource: source);

    final release = await service.checkForUpdate(
      channel: UpdateChannel.pre,
      installedVersion: '1.3.0-pre.1',
    );
    expect(release?.tag, 'v1.3.0-pre.2');
    expect(release?.body, 'pre notes');
    expect(source.latestCalls, 0);
  });

  group('verified downloads', () {
    const tag = 'v1.2.3';
    const name = 'ToWorld-1.2.3-android-arm64.apk';
    final package = utf8.encode('signed installer');
    final digest = sha256.convert(package).toString();
    final githubBase = 'https://github.com/$repository/releases/download/$tag';
    late Directory directory;

    setUp(() async {
      directory = await Directory.systemTemp.createTemp('fork-update');
    });

    tearDown(() => directory.delete(recursive: true));

    test('uses the COS descriptor and sends its headers', () async {
      const cdn = 'https://cdn.test/toworld/app.apk';
      final adapter = _RecordingAdapter({
        cdn: () => ResponseBody.fromBytes(package, 200),
      });
      final dio = Dio()..httpClientAdapter = adapter;
      final service = ForkUpdateService(
        dio: dio,
        stableSource: _FakeStableSource(
          download: ForkReleaseDownload(
            uri: Uri.parse(cdn),
            sha256: digest,
            size: package.length,
            headers: const {'Referer': 'https://toworld.uk/'},
          ),
        ),
      );

      final path = await service.downloadVerifiedRelease(
        channel: UpdateChannel.stable,
        tag: tag,
        name: name,
        directory: directory.path,
      );

      expect(await File(path).readAsBytes(), package);
      expect(adapter.requests.single.headers['Referer'], 'https://toworld.uk/');
    });

    test('falls back to GitHub when CDN bytes fail verification', () async {
      const cdn = 'https://cdn.test/toworld/app.apk';
      final sums = '$githubBase/${updateChecksumsName(tag)}';
      final adapter = _RecordingAdapter({
        cdn: () => ResponseBody.fromBytes(utf8.encode('tampered'), 200),
        sums: () => ResponseBody.fromString('$digest  $name\n', 200),
        '$githubBase/$name': () => ResponseBody.fromBytes(package, 200),
      });
      final dio = Dio()..httpClientAdapter = adapter;
      final service = ForkUpdateService(
        dio: dio,
        stableSource: _FakeStableSource(
          download: ForkReleaseDownload(
            uri: Uri.parse(cdn),
            sha256: digest,
            size: package.length,
          ),
        ),
      );

      final path = await service.downloadVerifiedRelease(
        channel: UpdateChannel.stable,
        tag: tag,
        name: name,
        directory: directory.path,
      );

      expect(await File(path).readAsBytes(), package);
      expect(
        adapter.requests.map((request) => request.uri.toString()),
        containsAll([cdn, sums, '$githubBase/$name']),
      );
    });

    test('prerelease downloads go straight to GitHub', () async {
      const preTag = 'v1.2.3-pre.1';
      const preName = 'ToWorld-1.2.3-pre.1-android-arm64.apk';
      final preBase =
          'https://github.com/$repository/releases/download/$preTag';
      final adapter = _RecordingAdapter({
        '$preBase/${updateChecksumsName(preTag)}': () =>
            ResponseBody.fromString('$digest  $preName\n', 200),
        '$preBase/$preName': () => ResponseBody.fromBytes(package, 200),
      });
      final dio = Dio()..httpClientAdapter = adapter;
      final source = _FakeStableSource(
        download: ForkReleaseDownload(
          uri: Uri.parse('https://cdn.test/never-used'),
          sha256: digest,
          size: package.length,
        ),
      );
      final service = ForkUpdateService(dio: dio, stableSource: source);

      final path = await service.downloadVerifiedRelease(
        channel: UpdateChannel.pre,
        tag: preTag,
        name: preName,
        directory: directory.path,
      );

      expect(await File(path).readAsBytes(), package);
      expect(source.downloadCalls, 0);
    });

    test('GitHub fallback accepts the legacy FlClash asset prefix', () async {
      const legacyName = 'FlClash-1.2.3-android-arm64.apk';
      final legacyBase =
          'https://github.com/$repository/releases/download/$tag';
      final adapter = _RecordingAdapter({
        '$legacyBase/${updateChecksumsName(tag)}': () =>
            ResponseBody.fromString('$digest  $legacyName\n', 200),
        '$legacyBase/$legacyName': () => ResponseBody.fromBytes(package, 200),
      });
      final dio = Dio()..httpClientAdapter = adapter;
      final service = ForkUpdateService(
        dio: dio,
        stableSource: _FakeStableSource(),
      );

      final path = await service.downloadVerifiedRelease(
        channel: UpdateChannel.stable,
        tag: tag,
        name: name,
        directory: directory.path,
      );

      expect(await File(path).readAsBytes(), package);
      expect(path, endsWith(legacyName));
    });
  });

  test('release links prefer COS and fall back to GitHub', () async {
    final dio = Dio()..httpClientAdapter = _RecordingAdapter({});
    final custom = Uri.parse('https://apps.apple.com/app/id123');
    final service = ForkUpdateService(
      dio: dio,
      stableSource: _FakeStableSource(link: custom),
    );

    expect(await service.releaseLink('v1.2.3'), custom);

    final fallback = ForkUpdateService(
      dio: dio,
      stableSource: _FakeStableSource(),
    );
    expect(
      await fallback.releaseLink('v1.2.3'),
      Uri.parse('https://github.com/$repository/releases/tag/v1.2.3'),
    );
  });
}
