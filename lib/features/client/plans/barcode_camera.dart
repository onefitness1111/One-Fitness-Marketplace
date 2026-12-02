import "package:flutter/material.dart";
import "package:mobile_scanner/mobile_scanner.dart";

/// The device camera. Tests pass their own preview instead of this.
class BarcodeDeviceCamera extends StatelessWidget {
  const BarcodeDeviceCamera({super.key, required this.onCode, required this.controller});

  final ValueChanged<String> onCode;
  final MobileScannerController controller;

  @override
  Widget build(BuildContext context) {
    return MobileScanner(
      controller: controller,
      onDetect: (capture) {
        for (final barcode in capture.barcodes) {
          final raw = barcode.rawValue?.trim() ?? "";
          if (raw.isEmpty) continue;
          onCode(raw);
          return;
        }
      },
    );
  }
}
