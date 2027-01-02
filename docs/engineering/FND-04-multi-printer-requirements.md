# FND-04 — Multi-model printer compatibility requirement clarification

**Owner direction:** 2027-01-02, Kanghan Valley POS. **Status:** requirement clarification, physical acceptance NOT_RUN. This supplement implements the owner's request for broad printer compatibility under [Master Blueprint v1.0 §8](../blueprint/POS_Master_Blueprint_v1.0.md), FND-04 and PRT-01/PRT-02. It does not replace the master blueprint, change task dependencies, certify a printer, or authorize release. [Owner direction and source review](https://github.com/tay1862/pos-platform/issues/13#issuecomment-8305059609).

## Requirements

| ID | Requirement | Acceptance |
|---|---|---|
| FND04-MP-01 | Support families by verified transport and capabilities, not by a hard-coded M804 model. Keep Android Bluetooth (classic SPP only when verified), Android/iOS Ethernet ESC/POS for fixed stations as preferred, and other transports only when verified. | Compatibility profile names actual model, firmware, supported OS/transport and limitations; unsupported/unverified paths are explicit. No promise of generic iOS Bluetooth or label-protocol compatibility. |
| FND04-MP-02 | Configure distinct named printers for cashier/receipt, kitchen, bar and cafe; use profile width, resolution, transport, status and cutter capabilities. Continue using the Blueprint's printer/dispatcher abstractions. | Printer profile and test-print behavior are demonstrable on the actual supported transport; station/routing validation remains under OPS-07 and its dependencies. No unverified status claims or live routing changes. |
| FND04-MP-03 | Support 58 mm and 80 mm receipt profiles, including hardware-independent Lao/Thai raster fallback; English, long menu/modifier names, readable spacing, margins and wrapping. Cutter and drawer only where capability is verified. Distinguish receipt thermal printers from label printers with different media/protocol. | Physical samples verify glyphs and layout, cut behavior if supported, and documented limitations. Do not infer printable width or language encoding from nominal paper width. |
| FND04-MP-04 | Retain Blueprint hardware acceptance: ten consecutive numbered TEST ONLY slips per actual supported OS/transport; paper-out/reconnect, uncertain mid-send, duplicate-claim, app-kill and COPY/failure behavior. | Record exact model/firmware, phone/OS, interface, candidate SHA, driver, photos and raw result. A synthetic test, vendor document, or Loyverse print is not Kanghan physical acceptance. Unsupported paths require an owner-approved physically validated fallback. |

## First compatibility candidates (not verified)

- DPDA/DRPDA M804 family, existing Bluetooth device; exact model, firmware, interface and receipt/label protocol remain unverified. Bluetooth pairing alone does not establish printable transport.
- Xprinter XP-A160H Ethernet variant: manufacturer lists 80 mm paper, 72 mm printable width, 203 dpi, 160 mm/s, partial auto-cut and order/error alerts, with interface variant selection required. [Manufacturer](https://www.xprinter.net/product/529.html).
- Xprinter model reported by owner as N186II: exact SKU unverified. The manufacturer lists XP-N160II (80 mm, 72 mm printable width, 203 dpi, 200 mm/s, USB+Ethernet variant); verify the ordered nameplate rather than equating the two. [Manufacturer](https://www.xprinter.net/product/508.html).
- [Xprinter 80 mm series manual](https://www.xprinter.net/companyfile/12.html) lists A160H, N160II and other models; a shared manual is evidence for investigation, not proof of every feature/transport. [Loyverse Ethernet setup reference](https://help.loyverse.com/help/how-ethernet-printer) and [generic iOS guidance](https://help.loyverse.com/help/how-set-other-printers-iOS) provide workflow reference only.

## Scope and readiness

No new implementation, native transport, signing/CI changes, physical testing, or release authorization follows from this requirement note. Prepare source-backed compatibility and evidence matrices first. Use the actual owner-approved, test-only device and signed reviewed diagnostic only after available; do not replace an existing POS installation or connect to real money/orders. FND-04 remains REVIEW, Gate A open; OPS-07/FIN-05/QA-03 dependencies are unchanged. Update the existing [FND-04 physical QA record](../qa/FND-04.md) when evidence is actually obtained.
