# FND-04 — Printer feasibility (hardware gate)

**Status:** IN_PROGRESS / hardware NOT_RUN. Depends only on FND-01; independently eligible while FND-03's final build/device tests continue. Isolated branch foundation/fnd-04 from accepted FND-02 main `950fd0b528f6699bacf250fd42e870c3f83dc883`. This task does not implement the OPS-07 durable dispatcher/queue, enable real printing, or deploy anything.

## Exact owned printer and interface

Owner has previously described an 80 mm DPDA/DRPDA M804 Bluetooth + USB receipt printer. No verified manufacturer/firmware/self-test record, service UUID, BLE characteristic, certified MFi protocol, LAN port, paper width in dots, or cutter behavior for the physical unit. Similar M804 variants and retailer listings are not proof. A retail listing suggests USB+Bluetooth is intended for Android and USB+LAN for iOS Loyverse, but actual hardware remains unknown.

Official technical references:
- [Android BluetoothSocket](https://developer.android.com/reference/android/bluetooth/BluetoothSocket) documents RFCOMM sockets. If the actual unit advertises SPP/RFCOMM, existing Android is the candidate. Confirm permissions, bonding, service UUID/profile, command/status protocol and buffer limits; don't assume pairing or stream write proves paper output.
- [Apple Core Bluetooth classic/BR-EDR](https://developer.apple.com/videos/play/wwdc2019/901/?time=377) explains GATT over classic devices; generic legacy SPP is not established by Bluetooth pairing. [External Accessory](https://developer.apple.com/documentation/externalaccessory) requires a compatible MFi accessory/protocol. BLE GATT or verified vendor SDK could be supported, but exact characteristic/transport proof is necessary. No arbitrary writeto opaque BLE characteristics.
- [Loyverse supported printers](https://help.loyverse.com/help/supported-printers) and [other iOS printers](https://help.loyverse.com/help/how-set-other-printers-iOS) distinguish verified models and Ethernet options. A generic Bluetooth model working on Android is not evidence for direct iPhone support.
- [Epson ESC/POS command reference](https://download4.epson.biz/sec_pubs/pos/reference_en/escpos/commands.html) marks legacy GS v 0 obsolete. Offline fixture framing is only a compatibility candidate if actual printer documentation/self-test confirms it, never an assumed M804 driver. Modern graphics commands require supported model evidence.

## Software preparation

`packages/printing` contains an offline-only synthetic Flutter multilingual slip renderer and pure Dart one-bit legacy ESC/POS raster band encoder, no printer transport/status or automatic send. Candidate widths 384/512/576 dots, explicit 1–10 unique fixture sequence, visibly NOT A SALE in Lao/EN/Thai, long modifier wrapping, integer LAK example and edge marks; bit framing validated by planned pure unit tests. No cutter, drawer or device reset command. Actual Flutter font/image tests written but **not run yet**. Hosted targeted run 52063379421 reached pinned Flutter/Dart, resolved and retained the lockfile, and formatted four Dart files. Static analysis stopped on one curly-braces style lint in test_slip.dart:115 before tests. The CI snapshot artifact 17957007812 was retrieved, SHA-256 verified, and its formatted sources plus lockfile retained; the single missing braces issue was fixed. Re-run pending; no test pass claimed. The bytes are a candidate only, not physically printed evidence.

## Owner evidence needed — safe sequence

1. Send a photo of the model sticker and back port panel, and printer self-test printout if available. Redact serial/MAC if desired; do not reset printer, change real Loyverse settings, or guess self-test button sequences without exact manual.
2. Record available Android and iPhone models/OS. Confirm if an existing Android staff device can temporarily act as the single print dispatcher. If direct iPhone printing is unverified, this is only a proposed no-purchase fallback, not an approved decision.
3. Verify actual printer interface/firmware/protocol and printable width by manufacturer/manual or observed controlled physical diagnostics. On empty staged test only, confirm appropriate OS transport, no automatic cutter/drawer commands unless capability specifically verified.
4. Print 10 consecutive unique TEST ONLY slips per actually supported OS/transport. Photograph each or an unbroken numbered strip and retain printed bytes/fixture build identity. Inspect Lao tone/vowel marks, Thai combining marks, English, kip symbol/number, long names/modifiers, left/right margin. Record paper width/dots, actual output, failures and whether cut/drawer are supported.
5. Record paper-out, disconnect before send, ambiguous mid-send, reconnect, duplicate claim, app kill and explicit COPY test. Do not blindly retry unknown output, and no real payment or duplicate kitchen ticket. Durable central fencing, audit and printer jobs belong to OPS-07. If physical output cannot be confirmed, mark UNKNOWN, review manually.
6. If exact M804 iPhone transport does not work and actual Android or LAN alternative is validated, obtain explicit owner approval for the alternate dispatcher before field rollout. No purchase or new printer inferred.

No physical acceptance has occurred. FND-04 remains IN_PROGRESS/NOT_RUN for physical compatibility and blocks Gate A unless approved validated fallback. Do not report an Android/iOS or paper-slip pass from raster bytes or pairing alone.
