import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:fl_clash/common/constant.dart';
import 'package:fl_clash/common/exception.dart';
import 'package:fl_clash/common/headers.dart';
import 'package:fl_clash/common/print.dart';
import 'package:fl_clash/common/release_asset.dart';
import 'package:fl_clash/common/release_version.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/providers/http.dart';
import 'package:fl_clash/state.dart';
import 'package:path/path.dart' show join;

import 'cos_update_source.dart';
import 'update_source.dart';

const _builtReleaseTag = String.fromEnvironment('RELEASE_TAG');
const _releasesPerPage = 100;
const _releasePages = 5;

abstract interface class ForkUpdateClient {
  Future<ForkRelease?> checkForUpdate({
    required UpdateChannel channel,
    required String installedVersion,
  });

  Future<String> downloadVerifiedRelease({
    required UpdateChannel channel,
    required String tag,
    required String name,
    required String directory,
    ProgressCallback? onReceiveProgress,
    CancelToken? cancelToken,
  });

  Future<Uri> releaseLink(String tag);
}

Dio createForkUpdateDio() {
  final dio = Dio(BaseOptions(headers: {'User-Agent': browserUa}));
  dio.httpClientAdapter = IOHttpClientAdapter(
    createHttpClient: () => _StrictUpdateHttpOverrides().createHttpClient(null),
  );
  return dio;
}

class ForkUpdateService implements ForkUpdateClient {
  ForkUpdateService({Dio? dio, ForkStableReleaseSource? stableSource})
    : _dio = dio ?? createForkUpdateDio(),
      _stableSource = stableSource ?? CosUpdateSource();

  final Dio _dio;
  final ForkStableReleaseSource _stableSource;

  @override
  Future<ForkRelease?> checkForUpdate({
    required UpdateChannel channel,
    required String installedVersion,
  }) async {
    ForkRelease? release;
    if (channel == UpdateChannel.stable) {
      try {
        release = await _stableSource.latestStable(_dio);
      } catch (error) {
        commonPrint.log(
          'COS stable check failed: ${compactError(error)}',
          logLevel: LogLevel.warning,
        );
      }
      release ??= await _latestGitHubRelease();
    } else {
      release = await _newestGitHubPrerelease();
    }
    final remote = ReleaseVersion.tryParse(release.tag);
    final installed = _installedReleaseVersion(installedVersion);
    return remote != null && remote > installed ? release : null;
  }

  @override
  Future<String> downloadVerifiedRelease({
    required UpdateChannel channel,
    required String tag,
    required String name,
    required String directory,
    ProgressCallback? onReceiveProgress,
    CancelToken? cancelToken,
  }) async {
    if (channel == UpdateChannel.stable) {
      final stablePath = await _tryStableDownload(
        tag: tag,
        name: name,
        directory: directory,
        onReceiveProgress: onReceiveProgress,
        cancelToken: cancelToken,
      );
      if (stablePath != null) return stablePath;
    }
    final checksums = updateChecksumsName(tag);
    final sums = await _fetchReleaseText(
      checksums,
      _releaseAssetUri(tag, checksums),
      cancelToken: cancelToken,
    );
    final candidates = {
      name,
      if (name.startsWith('ToWorld-'))
        name.replaceFirst('ToWorld-', 'FlClash-'),
      if (name.startsWith('FlClash-'))
        name.replaceFirst('FlClash-', 'ToWorld-'),
    };
    String? actualName;
    String? expected;
    for (final candidate in candidates) {
      final digest = releaseChecksum(sums, candidate);
      if (digest != null) {
        actualName = candidate;
        expected = digest;
        break;
      }
    }
    if (expected == null || actualName == null) {
      throw ReleaseFileMissingException(name);
    }
    final path = join(directory, actualName);
    await _downloadReleaseAsset(
      _releaseAssetUri(tag, actualName),
      path,
      onReceiveProgress: onReceiveProgress,
      cancelToken: cancelToken,
    );
    if (await forkFileSha256(path) != expected) {
      throw ReleaseNotVerifiedException(name);
    }
    return path;
  }

  @override
  Future<Uri> releaseLink(String tag) async {
    Uri? target;
    try {
      target = await _stableSource.releaseLink(tag, _dio);
    } catch (error) {
      commonPrint.log(
        'Fork release link lookup failed: ${compactError(error)}',
        logLevel: LogLevel.warning,
      );
    }
    return target ?? Uri.https('github.com', '/$repository/releases/tag/$tag');
  }

  Future<String?> _tryStableDownload({
    required String tag,
    required String name,
    required String directory,
    ProgressCallback? onReceiveProgress,
    CancelToken? cancelToken,
  }) async {
    ForkReleaseDownload? download;
    try {
      download = await _stableSource.downloadFor(tag, name, _dio);
    } catch (error) {
      commonPrint.log(
        'COS download lookup failed: ${compactError(error)}',
        logLevel: LogLevel.warning,
      );
      return null;
    }
    if (download == null) return null;
    final path = join(directory, download.fileName ?? name);
    try {
      await _downloadReleaseAsset(
        download.uri,
        path,
        headers: download.headers,
        onReceiveProgress: onReceiveProgress,
        cancelToken: cancelToken,
      );
      final file = File(path);
      if (!await file.exists() ||
          await file.length() != download.size ||
          await forkFileSha256(path) != download.sha256.toLowerCase()) {
        throw ReleaseNotVerifiedException(name);
      }
      return path;
    } catch (error) {
      await _removePartialFile(path);
      if (cancelToken?.isCancelled ?? false) rethrow;
      commonPrint.log(
        'COS download failed: ${compactError(error)}',
        logLevel: LogLevel.warning,
      );
      return null;
    }
  }

  Future<ForkRelease> _latestGitHubRelease() async {
    try {
      final response = await _dio.get<Map<String, dynamic>>(
        'https://api.github.com/repos/$repository/releases/latest',
        options: Options(responseType: ResponseType.json),
      );
      final tag = response.data?['tag_name'];
      if (tag is String) {
        return ForkRelease(
          tag: tag,
          body: response.data?['body'] as String? ?? '',
        );
      }
    } on DioException catch (error) {
      commonPrint.log(
        'GitHub latest release API failed: ${compactError(error)}',
        logLevel: LogLevel.warning,
      );
    }
    final response = await _dio.get<void>(
      'https://github.com/$repository/releases/latest',
      options: Options(
        followRedirects: false,
        validateStatus: (status) => status != null && status < 400,
      ),
    );
    final location = response.headers.firstValue(HttpHeaders.locationHeader);
    final segments = Uri.tryParse(location ?? '')?.pathSegments ?? const [];
    final tagIndex = segments.indexOf('tag') + 1;
    if (tagIndex == 0 || tagIndex >= segments.length) {
      throw FormatException('No release tag in the redirect', location);
    }
    return ForkRelease(tag: segments[tagIndex]);
  }

  Future<ForkRelease> _newestGitHubPrerelease() async {
    try {
      for (var page = 1; page <= _releasePages; page++) {
        final response = await _dio.get<List<dynamic>>(
          'https://api.github.com/repos/$repository/releases',
          queryParameters: {'per_page': _releasesPerPage, 'page': page},
          options: Options(responseType: ResponseType.json),
        );
        final listed = response.data ?? const [];
        final releases = {
          for (final release in listed)
            if (release case {'draft': false, 'tag_name': final String tag})
              tag: release as Map<String, dynamic>,
        };
        for (final tag in _candidates(releases.keys)) {
          if (releases[tag] case {
            'assets': final List<dynamic> assets,
          } when _namesChecksums(assets, tag)) {
            return ForkRelease(
              tag: tag,
              body: releases[tag]!['body'] as String? ?? '',
            );
          }
        }
        if (listed.length < _releasesPerPage) break;
      }
      throw const FormatException('No release in the list');
    } on DioException catch (error) {
      commonPrint.log(
        'GitHub release list API failed: ${compactError(error)}',
        logLevel: LogLevel.warning,
      );
    }
    final response = await _dio.get<String>(
      'https://github.com/$repository/releases.atom',
      options: Options(responseType: ResponseType.plain),
    );
    for (final tag in _candidates(releaseTagsOfFeed(response.data ?? ''))) {
      if (await _hasChecksums(tag)) return ForkRelease(tag: tag);
    }
    throw const FormatException('No release in the feed');
  }

  Iterable<String> _candidates(Iterable<String> tags) =>
      releaseTagsNewestFirst(tags).where(namesReleaseFiles);

  bool _namesChecksums(List<dynamic> assets, String tag) {
    final name = updateChecksumsName(tag);
    return assets.any((asset) => asset is Map && asset['name'] == name);
  }

  Future<bool> _hasChecksums(String tag) async {
    try {
      await _dio.headUri<void>(
        _releaseAssetUri(tag, updateChecksumsName(tag)),
        options: Options(
          followRedirects: false,
          validateStatus: (status) => status != null && status < 400,
        ),
      );
      return true;
    } on DioException catch (error) {
      if (error.response?.statusCode == HttpStatus.notFound) return false;
      rethrow;
    }
  }

  Future<String> _fetchReleaseText(
    String name,
    Uri uri, {
    CancelToken? cancelToken,
  }) async {
    try {
      final response = await _dio.getUri<String>(
        uri,
        options: Options(responseType: ResponseType.plain),
        cancelToken: cancelToken,
      );
      return response.data ?? '';
    } on DioException catch (error) {
      if (error.response?.statusCode == HttpStatus.notFound) {
        throw ReleaseFileMissingException(name);
      }
      rethrow;
    }
  }

  Future<void> _downloadReleaseAsset(
    Uri uri,
    String path, {
    Map<String, String> headers = const {},
    ProgressCallback? onReceiveProgress,
    CancelToken? cancelToken,
  }) async {
    await _dio.downloadUri(
      uri,
      path,
      options: Options(headers: headers.isEmpty ? null : headers),
      onReceiveProgress: onReceiveProgress,
      cancelToken: cancelToken,
    );
  }

  Future<void> _removePartialFile(String path) async {
    try {
      final file = File(path);
      if (await file.exists()) await file.delete();
    } on FileSystemException {
      commonPrint.log(
        'Could not remove partial update file: $path',
        logLevel: LogLevel.warning,
      );
    }
  }
}

ReleaseVersion _installedReleaseVersion(String packageVersion) {
  return ReleaseVersion.tryParse(_builtReleaseTag) ??
      ReleaseVersion.tryParse(packageVersion) ??
      const ReleaseVersion(0, 0, 0);
}

Uri _releaseAssetUri(String tag, String name) {
  return Uri.https('github.com', '/$repository/releases/download/$tag/$name');
}

final _feedLink = RegExp(r'<link\b[^>]*\bhref="([^"]+)"');

Iterable<String> releaseTagsOfFeed(String feed) sync* {
  for (final match in _feedLink.allMatches(feed)) {
    final segments = Uri.tryParse(match[1]!)?.pathSegments ?? const [];
    final tagIndex = segments.indexOf('tag') + 1;
    if (tagIndex > 0 && tagIndex < segments.length) {
      yield segments[tagIndex];
    }
  }
}

Future<String> forkFileSha256(String path) {
  return Isolate.run(() async {
    final digest = await sha256.bind(File(path).openRead()).first;
    return digest.toString();
  });
}

class _StrictUpdateHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final client = super.createHttpClient(context);
    client.badCertificateCallback = (_, _, _) => false;
    client.findProxy = (uri) {
      try {
        return FlClashHttpOverrides.findProxyFor(globalState.container, uri);
      } catch (_) {
        return 'DIRECT';
      }
    };
    return client;
  }
}
