import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

const caBundleAsset = 'concord/assets/ca-certificates.crt';
const caBundleWorkflow = '.github/workflows/build.yaml';
const _caBundleUrl = 'https://curl.se/ca/';
const _caBundleDir = '.dart_tool/ca_bundle';
const _pemHeader = '-----BEGIN CERTIFICATE-----';

final class CaBundlePins {
  const CaBundlePins({required this.name, required this.sha256});

  final String name;
  final String sha256;
}

final class CaBundleException implements Exception {
  const CaBundleException(this.message);

  final String message;

  @override
  String toString() => message;
}

CaBundlePins loadCaBundlePins(Directory root) {
  final source = File(p.join(root.path, caBundleWorkflow));
  final Object? document;
  try {
    document = loadYaml(source.readAsStringSync());
  } on Object catch (error) {
    throw CaBundleException('cannot read $caBundleWorkflow: $error');
  }
  final Object? env = document is Map ? document['env'] : null;
  if (env is! Map) {
    throw const CaBundleException('$caBundleWorkflow has no env block');
  }
  final name = env['CA_BUNDLE'];
  final checksum = env['CA_BUNDLE_SHA256'];
  if (name is! String || !RegExp(r'^[A-Za-z0-9._-]+$').hasMatch(name)) {
    throw const CaBundleException('invalid CA_BUNDLE pin');
  }
  if (checksum is! String || !RegExp(r'^[0-9a-f]{64}$').hasMatch(checksum)) {
    throw const CaBundleException('invalid CA_BUNDLE_SHA256 pin');
  }
  return CaBundlePins(name: name, sha256: checksum);
}

String sha256Hex(List<int> bytes) => sha256.convert(bytes).toString();

int certificateCount(List<int> bytes) {
  final text = latin1.decode(bytes);
  return RegExp(_pemHeader, multiLine: true).allMatches(text).length;
}

int verifyBundleBytes(Uint8List bytes, CaBundlePins pins) {
  if (bytes.isEmpty) {
    throw CaBundleException('${pins.name} is empty');
  }
  final actual = sha256Hex(bytes);
  if (actual != pins.sha256) {
    throw CaBundleException(
      '${pins.name} checksum $actual does not match ${pins.sha256}',
    );
  }
  final certificates = certificateCount(bytes);
  if (certificates == 0) {
    throw CaBundleException('${pins.name} contains no PEM certificates');
  }
  return certificates;
}

Future<int> verifyCaBundleFile(Directory root) async {
  final pins = loadCaBundlePins(root);
  final bundle = File(p.join(root.path, caBundleAsset));
  if (!await bundle.exists()) {
    throw const CaBundleException('$caBundleAsset is missing');
  }
  return verifyBundleBytes(await bundle.readAsBytes(), pins);
}

Future<Uint8List> pinnedBundleBytes(
  Directory root, {
  HttpClient? client,
}) async {
  final pins = loadCaBundlePins(root);
  final bundle = File(p.join(root.path, caBundleAsset));
  if (await bundle.exists()) {
    final bytes = await bundle.readAsBytes();
    if (bytes.isNotEmpty) {
      verifyBundleBytes(bytes, pins);
      return bytes;
    }
  }
  final cache = File(p.join(root.path, _caBundleDir, pins.name));
  if (await cache.exists()) {
    final cached = await cache.readAsBytes();
    if (cached.isNotEmpty) {
      try {
        verifyBundleBytes(cached, pins);
        return cached;
      } on CaBundleException {
        await cache.delete();
      }
    }
  }
  final downloaded = await _downloadBundle(pins, client: client);
  await cache.parent.create(recursive: true);
  await cache.writeAsBytes(downloaded, flush: true);
  return downloaded;
}

Future<bool> ensureCaBundle(
  Directory root, {
  String? token,
  HttpClient? client,
}) async {
  final pins = loadCaBundlePins(root);
  final bundle = File(p.join(root.path, caBundleAsset));
  final exists = await bundle.exists();
  final bytes = exists ? await bundle.readAsBytes() : Uint8List(0);
  var populated = false;
  if (bytes.isEmpty) {
    final pinned = await pinnedBundleBytes(root, client: client);
    await bundle.parent.create(recursive: true);
    final temp = File('${bundle.path}.tmp');
    await temp.writeAsBytes(pinned, flush: true);
    if (await bundle.exists()) await bundle.delete();
    await temp.rename(bundle.path);
    await _writeMarker(root, 'populated', pins.sha256);
    populated = true;
  } else {
    verifyBundleBytes(bytes, pins);
  }
  if (token != null && token.isNotEmpty) {
    await _writeLease(root, token);
  }
  return populated;
}

Future<bool> restoreCaBundle(Directory root, {required String token}) async {
  final lease = await _leaseFile(root, token);
  if (!await lease.exists()) return false;
  await lease.delete();
  final leases = Directory(p.join(root.path, _caBundleDir, 'leases'));
  if (leases.existsSync() && leases.listSync().isNotEmpty) return false;
  final marker = File(p.join(root.path, _caBundleDir, 'populated'));
  if (!await marker.exists()) return false;
  final bundle = File(p.join(root.path, caBundleAsset));
  if (await bundle.exists()) {
    await bundle.writeAsBytes(const [], flush: true);
  }
  await marker.delete();
  return true;
}

Future<bool> restoreAllCaBundles(Directory root) async {
  final leases = Directory(p.join(root.path, _caBundleDir, 'leases'));
  if (leases.existsSync()) {
    for (final entry in leases.listSync()) {
      if (entry is File) entry.deleteSync();
    }
  }
  final marker = File(p.join(root.path, _caBundleDir, 'populated'));
  if (!marker.existsSync()) return false;
  final bundle = File(p.join(root.path, caBundleAsset));
  if (bundle.existsSync()) bundle.writeAsBytesSync(const []);
  marker.deleteSync();
  return true;
}

final class CaBundleLease {
  CaBundleLease._(this.root, this.token);

  final Directory root;
  final String token;
  var _released = false;

  static Future<CaBundleLease> acquire(Directory root) async {
    final token = 'dart-$pid-${DateTime.now().microsecondsSinceEpoch}';
    await ensureCaBundle(root, token: token);
    return CaBundleLease._(root, token);
  }

  Future<void> release() async {
    if (_released) return;
    _released = true;
    await restoreCaBundle(root, token: token);
  }
}

Future<void> verifyArtifactContainsBundle(
  File artifact,
  Uint8List bundle,
) async {
  if (!await artifact.exists()) {
    throw CaBundleException('artifact ${artifact.path} is missing');
  }
  final bytes = await artifact.readAsBytes();
  if (!containsBundle(bytes, bundle)) {
    throw CaBundleException(
      'artifact ${artifact.path} does not contain the pinned CA bundle',
    );
  }
}

bool containsBundle(Uint8List haystack, Uint8List needle) {
  if (needle.isEmpty || haystack.length < needle.length) return false;
  final probeLength = needle.length < 48 ? needle.length : 48;
  final probe = needle.sublist(0, probeLength);
  var start = 0;
  while (true) {
    final found = _indexOf(haystack, probe, start);
    if (found < 0) return false;
    if (found + needle.length <= haystack.length) {
      var matches = true;
      for (var i = 0; i < needle.length; i++) {
        if (haystack[found + i] != needle[i]) {
          matches = false;
          break;
        }
      }
      if (matches) return true;
    }
    start = found + 1;
  }
}

int _indexOf(Uint8List haystack, Uint8List needle, int start) {
  final first = needle[0];
  final limit = haystack.length - needle.length;
  for (var i = start; i <= limit; i++) {
    if (haystack[i] != first) continue;
    var matches = true;
    for (var j = 1; j < needle.length; j++) {
      if (haystack[i + j] != needle[j]) {
        matches = false;
        break;
      }
    }
    if (matches) return i;
  }
  return -1;
}

Future<List<String>> verifyApkCaBundle(File apk, Uint8List bundle) async {
  final archive = ZipDecoder().decodeBytes(
    await apk.readAsBytes(),
    verify: true,
  );
  final cores = [
    for (final file in archive.files)
      if (file.isFile &&
          file.name.startsWith('lib/') &&
          file.name.endsWith('/libconcord.so'))
        file,
  ];
  if (cores.isEmpty) {
    throw CaBundleException('${apk.path} contains no libconcord.so');
  }
  final checked = <String>[];
  for (final core in cores) {
    final bytes = core.readBytes();
    if (bytes == null || !containsBundle(bytes, bundle)) {
      throw CaBundleException(
        '${core.name} does not embed the pinned CA bundle',
      );
    }
    checked.add(core.name);
  }
  final assets = [
    for (final file in archive.files)
      if (file.isFile &&
          file.name.endsWith('concord/assets/ca-certificates.crt'))
        file,
  ];
  if (assets.isEmpty) {
    throw CaBundleException('${apk.path} contains no bundled CA asset');
  }
  for (final asset in assets) {
    final bytes = asset.readBytes();
    if (bytes == null || !_equalBytes(bytes, bundle)) {
      throw CaBundleException(
        '${asset.name} does not match the pinned CA bundle',
      );
    }
    checked.add(asset.name);
  }
  return checked;
}

Future<void> verifyIosAppCaBundle(Directory app, Uint8List bundle) async {
  if (!await app.exists()) {
    throw CaBundleException('iOS app ${app.path} is missing');
  }
  await verifyArtifactContainsBundle(
    File(p.join(app.path, 'PlugIns', 'PacketTunnel.appex', 'PacketTunnel')),
    bundle,
  );
  final asset = File(
    p.join(
      app.path,
      'Frameworks',
      'App.framework',
      'flutter_assets',
      'concord',
      'assets',
      'ca-certificates.crt',
    ),
  );
  if (!await asset.exists()) {
    throw CaBundleException('${asset.path} is missing');
  }
  if (!_equalBytes(await asset.readAsBytes(), bundle)) {
    throw const CaBundleException(
      'iOS bundled CA asset does not match the pinned CA bundle',
    );
  }
}

Future<void> verifyIpaCaBundle(File ipa, Uint8List bundle) async {
  final archive = ZipDecoder().decodeBytes(
    await ipa.readAsBytes(),
    verify: true,
  );
  final cores = [
    for (final file in archive.files)
      if (file.isFile &&
          RegExp(
            r'^Payload/[^/]+\.app/PlugIns/PacketTunnel\.appex/PacketTunnel$',
          ).hasMatch(file.name))
        file,
  ];
  if (cores.length != 1) {
    throw CaBundleException('${ipa.path} must contain one PacketTunnel binary');
  }
  final coreBytes = cores.single.readBytes();
  if (coreBytes == null || !containsBundle(coreBytes, bundle)) {
    throw CaBundleException('${ipa.path} PacketTunnel has no pinned CA bundle');
  }
  final assets = [
    for (final file in archive.files)
      if (file.isFile &&
          RegExp(
            r'^Payload/[^/]+\.app/Frameworks/App\.framework/flutter_assets/concord/assets/ca-certificates\.crt$',
          ).hasMatch(file.name))
        file,
  ];
  if (assets.length != 1) {
    throw CaBundleException('${ipa.path} must contain one bundled CA asset');
  }
  final assetBytes = assets.single.readBytes();
  if (assetBytes == null || !_equalBytes(assetBytes, bundle)) {
    throw CaBundleException(
      '${ipa.path} CA asset does not match the pinned CA',
    );
  }
}

Future<void> _writeLease(Directory root, String token) async {
  final file = await _leaseFile(root, token);
  await file.parent.create(recursive: true);
  await file.writeAsString(sha256Hex(utf8.encode(token)));
}

Future<File> _leaseFile(Directory root, String token) async {
  final name = sha256Hex(utf8.encode(token));
  return File(p.join(root.path, _caBundleDir, 'leases', name));
}

Future<void> _writeMarker(Directory root, String name, String value) async {
  final file = File(p.join(root.path, _caBundleDir, name));
  await file.parent.create(recursive: true);
  await file.writeAsString(value);
}

Future<Uint8List> _downloadBundle(
  CaBundlePins pins, {
  HttpClient? client,
}) async {
  final http = client ?? HttpClient();
  try {
    final request = await http.getUrl(Uri.parse('$_caBundleUrl${pins.name}'));
    request
      ..followRedirects = true
      ..maxRedirects = 5
      ..headers.set(HttpHeaders.userAgentHeader, 'ToWorld-CA-Bundle-Guard/1');
    final response = await request.close();
    if (response.statusCode != HttpStatus.ok) {
      throw CaBundleException(
        'failed to download ${pins.name}: HTTP ${response.statusCode}',
      );
    }
    final builder = BytesBuilder(copy: false);
    await for (final chunk in response) {
      builder.add(chunk);
      if (builder.length > 16 << 20) {
        throw const CaBundleException('CA bundle download is too large');
      }
    }
    final bytes = builder.takeBytes();
    verifyBundleBytes(bytes, pins);
    return bytes;
  } finally {
    if (client == null) http.close(force: true);
  }
}

bool _equalBytes(List<int> left, List<int> right) {
  if (left.length != right.length) return false;
  for (var i = 0; i < left.length; i++) {
    if (left[i] != right[i]) return false;
  }
  return true;
}

String _usage() =>
    '''
Usage: dart tool/ca_bundle.dart <command> [options]

Commands:
  ensure [--token TOKEN]  Populate and verify the pinned CA bundle.
  restore --token TOKEN  Release the build lease and restore the placeholder.
  restore --all          Clear all leases and restore the placeholder manually.
  verify                 Verify the populated CA bundle without changing it.
  inspect PATH           Verify an iOS app, IPA, APK, or embedded binary.
  run -- COMMAND...      Run a command with a verified CA bundle and clean up.
'''
        .trim();

String? _option(List<String> arguments, String name) {
  final index = arguments.indexOf(name);
  if (index < 0 || index + 1 >= arguments.length) return null;
  return arguments[index + 1];
}

Future<int> _runWithBundle(Directory root, List<String> command) async {
  if (command.isEmpty) throw const CaBundleException('run needs a command');
  final lease = await CaBundleLease.acquire(root);
  try {
    final process = await Process.start(
      command.first,
      command.skip(1).toList(),
      workingDirectory: root.path,
      mode: ProcessStartMode.inheritStdio,
    );
    return await process.exitCode;
  } finally {
    await lease.release();
  }
}

Future<void> main(List<String> arguments) async {
  final root = Directory.current;
  if (arguments.isEmpty ||
      arguments.contains('--help') ||
      arguments.first == '-h') {
    stdout.writeln(_usage());
    exitCode = arguments.isEmpty ? 64 : 0;
    return;
  }
  try {
    switch (arguments.first) {
      case 'ensure':
        final token = _option(arguments, '--token');
        final populated = await ensureCaBundle(root, token: token);
        final pins = loadCaBundlePins(root);
        final count = await verifyCaBundleFile(root);
        stdout.writeln(
          '${populated ? 'fetched' : 'verified'} ${pins.name}: '
          '$count certificates, sha256 ${pins.sha256}',
        );
      case 'restore':
        final token = _option(arguments, '--token');
        final restored = arguments.contains('--all')
            ? await restoreAllCaBundles(root)
            : token == null || token.isEmpty
            ? throw const CaBundleException('restore requires --token or --all')
            : await restoreCaBundle(root, token: token);
        if (restored) {
          stdout.writeln('restored the empty CA bundle placeholder');
        }
      case 'verify':
        final pins = loadCaBundlePins(root);
        final count = await verifyCaBundleFile(root);
        stdout.writeln(
          'verified ${pins.name}: $count certificates, sha256 ${pins.sha256}',
        );
      case 'inspect':
        if (arguments.length != 2) {
          throw const CaBundleException('inspect expects one path');
        }
        final target = arguments[1];
        final bundle = await pinnedBundleBytes(root);
        final path = File(target);
        if (await path.exists()) {
          if (path.path.endsWith('.apk')) {
            final checked = await verifyApkCaBundle(path, bundle);
            stdout.writeln('verified APK CA bundle: ${checked.join(', ')}');
          } else if (path.path.endsWith('.ipa')) {
            await verifyIpaCaBundle(path, bundle);
            stdout.writeln('verified IPA PacketTunnel and CA asset');
          } else {
            await verifyArtifactContainsBundle(path, bundle);
            stdout.writeln('verified embedded CA bundle: ${path.path}');
          }
        } else if (Directory(target).existsSync()) {
          final app = Directory(target);
          await verifyIosAppCaBundle(app, bundle);
          stdout.writeln('verified iOS app CA bundle: ${app.path}');
        } else {
          throw CaBundleException(
            'inspect path does not exist: ${arguments[1]}',
          );
        }
      case 'run':
        final separator = arguments.indexOf('--');
        if (separator < 0) {
          throw const CaBundleException('run requires -- before the command');
        }
        final code = await _runWithBundle(
          root,
          arguments.sublist(separator + 1),
        );
        exitCode = code;
      default:
        throw CaBundleException('unknown command ${arguments.first}');
    }
  } on CaBundleException catch (error) {
    stderr.writeln('ca-bundle: $error');
    exitCode = 1;
  } on Object catch (error) {
    stderr.writeln('ca-bundle: $error');
    exitCode = 1;
  }
}
