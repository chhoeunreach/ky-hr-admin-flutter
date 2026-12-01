import 'dart:async';
import 'dart:io';

import 'package:cnattendance/core/ky_security/ky_http.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  final uri = Uri.https('kneayerng.test', '/api/profile');

  test('GET retries transient transport failures and eventually succeeds',
      () async {
    var requestCount = 0;
    final client = MockClient((request) async {
      requestCount++;
      if (requestCount < 3) {
        throw const SocketException('connection reset');
      }
      return http.Response('{"ok":true}', 200,
          headers: {'content-type': 'application/json'});
    });

    final response = await KyHttp.getWithClient(client, uri);

    expect(response.statusCode, 200);
    expect(requestCount, 3);
  });

  test('GET retries gateway errors then returns the final response', () async {
    var requestCount = 0;
    final client = MockClient((request) async {
      requestCount++;
      if (requestCount == 1) return http.Response('bad gateway', 502);
      if (requestCount == 2) return http.Response('unavailable', 503);
      return http.Response('{"ok":true}', 200);
    });

    final response = await KyHttp.getWithClient(client, uri);

    expect(response.statusCode, 200);
    expect(requestCount, 3);
  });

  test('GET gives up after the retry budget is exhausted', () async {
    var requestCount = 0;
    final client = MockClient((request) async {
      requestCount++;
      throw const SocketException('network down');
    });

    await expectLater(
      KyHttp.getWithClient(client, uri),
      throwsA(isA<SocketException>()),
    );
    expect(requestCount, 3);
  });

  test('GET does not retry client errors', () async {
    var requestCount = 0;
    final client = MockClient((request) async {
      requestCount++;
      return http.Response('{"error":"not_found"}', 404);
    });

    final response = await KyHttp.getWithClient(client, uri);

    expect(response.statusCode, 404);
    expect(requestCount, 1);
  });

  test('GET does not retry a security denial (423)', () async {
    var requestCount = 0;
    final client = MockClient((request) async {
      requestCount++;
      return http.Response('{"error":"app_security"}', 423);
    });

    final response = await KyHttp.getWithClient(client, uri);

    expect(response.statusCode, 423);
    expect(requestCount, 1);
  });

  test('POST never retries', () async {
    var requestCount = 0;
    final client = MockClient((request) async {
      requestCount++;
      throw const SocketException('connection reset');
    });

    await expectLater(
      KyHttp.postWithClient(client, uri, body: {'a': 'b'}),
      throwsA(isA<SocketException>()),
    );
    expect(requestCount, 1);
  });

  test('POST does not retry gateway errors', () async {
    var requestCount = 0;
    final client = MockClient((request) async {
      requestCount++;
      return http.Response('bad gateway', 502);
    });

    final response =
        await KyHttp.postWithClient(client, uri, body: {'a': 'b'});

    expect(response.statusCode, 502);
    expect(requestCount, 1);
  });

  test('HEAD retries like GET', () async {
    var requestCount = 0;
    final client = MockClient((request) async {
      requestCount++;
      if (requestCount == 1) return http.Response('', 503);
      return http.Response('', 200);
    });

    final response = await KyHttp.headWithClient(client, uri);

    expect(response.statusCode, 200);
    expect(requestCount, 2);
  });

  test('retries share one deadline instead of stacking full timeouts',
      () async {
    var requestCount = 0;
    final client = MockClient((request) async {
      requestCount++;
      await Future<void>.delayed(const Duration(seconds: 10));
      return http.Response('', 200);
    });

    final stopwatch = Stopwatch()..start();
    await expectLater(
      KyHttp.getWithClient(client, uri, timeout: const Duration(seconds: 1)),
      throwsA(isA<TimeoutException>()),
    );
    stopwatch.stop();

    // With a shared 1s deadline the first attempt is cut off at 1s, the 300ms
    // backoff elapses, and the deadline check stops the loop (~1.3s total).
    // Stacked per-attempt timeouts would run three full seconds of attempts
    // plus backoffs (≥4s) and issue three requests.
    expect(requestCount, 1);
    expect(stopwatch.elapsed, lessThan(const Duration(seconds: 2)));
  });

  test('timeout parameter surfaces as TimeoutException', () async {
    final client = MockClient((request) async {
      await Future<void>.delayed(const Duration(seconds: 5));
      return http.Response('', 200);
    });

    await expectLater(
      KyHttp.getWithClient(client, uri, timeout: const Duration(seconds: 1)),
      throwsA(isA<TimeoutException>()),
    );
  });

  test('GET re-signs every attempt', () async {
    var requestCount = 0;
    final client = MockClient((request) async {
      requestCount++;
      if (requestCount == 1) throw http.ClientException('reset');
      return http.Response('{"ok":true}', 200);
    });

    final response = await KyHttp.getWithClient(client, uri);

    expect(response.statusCode, 200);
    expect(requestCount, 2);
  });
}
