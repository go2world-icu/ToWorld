import 'dart:async';
import 'dart:io';

import 'package:fl_clash/xboard/infrastructure/network/domain_racing_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class _HttpClient extends Mock implements HttpClient {}

class _HttpRequest extends Mock implements HttpClientRequest {}

class _HttpResponse extends Mock implements HttpClientResponse {}

class _HttpHeaders extends Mock implements HttpHeaders {}

class _HttpOverrides extends HttpOverrides {
  _HttpOverrides(this.client);

  final HttpClient client;

  @override
  HttpClient createHttpClient(SecurityContext? context) => client;
}

Future<DomainRacingResult?> _race(
  HttpClient client,
  List<String> domains, {
  List<String>? proxyUrls,
}) => HttpOverrides.runWithHttpOverrides(
  () => DomainRacingService.raceSelectFastestDomain(
    domains,
    proxyUrls: proxyUrls,
  ),
  _HttpOverrides(client),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('all direct domain probes start before proxy attempts', () async {
    final client = _HttpClient();
    final startedHosts = <String>[];
    final pending = <Completer<HttpClientRequest>>[];
    final threeStarted = Completer<void>();
    var release = false;
    registerFallbackValue(Uri.parse('https://fallback.invalid'));
    when(() => client.headUrl(any())).thenAnswer((invocation) {
      if (release) return Future.error(const SocketException('stop'));
      final uri = invocation.positionalArguments.single as Uri;
      startedHosts.add(uri.host);
      final completer = Completer<HttpClientRequest>();
      pending.add(completer);
      if (startedHosts.length == 3) threeStarted.complete();
      return completer.future;
    });

    final race = _race(
      client,
      ['https://a.invalid', 'https://b.invalid'],
      proxyUrls: const ['socks5://127.0.0.1:1080', 'socks5://127.0.0.1:1081'],
    );
    await threeStarted.future.timeout(const Duration(seconds: 5));

    expect(startedHosts.toSet(), {'a.invalid', 'b.invalid'});
    release = true;
    for (final completer in pending) {
      if (!completer.isCompleted) {
        completer.completeError(const SocketException('stop'));
      }
    }
    expect(await race.timeout(const Duration(seconds: 5)), isNull);
  });

  test(
    'root HEAD probe accepts redirects without reading guest config',
    () async {
      final client = _HttpClient();
      final request = _HttpRequest();
      final response = _HttpResponse();
      registerFallbackValue(Uri.parse('https://fallback.invalid'));
      when(() => client.headUrl(any())).thenAnswer((_) async => request);
      when(() => request.headers).thenReturn(_HttpHeaders());
      when(() => request.close()).thenAnswer((_) async => response);
      when(() => response.statusCode).thenReturn(HttpStatus.movedPermanently);

      final result = await _race(client, ['https://panel.invalid']);

      expect(result?.domain, 'https://panel.invalid');
      verify(
        () => client.headUrl(Uri.parse('https://panel.invalid/')),
      ).called(1);
      verifyNever(() => client.getUrl(any()));
    },
  );

  test('root HEAD probe rejects a server error response', () async {
    final client = _HttpClient();
    final request = _HttpRequest();
    final response = _HttpResponse();
    registerFallbackValue(Uri.parse('https://fallback.invalid'));
    when(() => client.headUrl(any())).thenAnswer((_) async => request);
    when(() => request.headers).thenReturn(_HttpHeaders());
    when(() => request.close()).thenAnswer((_) async => response);
    when(() => response.statusCode).thenReturn(HttpStatus.badGateway);

    final result = await _race(client, ['https://panel.invalid']);

    expect(result, isNull);
  });
}
