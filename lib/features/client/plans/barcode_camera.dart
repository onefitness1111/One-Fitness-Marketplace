import "package:flutter/material.dart";
import "package:mobile_scanner/mobile_scanner.dart";

/// The device camera. Tests pass their own preview instead of this.
class BarcodeDeviceCamera extends StatelessWidget {
  const BarcodeDeviceCamera({super.key, required this.onCode});

  final ValueChanged<String> onCode;

  @override
  Widget build(BuildContext context) {
    return MobileScanner(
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
