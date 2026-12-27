import 'package:dio/dio.dart';

class ForkRelease {
  const ForkRelease({required this.tag, this.body = ''});

  final String tag;
  final String body;
}

class ForkReleaseDownload {
  const ForkReleaseDownload({
    required this.uri,
    required this.sha256,
    required this.size,
    this.fileName,
    this.headers = const {},
  });

  final Uri uri;
  final String sha256;
  final int size;
  final String? fileName;
  final Map<String, String> headers;
}

abstract interface class ForkStableReleaseSource {
  Future<ForkRelease?> latestStable(Dio client);

  Future<ForkReleaseDownload?> downloadFor(
    String tag,
    String fileName,
    Dio client,
  );

  Future<Uri?> releaseLink(String tag, Dio client);
}
