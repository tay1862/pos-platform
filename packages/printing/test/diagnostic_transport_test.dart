import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pos_printing/pos_printing.dart';

void main() {
  TestSlipRaster fixture() => TestSlipRaster(
    testId: 'FND04-TEST-01',
    width: 384,
    height: 2,
    rgba: Uint8List(384 * 2 * 4)..fillRange(0, 384 * 2 * 4, 255),
    png: Uint8List(0),
  );

  test('LAN profile accepts private numeric IP only, no scan or DNS', () {
    for (final ip in ['192.168.1.10', '10.0.0.2', '172.16.0.2']) {
      expect(
        LanPrinterCandidate(
          ipv4: ip,
          port: 9100,
          widthDots: 384,
        ).address.address,
        ip,
      );
    }
    for (final ip in [
      '8.8.8.8',
      '127.0.0.1',
      '192.168.1.255',
      '192.168.1.0',
      '192.168.01.2',
      'localhost',
      '1.2.3',
      '::1',
    ]) {
      expect(
        () => LanPrinterCandidate(ipv4: ip, port: 9100, widthDots: 384),
        throwsArgumentError,
      );
    }
  });

  test(
    'actual socket receives exact synthetic raster, not paper confirmation',
    () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final received = server.first.then((peer) async {
        final data = await peer.expand((chunk) => chunk).toList();
        await peer.close();
        return data;
      });
      final profile = LanPrinterCandidate(
        ipv4: '192.168.1.10',
        port: 9100,
        widthDots: 384,
      );
      final slip = fixture();
      try {
        final result = await sendSyntheticLanSlip(
          profile,
          slip,
          connector: (_, _, timeout) => Socket.connect(
            InternetAddress.loopbackIPv4,
            server.port,
            timeout: timeout,
          ),
        );
        expect(
          await received.timeout(const Duration(seconds: 5)),
          syntheticRasterBytes(slip, 384),
        );
        expect(result.outcome, DiagnosticOutcome.unconfirmed);
        expect(result.bytesOffered, syntheticRasterBytes(slip, 384).length);
      } finally {
        await server.close();
      }
    },
  );

  test('connect failure is not sent; never claim print or retry', () async {
    final result = await sendSyntheticLanSlip(
      LanPrinterCandidate(ipv4: '192.168.1.10', port: 9100, widthDots: 384),
      fixture(),
      connector: (_, _, _) async => throw const SocketException('test'),
    );
    expect(result.outcome, DiagnosticOutcome.notSent);
    expect(result.bytesOffered, 0);
    expect(() => syntheticRasterBytes(fixture(), 576), throwsArgumentError);
  });
}
