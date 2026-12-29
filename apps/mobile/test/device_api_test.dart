import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pos_mobile/auth/device_api.dart';

const _syntheticId = '00000000-0000-4000-8000-000000000124';
const _access = 'CCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCC';
const _refresh = 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA';

void main() {
  test('device API requires an HTTPS origin with no credentials or path', () {
    for (final origin in [
      'http://127.0.0.1',
      'https://other.example.test/service',
      'https://user@other.example.test',
      'https://other.example.test?redirect',
    ]) {
      expect(() => HttpDeviceApi(origin), throwsFormatException);
    }
  });

  test('a refused connection reports a refresh that was never sent', () async {
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = socket.port;
    await socket.close();
    final api = HttpDeviceApi('https://127.0.0.1:$port');
    addTearDown(api.close);
    await expectLater(
      api.refresh(_refresh),
      throwsA(
        isA<DeviceAuthFailure>().having(
          (failure) => failure.issue,
          'issue',
          DeviceAuthIssue.connectionUnavailable,
        ),
      ),
    );
  });

  test(
    'device auth uses the real TLS transport and exact API headers and bodies',
    () async {
      final work = await Directory.systemTemp.createTemp(
        'pos-device-https-test-',
      );
      addTearDown(() => work.delete(recursive: true));
      final privateKey = '${work.path}/fixture.key';
      final certificate = '${work.path}/fixture.crt';
      final openssl = await Process.run('openssl', [
        'req',
        '-newkey',
        'rsa:2048',
        '-nodes',
        '-x509',
        '-days',
        '1',
        '-subj',
        '/CN=localhost',
        '-addext',
        'subjectAltName=DNS:localhost',
        '-keyout',
        privateKey,
        '-out',
        certificate,
      ]);
      expect(openssl.exitCode, 0);
      final server = await HttpServer.bindSecure(
        InternetAddress.loopbackIPv4,
        0,
        SecurityContext()
          ..useCertificateChain(certificate)
          ..usePrivateKey(privateKey),
      );
      addTearDown(() => server.close(force: true));
      final origin = 'https://localhost:${server.port}';
      final identity = {
        'tenant_id': _syntheticId,
        'store_id': _syntheticId,
        'user_id': _syntheticId,
        'membership_id': _syntheticId,
        'device_id': _syntheticId,
        'role': 'STAFF',
        'permission_epoch': 1,
      };
      final grant = {
        'identity': identity,
        'access_token': _access,
        'refresh_token': _refresh,
        'expires_in': 900,
      };
      final releaseResponse = Completer<void>();
      addTearDown(() {
        if (!releaseResponse.isCompleted) releaseResponse.complete();
      });
      final calls =
          <
            ({
              String path,
              String method,
              String? origin,
              String? bearer,
              Object? body,
            })
          >[];
      server.listen((request) async {
        final content = await utf8.decoder.bind(request).join();
        final body = content.isEmpty ? null : jsonDecode(content);
        final path = request.uri.path;
        calls.add((
          path: path,
          method: request.method,
          origin: request.headers.value('origin'),
          bearer: request.headers.value(HttpHeaders.authorizationHeader),
          body: body,
        ));
        if (path == '/v1/auth/refresh' &&
            (body as Map)['refresh_token'] == 'wait-for-response') {
          await releaseResponse.future;
          try {
            await request.response.close();
          } on IOException {
            // The client can close this connection when its deadline elapses.
          }
          return;
        }
        request.response.headers.contentType = ContentType.json;
        if (path == '/v1/auth/pin/verify' && (body as Map)['pin'] == '123456') {
          request.response.statusCode = 429;
          request.response.headers.set(HttpHeaders.retryAfterHeader, '10');
        } else if (path == '/v1/auth/activate' &&
            (body as Map)['code'] == 'redirect') {
          request.response.statusCode = 307;
          request.response.headers.set(
            HttpHeaders.locationHeader,
            '$origin/elsewhere',
          );
        } else {
          final data = switch (path) {
            '/v1/auth/activate' || '/v1/auth/refresh' => grant,
            '/v1/auth/pin/verify' => {'status': 'pin_verified'},
            '/v1/me' => identity,
            '/v1/auth/logout' => {'status': 'revoked'},
            _ => <String, Object?>{},
          };
          request.response.statusCode = path == '/v1/auth/activate' ? 201 : 200;
          request.response.write(
            jsonEncode({'data': data, 'request_id': _syntheticId}),
          );
        }
        await request.response.close();
      });
      final trust = SecurityContext(withTrustedRoots: false)
        ..setTrustedCertificates(certificate);
      final api = HttpDeviceApi(origin, client: HttpClient(context: trust));
      addTearDown(api.close);

      final active = await api.activate(
        code: 'synthetic',
        pin: '516209',
        name: 'Fixture handset',
        platform: 'android',
      );
      expect(active.identity.role, DeviceRole.staff);
      expect(active.ttl, const Duration(minutes: 15));
      expect((await api.refresh(active.refresh)).access, _access);
      await api.verifyPin(active.access, '516209');
      expect((await api.identify(active.access)).permissionEpoch, 1);
      await api.revoke(active.access);
      await expectLater(
        api.verifyPin(active.access, '123456'),
        throwsA(
          isA<DeviceAuthFailure>()
              .having(
                (error) => error.issue,
                'issue',
                DeviceAuthIssue.rateLimited,
              )
              .having(
                (error) => error.retryAfter,
                'retryAfter',
                const Duration(seconds: 10),
              ),
        ),
      );
      await expectLater(
        api.activate(
          code: 'redirect',
          pin: '516209',
          name: 'Fixture handset',
          platform: 'android',
        ),
        throwsA(
          isA<DeviceAuthFailure>().having(
            (error) => error.issue,
            'issue',
            DeviceAuthIssue.unavailable,
          ),
        ),
      );

      expect(calls.map((call) => call.path), [
        '/v1/auth/activate',
        '/v1/auth/refresh',
        '/v1/auth/pin/verify',
        '/v1/me',
        '/v1/auth/logout',
        '/v1/auth/pin/verify',
        '/v1/auth/activate',
      ]);
      expect(calls.every((call) => call.origin == null), isTrue);
      expect(calls[0].body, {
        'code': 'synthetic',
        'pin': '516209',
        'name': 'Fixture handset',
        'platform': 'android',
      });
      expect(calls[1].body, {'refresh_token': _refresh});
      expect(calls[1].bearer, isNull);
      expect(calls[2].bearer, 'Bearer $_access');
      expect(calls[3].method, 'GET');
      expect(calls[4].bearer, 'Bearer $_access');

      final shortRequest = HttpDeviceApi(
        origin,
        client: HttpClient(context: trust),
        requestTimeout: const Duration(seconds: 1),
      );
      addTearDown(shortRequest.close);
      await expectLater(
        shortRequest.refresh('wait-for-response'),
        throwsA(
          isA<DeviceAuthFailure>().having(
            (failure) => failure.issue,
            'issue',
            DeviceAuthIssue.unavailable,
          ),
        ),
      );
      expect(calls.last.path, '/v1/auth/refresh');
      expect(calls.last.body, {'refresh_token': 'wait-for-response'});
      releaseResponse.complete();
    },
  );
}
