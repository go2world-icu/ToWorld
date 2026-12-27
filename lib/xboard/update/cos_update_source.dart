import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:fl_clash/common/print.dart';
import 'package:fl_clash/common/release_asset.dart';
import 'package:fl_clash/common/release_version.dart';
import 'package:fl_clash/common/system.dart';
import 'package:fl_clash/enum/enum.dart';

import 'update_source.dart';

const defaultCosPublicBaseUrl = 'https://dwc-1256539025.file.myqcloud.com';
const defaultCosKeyPrefix = 'toworld';
const defaultCosReferer = 'https://toworld.uk/';
const _builtIosUpdateUrl = String.fromEnvironment('IOS_UPDATE_URL');
const _metadataTimeout = Duration(seconds: 20);
const _iosLookupTimeout = Duration(seconds: 8);

String? normalizeCosArchitecture(String value) {
  return switch (value.trim()) {
    'arm64' || 'arm64-v8a' || 'aarch64' => 'arm64',
    'armv7' || 'armeabi-v7a' => 'armv7',
    'amd64' || 'x86_64' => 'amd64',
    _ => null,
  };
}

class CosUpdateSource implements ForkStableReleaseSource {
  CosUpdateSource({
    String publicBaseUrl = defaultCosPublicBaseUrl,
    String keyPrefix = defaultCosKeyPrefix,
    String referer = defaultCosReferer,
    String? platform,
    String? architecture,
    String? iosUpdateUrl,
    String iosBundleId = 'uk.toworld.clash',
    Uri? iosFallbackUrl,
    List<String>? linuxFormats,
  }) : _publicBaseUrl = publicBaseUrl,
       _keyPrefix = keyPrefix,
       _referer = referer,
       _platform = platform,
       _architecture = architecture,
       _iosUpdateUrl = iosUpdateUrl ?? _builtIosUpdateUrl,
       _iosBundleId = iosBundleId,
       _iosFallbackUrl = iosFallbackUrl,
       _linuxFormats = linuxFormats;

  final String _publicBaseUrl;
  final String _keyPrefix;
  final String _referer;
  final String? _platform;
  final String? _architecture;
  final String _iosUpdateUrl;
  final String _iosBundleId;
  final Uri? _iosFallbackUrl;
  final List<String>? _linuxFormats;
  _CosManifest? _cachedManifest;

  @override
  Future<ForkRelease?> latestStable(Dio client) async {
    final target = _target();
    if (target == null || target.platform == 'ios') return null;
    try {
      final channel = await _fetchChannel(target.platform, client);
      if (channel == null) return null;
      final manifest = await _fetchManifestAt(
        channel.manifestUri,
        channel.tag,
        target.platform,
        channel.headers,
        client,
      );
      if (manifest == null || _findAsset(manifest, target) == null) {
        return null;
      }
      _cachedManifest = manifest;
      return ForkRelease(tag: channel.tag, body: manifest.body);
    } catch (error) {
      _warn('COS update check failed: ${compactError(error)}');
      return null;
    }
  }

  @override
  Future<ForkReleaseDownload?> downloadFor(
    String tag,
    String fileName,
    Dio client,
  ) async {
    final target = _target();
    if (target == null || target.platform == 'ios') return null;
    try {
      final manifest = await _manifestForTag(tag, target, client);
      if (manifest == null) return null;
      final asset = _findAsset(manifest, target, fileName: fileName);
      if (asset == null) return null;
      return ForkReleaseDownload(
        uri: asset.uri,
        sha256: asset.sha256,
        size: asset.size,
        fileName: asset.fileName,
        headers: asset.headers.isEmpty ? manifest.headers : asset.headers,
      );
    } catch (error) {
      _warn('COS update download lookup failed: ${compactError(error)}');
      return null;
    }
  }

  @override
  Future<Uri?> releaseLink(String tag, Dio client) async {
    final target = _target();
    if (target == null) return null;
    if (target.platform == 'ios') return _iosReleaseLink(client);
    if (target.platform != 'linux') return null;
    try {
      final manifest = await _manifestForTag(tag, target, client);
      if (manifest == null) return null;
      return _findAsset(manifest, target)?.uri;
    } catch (error) {
      _warn('COS release link lookup failed: ${compactError(error)}');
      return null;
    }
  }

  _Target? _target() {
    final platform = _platform ?? _platformName();
    final architecture = _architecture ?? _currentArchitecture();
    if (platform == null || architecture == null) return null;
    switch (platform) {
      case 'android':
        if (architecture == 'arm64' ||
            architecture == 'armv7' ||
            architecture == 'amd64') {
          return _Target(platform, architecture, const {'apk'});
        }
      case 'windows':
        if (architecture == 'arm64' || architecture == 'amd64') {
          return _Target(platform, architecture, const {'exe'});
        }
      case 'macos':
        if (architecture == 'arm64' || architecture == 'amd64') {
          return _Target(platform, architecture, const {'dmg'});
        }
      case 'linux':
        if (architecture == 'arm64' || architecture == 'amd64') {
          return _Target(platform, architecture, const {
            'deb',
            'rpm',
            'AppImage',
          });
        }
      case 'ios':
        if (architecture == 'arm64') {
          return _Target(platform, architecture, const {});
        }
    }
    return null;
  }

  String? _platformName() {
    if (system.isAndroid) return 'android';
    if (system.isWindows) return 'windows';
    if (system.isMacOS) return 'macos';
    if (system.isLinux) return 'linux';
    if (system.isIOS) return 'ios';
    return null;
  }

  String? _currentArchitecture() {
    final abi = Abi.current();
    if (abi == Abi.androidArm64 ||
        abi == Abi.iosArm64 ||
        abi == Abi.macosArm64 ||
        abi == Abi.linuxArm64 ||
        abi == Abi.windowsArm64) {
      return 'arm64';
    }
    if (abi == Abi.androidArm) return 'armv7';
    if (abi == Abi.androidX64 ||
        abi == Abi.macosX64 ||
        abi == Abi.linuxX64 ||
        abi == Abi.windowsX64) {
      return 'amd64';
    }
    return null;
  }

  Future<_CosManifest?> _manifestForTag(
    String tag,
    _Target target,
    Dio client,
  ) async {
    _validateTag(tag);
    final cached = _cachedManifest;
    if (cached != null &&
        cached.tag == tag &&
        cached.platform == target.platform) {
      return cached;
    }
    _CosChannel? channel;
    try {
      channel = await _fetchChannel(target.platform, client);
    } on DioException catch (error) {
      if (error.response?.statusCode != HttpStatus.notFound) rethrow;
    }
    final Uri manifestUri;
    final Map<String, String> headers;
    if (channel != null && channel.tag == tag) {
      manifestUri = channel.manifestUri;
      headers = channel.headers;
    } else {
      manifestUri = _urlFor([
        'releases',
        tag,
        target.platform,
        'manifest.json',
      ]);
      headers = channel?.headers ?? _defaultHeaders();
    }
    final manifest = await _fetchManifestAt(
      manifestUri,
      tag,
      target.platform,
      headers,
      client,
    );
    if (manifest != null) _cachedManifest = manifest;
    return manifest;
  }

  Future<_CosChannel?> _fetchChannel(String platform, Dio client) async {
    final uri = _urlFor(['channels', 'stable', '$platform.json']);
    final Map<String, dynamic> data;
    try {
      data = await _getJson(uri, _defaultHeaders(), client);
    } on DioException catch (error) {
      if (error.response?.statusCode == HttpStatus.notFound) return null;
      rethrow;
    }
    if (data['schemaVersion'] != 1) {
      throw const FormatException('Unsupported COS channel schema');
    }
    final tag = data['tag'];
    final rawManifestUri = data['manifestUrl'];
    if (tag is! String || rawManifestUri is! String) {
      throw const FormatException('Malformed COS channel');
    }
    _validateTag(tag);
    final manifestUri = Uri.tryParse(rawManifestUri);
    if (manifestUri == null ||
        manifestUri.scheme != 'https' ||
        manifestUri.host.isEmpty) {
      throw const FormatException('Invalid COS manifest URL');
    }
    return _CosChannel(
      tag: tag,
      manifestUri: manifestUri,
      headers: _headersOf(data['headers']),
    );
  }

  Future<_CosManifest?> _fetchManifestAt(
    Uri uri,
    String tag,
    String platform,
    Map<String, String> headers,
    Dio client,
  ) async {
    final Map<String, dynamic> data;
    try {
      data = await _getJson(uri, headers, client);
    } on DioException catch (error) {
      if (error.response?.statusCode == HttpStatus.notFound) return null;
      rethrow;
    }
    if (data['schemaVersion'] != 1) {
      throw const FormatException('Unsupported COS manifest schema');
    }
    if (data['tag'] != tag || data['platform'] != platform) {
      throw const FormatException('COS manifest does not match the channel');
    }
    final rawAssets = data['assets'];
    if (rawAssets is! List) {
      throw const FormatException('COS manifest has no asset list');
    }
    final assets = <_CosAsset>[];
    for (final raw in rawAssets) {
      if (raw is! Map) continue;
      final asset = _parseAsset(raw);
      if (asset != null) assets.add(asset);
    }
    return _CosManifest(
      tag: tag,
      platform: platform,
      body: data['body'] is String ? data['body'] as String : '',
      headers: headers,
      assets: assets,
    );
  }

  _CosAsset? _parseAsset(Map<dynamic, dynamic> raw) {
    final fileName = raw['fileName'];
    final architectureRaw = raw['architecture'];
    final format = raw['format'];
    final rawSize = raw['size'];
    final sha256 = raw['sha256'];
    final rawUrl = raw['url'];
    if (fileName is! String ||
        fileName.isEmpty ||
        architectureRaw is! String ||
        format is! String ||
        format.isEmpty ||
        rawSize is! num ||
        rawSize <= 0 ||
        sha256 is! String ||
        !RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(sha256) ||
        rawUrl is! String) {
      return null;
    }
    final architecture = normalizeCosArchitecture(architectureRaw);
    final uri = Uri.tryParse(rawUrl);
    if (architecture == null ||
        uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty) {
      return null;
    }
    return _CosAsset(
      fileName: fileName,
      architecture: architecture,
      format: format,
      size: rawSize.toInt(),
      sha256: sha256.toLowerCase(),
      uri: uri,
      headers: _headersOf(raw['headers']),
    );
  }

  _CosAsset? _findAsset(
    _CosManifest manifest,
    _Target target, {
    String? fileName,
  }) {
    final exact = fileName == null
        ? null
        : _findAssetMatch(manifest, target, fileName: fileName);
    return exact ?? _findAssetMatch(manifest, target);
  }

  _CosAsset? _findAssetMatch(
    _CosManifest manifest,
    _Target target, {
    String? fileName,
  }) {
    final formats = target.platform == 'linux'
        ? _linuxFormatsForOverride()
        : target.formats;
    for (final format in formats) {
      for (final asset in manifest.assets) {
        if (asset.architecture != target.architecture ||
            asset.format != format) {
          continue;
        }
        if (fileName != null && asset.fileName != fileName) continue;
        if (target.platform == 'windows' &&
            !asset.fileName.endsWith('-setup.exe')) {
          continue;
        }
        return asset;
      }
    }
    return null;
  }

  Iterable<String> _linuxFormatsForOverride() sync* {
    final formats = _linuxFormats ?? _linuxFormatsForHost();
    for (final format in formats) {
      if (const {'deb', 'rpm', 'AppImage'}.contains(format)) yield format;
    }
  }

  List<String> _linuxFormatsForHost() {
    final ids = <String>{};
    try {
      final release = File('/etc/os-release').readAsStringSync();
      for (final line in release.split('\n')) {
        final match = RegExp(r'^(ID|ID_LIKE)=(.*)$').firstMatch(line.trim());
        if (match == null) continue;
        final value = match.group(2)!.replaceAll('"', '').replaceAll("'", '');
        ids.addAll(value.split(' ').where((item) => item.isNotEmpty));
      }
    } on FileSystemException {
      // Non-Linux hosts and minimal containers fall back to AppImage.
    }
    if (ids.any(const {'debian', 'ubuntu'}.contains)) {
      return const ['deb', 'AppImage', 'rpm'];
    }
    if (ids.any(
      const {'fedora', 'rhel', 'centos', 'suse', 'opensuse'}.contains,
    )) {
      return const ['rpm', 'AppImage', 'deb'];
    }
    return const ['AppImage', 'deb', 'rpm'];
  }

  Future<Uri?> _iosReleaseLink(Dio client) async {
    final configured = _iosUpdateUrl.trim();
    if (configured.isNotEmpty) {
      final uri = Uri.tryParse(configured);
      if (uri != null && uri.scheme == 'https' && uri.host.isNotEmpty) {
        return uri;
      }
    }
    try {
      final data = await _getJson(
        Uri.https('itunes.apple.com', '/lookup', {'bundleId': _iosBundleId}),
        const {},
        client,
        timeout: _iosLookupTimeout,
      );
      final results = data['results'];
      if (results is List) {
        for (final result in results) {
          if (result is! Map) continue;
          final raw = result['trackViewUrl'];
          if (raw is! String) continue;
          final uri = Uri.tryParse(raw);
          if (uri != null && uri.scheme == 'https' && uri.host.isNotEmpty) {
            return uri;
          }
        }
      }
    } catch (error) {
      _warn('App Store lookup failed: ${compactError(error)}');
    }
    return _iosFallbackUrl ?? Uri.parse(defaultCosReferer);
  }

  Future<Map<String, dynamic>> _getJson(
    Uri uri,
    Map<String, String> headers,
    Dio client, {
    Duration timeout = _metadataTimeout,
  }) async {
    final response = await client
        .getUri<Object?>(
          uri,
          options: Options(
            responseType: ResponseType.json,
            headers: headers.isEmpty ? null : headers,
          ),
        )
        .timeout(timeout);
    final data = response.data;
    if (data is! Map) throw const FormatException('Expected a JSON object');
    return Map<String, dynamic>.from(data);
  }

  Uri _urlFor(List<String> path) {
    final base = Uri.tryParse(_publicBaseUrl.trim());
    if (base == null ||
        base.scheme != 'https' ||
        base.host.isEmpty ||
        base.userInfo.isNotEmpty ||
        base.hasQuery ||
        base.hasFragment) {
      throw const FormatException('Invalid COS public base URL');
    }
    final prefix = _keyPrefix
        .split('/')
        .where((part) => part.isNotEmpty)
        .toList(growable: false);
    if (prefix.isEmpty || prefix.any((part) => part == '.' || part == '..')) {
      throw const FormatException('Invalid COS key prefix');
    }
    return base.replace(
      pathSegments: [
        ...base.pathSegments.where((part) => part.isNotEmpty),
        ...prefix,
        ...path,
      ],
    );
  }

  void _validateTag(String tag) {
    final version = ReleaseVersion.tryParse(tag);
    if (version == null || !version.isPublished || !namesReleaseFiles(tag)) {
      throw FormatException('Invalid release tag: $tag');
    }
  }

  Map<String, String> _defaultHeaders() {
    return _referer.trim().isEmpty ? const {} : {'Referer': _referer};
  }

  Map<String, String> _headersOf(Object? raw) {
    if (raw is! Map) return const {};
    final headers = <String, String>{};
    for (final entry in raw.entries) {
      final key = entry.key;
      final value = entry.value;
      if (key is! String ||
          value is! String ||
          key.isEmpty ||
          RegExp(r'[\r\n]').hasMatch(key) ||
          RegExp(r'[\r\n]').hasMatch(value)) {
        continue;
      }
      headers[key] = value;
    }
    return headers;
  }

  void _warn(String message) {
    commonPrint.log(message, logLevel: LogLevel.warning);
  }
}

class _Target {
  const _Target(this.platform, this.architecture, this.formats);

  final String platform;
  final String architecture;
  final Set<String> formats;
}

class _CosChannel {
  const _CosChannel({
    required this.tag,
    required this.manifestUri,
    required this.headers,
  });

  final String tag;
  final Uri manifestUri;
  final Map<String, String> headers;
}

class _CosManifest {
  const _CosManifest({
    required this.tag,
    required this.platform,
    required this.body,
    required this.headers,
    required this.assets,
  });

  final String tag;
  final String platform;
  final String body;
  final Map<String, String> headers;
  final List<_CosAsset> assets;
}

class _CosAsset {
  const _CosAsset({
    required this.fileName,
    required this.architecture,
    required this.format,
    required this.size,
    required this.sha256,
    required this.uri,
    required this.headers,
  });

  final String fileName;
  final String architecture;
  final String format;
  final int size;
  final String sha256;
  final Uri uri;
  final Map<String, String> headers;
}
