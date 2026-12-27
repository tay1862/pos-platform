import 'dart:io';
import 'dart:typed_data';

import 'legacy_raster.dart';
import 'test_slip.dart';

/// A socket acknowledgment is never proof of physical paper. No outcome here
/// authorizes automatic retry, drawer commands, or a confirmed print.
enum DiagnosticOutcome { notSent, unconfirmed }

typedef DiagnosticResult = ({
  DiagnosticOutcome outcome,
  int bytesOffered,
  String detail,
});

/// An explicitly configured, documented raw ESC/POS local printer. This
/// feasibility probe is deliberately not a discovery scanner or production spool.
class LanPrinterCandidate {
  LanPrinterCandidate({
    required String ipv4,
    required this.port,
    required this.widthDots,
  }) : address = _validatedPrivateIpv4(ipv4) {
    if (port < 1 || port > 65535) throw ArgumentError.value(port, 'port');
    if (![384, 512, 576].contains(widthDots)) {
      throw ArgumentError.value(widthDots, 'widthDots');
    }
  }
  final InternetAddress address;
  final int port, widthDots;

  static InternetAddress _validatedPrivateIpv4(String value) {
    final parts = value.split('.');
    final octets = parts.map(int.tryParse).toList();
    if (parts.length != 4 ||
        octets.any((x) => x == null || x < 0 || x > 255) ||
        parts.asMap().entries.any((e) => e.value != octets[e.key].toString())) {
      throw ArgumentError(
        'Enter the printer’s documented private IPv4 address.',
      );
    }
    final a = octets[0]!;
    final b = octets[1]!;
    final isPrivate =
        a == 10 || (a == 172 && b >= 16 && b <= 31) || (a == 192 && b == 168);
    if (!isPrivate || octets[3] == 0 || octets[3] == 255) {
      throw ArgumentError('Private unicast printer address required.');
    }
    return InternetAddress(value, type: InternetAddressType.IPv4);
  }
}

Uint8List syntheticRasterBytes(TestSlipRaster slip, int widthDots) {
  if (!RegExp(r'^FND04-[A-Z0-9-]+-[0-9]{2}$').hasMatch(slip.testId) ||
      slip.width != widthDots) {
    throw ArgumentError('Only the selected synthetic FND04 slip is permitted.');
  }
  final bands = encodeLegacyRaster(
    rgba: slip.rgba,
    width: slip.width,
    height: slip.height,
    maxBandRows: 64,
  );
  final bytes = BytesBuilder(copy: false);
  for (final band in bands) {
    bytes.add(band);
  }
  final result = bytes.takeBytes();
  if (result.length > 160000) throw StateError('Diagnostic payload too large');
  return result;
}

typedef DiagnosticSocketConnector = Future<Socket> Function(
  InternetAddress address,
  int port,
  Duration timeout,
);

Future<Socket> _connect(InternetAddress address, int port, Duration timeout) =>
    Socket.connect(address, port, timeout: timeout);

/// Explicit single attempt. The caller owns the actual hardware confirmation;
/// all post-write outcomes, including successful flush, remain unconfirmed.
Future<DiagnosticResult> sendSyntheticLanSlip(
  LanPrinterCandidate profile,
  TestSlipRaster slip, {
  DiagnosticSocketConnector connector = _connect,
  Duration connectTimeout = const Duration(seconds: 5),
  Duration ioTimeout = const Duration(seconds: 5),
}) async {
  final payload = syntheticRasterBytes(slip, profile.widthDots);
  Socket? socket;
  var offered = 0;
  try {
    socket = await connector(profile.address, profile.port, connectTimeout);
    // A possible asynchronous sink error is also handled by flush/close.
    final active = socket;
    active.done.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    offered = payload.length;
    active.add(payload);
    await active.flush().timeout(ioTimeout);
    await active.close().timeout(ioTimeout);
    return (
      outcome: DiagnosticOutcome.unconfirmed,
      bytesOffered: offered,
      detail:
          'Socket write completed; physically inspect the unique test slip.',
    );
  } catch (_) {
    return (
      outcome: offered == 0
          ? DiagnosticOutcome.notSent
          : DiagnosticOutcome.unconfirmed,
      bytesOffered: offered,
      detail: offered == 0
          ? 'No test bytes offered. Check the configured printer/connection.'
          : 'Interrupted or ambiguous send. Inspect paper; do not retry blindly.',
    );
  } finally {
    socket?.destroy();
  }
}
