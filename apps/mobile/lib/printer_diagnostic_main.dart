import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pos_printing/pos_printing.dart';

void main() => runApp(const PrinterDiagnosticApp());

class PrinterDiagnosticApp extends StatelessWidget {
  const PrinterDiagnosticApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    title: 'Kanghan Printer QA',
    theme: ThemeData(
      useMaterial3: true,
      colorSchemeSeed: const Color(0xff087f72),
    ),
    home: const PrinterDiagnosticScreen(),
  );
}

enum _Transport { lan, bluetooth }

class PrinterDiagnosticScreen extends StatefulWidget {
  const PrinterDiagnosticScreen({super.key});

  @override
  State<PrinterDiagnosticScreen> createState() =>
      _PrinterDiagnosticScreenState();
}

class _PrinterDiagnosticScreenState extends State<PrinterDiagnosticScreen> {
  static const _channel = MethodChannel('kanghan/qa_printer');
  final _host = TextEditingController();
  final _port = TextEditingController(text: '9100');
  final _runId = DateTime.now()
      .toUtc()
      .millisecondsSinceEpoch
      .toRadixString(36)
      .toUpperCase();
  final _attempted = <int>{};
  final _history = <String>[];
  _Transport _transport = _Transport.lan;
  List<Map<String, Object?>> _devices = [];
  String? _selected;
  int _width = 576;
  int _sequence = 1;
  bool _copy = false;
  bool _confirmed = false;
  bool _busy = false;
  String? _status;
  TestSlipRaster? _slip;

  @override
  void dispose() {
    _host.dispose();
    _port.dispose();
    super.dispose();
  }

  void _changed(VoidCallback change) {
    setState(() {
      change();
      _confirmed = false;
      _slip = null;
      _status = null;
    });
  }

  Future<void> _paired() async {
    setState(() => _busy = true);
    try {
      final allowed =
          await _channel.invokeMethod<bool>('requestPermission') ?? false;
      if (!allowed) {
        if (mounted) {
          setState(() => _status = 'ອະນຸຍາດ Nearby devices ແລ້ວກົດລອງໃໝ່.');
        }
        return;
      }
      final values = await _channel.invokeListMethod<Object?>('paired') ?? [];
      if (mounted) {
        setState(() {
          _devices = values
              .map((value) => Map<String, Object?>.from(value as Map))
              .toList();
          _selected = null;
          _confirmed = false;
          _slip = null;
          _status = _devices.isEmpty ? 'ບໍ່ພົບອຸປະກອນທີ່ pair ແລ້ວ.' : null;
        });
      }
    } on PlatformException catch (e) {
      if (mounted) {
        setState(() => _status = e.message ?? 'ກວດ Bluetooth ບໍ່ສຳເລັດ.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _preview() async {
    setState(() {
      _busy = true;
      _slip = null;
      _status = null;
    });
    try {
      final slip = await renderTestSlip(
        widthDots: _width,
        runId: _runId,
        sequence: _sequence,
        copy: _copy,
      );
      if (mounted) setState(() => _slip = slip);
    } catch (_) {
      if (mounted) setState(() => _status = 'ສ້າງຮູບບິນບໍ່ສຳເລັດ.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _send() async {
    final slip = _slip;
    if (_busy ||
        !_confirmed ||
        slip == null ||
        (_attempted.contains(_sequence) && !_copy)) {
      return;
    }
    // Validate configured address before recording a physical attempt.
    LanPrinterCandidate? lan;
    if (_transport == _Transport.lan) {
      try {
        lan = LanPrinterCandidate(
          ipv4: _host.text.trim(),
          port: int.parse(_port.text.trim()),
          widthDots: _width,
        );
      } catch (_) {
        setState(() => _status = 'ກວດ IP/port ຕາມຄູ່ມືເຄື່ອງພິມ.');
        return;
      }
    } else if (!Platform.isAndroid || _selected == null) {
      setState(() => _status = 'ເລືອກເຄື່ອງພິມ Bluetooth ທີ່ pair ແລ້ວ.');
      return;
    }
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('ສົ່ງບິນ TEST ONLY 1 ໃບ?'),
        content: Text(
          '${slip.testId}\nບໍ່ແມ່ນບິນຂາຍ. ກວດວ່າ Loyverse ບໍ່ກຳລັງພິມ.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('ຍົກເລີກ'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('ສົ່ງ 1 ຄັ້ງ'),
          ),
        ],
      ),
    );
    if (!mounted || accepted != true || _busy || !_confirmed) return;
    setState(() {
      _busy = true;
      _attempted.add(_sequence);
      _status = null;
    });
    try {
      DiagnosticResult result;
      if (lan != null) {
        result = await sendSyntheticLanSlip(lan, slip);
      } else {
        final native = await _channel.invokeMapMethod<String, Object?>('send', {
          'address': _selected,
          'bytes': syntheticRasterBytes(slip, _width),
          'profileConfirmed': true,
        });
        result = (
          outcome: native?['outcome'] == 'notSent'
              ? DiagnosticOutcome.notSent
              : DiagnosticOutcome.unconfirmed,
          bytesOffered: native?['bytesOffered'] as int? ?? 0,
          detail: native?['detail'] as String? ?? 'Unconfirmed attempt.',
        );
      }
      final text =
          '${slip.testId}${_copy ? ' COPY' : ''} · ${result.outcome.name} · ${result.bytesOffered} bytes offered\n${result.detail}';
      if (mounted) {
        setState(() {
          _status = text;
          _history.add(text);
        });
      }
    } catch (_) {
      // If a native channel disconnects, the paper outcome cannot be known.
      final text = '${slip.testId} · UNKNOWN. ກວດເຈ້ຍກ່ອນສົ່ງ COPY.';
      if (mounted) {
        setState(() {
          _status = text;
          _history.add(text);
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _confirmed = false;
          _slip = null;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('ເທສເຄື່ອງພິມ · QA')),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'TEST ONLY / NOT A SALE',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
          ),
          const Text('ບໍ່ມີການຮັບເງິນ, ບໍ່ມີການຕັດເຈ້ຍ/ເປີດລິ້ນຊັກອັດຕະໂນມັດ.'),
          const SizedBox(height: 12),
          DropdownButton<_Transport>(
            isExpanded: true,
            value: _transport,
            items: [
              const DropdownMenuItem(
                value: _Transport.lan,
                child: Text('LAN · private IPv4'),
              ),
              if (Platform.isAndroid)
                const DropdownMenuItem(
                  value: _Transport.bluetooth,
                  child: Text('Android Bluetooth · classic SPP'),
                ),
            ],
            onChanged: _busy
                ? null
                : (value) {
                    if (value != null) _changed(() => _transport = value);
                  },
          ),
          if (_transport == _Transport.lan) ...[
            TextField(
              controller: _host,
              enabled: !_busy,
              decoration: const InputDecoration(
                labelText: 'Printer IPv4 (ຕາມຄູ່ມື)',
              ),
              onChanged: (_) => _changed(() {}),
            ),
            TextField(
              controller: _port,
              enabled: !_busy,
              decoration: const InputDecoration(
                labelText: 'Raw TCP port (ຢືນຢັນກ່ອນ)',
              ),
              keyboardType: TextInputType.number,
              onChanged: (_) => _changed(() {}),
            ),
          ] else ...[
            OutlinedButton(
              onPressed: _busy ? null : _paired,
              child: const Text('ເບິ່ງລາຍການ Bluetooth ທີ່ pair ແລ້ວ'),
            ),
            DropdownButton<String>(
              isExpanded: true,
              value: _selected,
              items: [
                for (final d in _devices)
                  DropdownMenuItem(
                    value: d['address'] as String,
                    child: Text(
                      '${d['name']} · ${d['sppAdvertised'] == true ? 'SPP advertised' : 'SPP not confirmed'}',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: _busy
                  ? null
                  : (value) => _changed(() => _selected = value),
            ),
          ],
          const SizedBox(height: 8),
          const Text('ຂະໜາດຫົວພິມ (dots ຕາມ profile)'),
          DropdownButton<int>(
            value: _width,
            items: [
              for (final width in [384, 512, 576])
                DropdownMenuItem(value: width, child: Text('$width dots')),
            ],
            onChanged: _busy
                ? null
                : (v) {
                    if (v != null) _changed(() => _width = v);
                  },
          ),
          const Text('ລຳດັບໃບ TEST'),
          DropdownButton<int>(
            value: _sequence,
            items: [
              for (var n = 1; n <= 10; n++)
                DropdownMenuItem(value: n, child: Text('$n / 10')),
            ],
            onChanged: _busy
                ? null
                : (v) {
                    if (v != null) {
                      _changed(() {
                        _sequence = v;
                        _copy = false;
                      });
                    }
                  },
          ),
          CheckboxListTile(
            value: _copy,
            title: const Text('COPY · ກວດເຈ້ຍແລ້ວ ກ່ອນພິມຊ້ຳ'),
            onChanged: _busy ? null : (v) => _changed(() => _copy = v ?? false),
          ),
          OutlinedButton(
            onPressed: _busy ? null : _preview,
            child: const Text('ສ້າງຮູບບິນ TEST'),
          ),
          if (_slip case final slip?) Image.memory(slip.png),
          CheckboxListTile(
            title: const Text(
              'ຢືນຢັນຄູ່ມື/ໂປຣໄຟລ໌ວ່າຮອງຮັບ ESC/POS GS v 0 ແລະການເຊື່ອມຕໍ່ນີ້',
            ),
            subtitle: const Text('ຖ້າຍັງບໍ່ຮູ້ ໃຫ້ຢຸດຢູ່ຮູບ Preview.'),
            value: _confirmed,
            onChanged: _busy
                ? null
                : (v) => setState(() => _confirmed = v ?? false),
          ),
          FilledButton(
            onPressed:
                _busy ||
                    !_confirmed ||
                    _slip == null ||
                    (_attempted.contains(_sequence) && !_copy)
                ? null
                : _send,
            child: const Text('ສົ່ງ TEST ONLY 1 ໃບ'),
          ),
          if (_busy) const LinearProgressIndicator(),
          if (_status != null) SelectableText(_status!),
          if (_history.isNotEmpty)
            OutlinedButton(
              onPressed: () =>
                  Clipboard.setData(ClipboardData(text: _history.join('\n\n'))),
              child: const Text('Copy QA attempts'),
            ),
          const Text('Unconfirmed = ຕ້ອງກວດເຈ້ຍແທ້. ບໍ່ມີ retry ອັດຕະໂນມັດ.'),
        ],
      ),
    ),
  );
}
