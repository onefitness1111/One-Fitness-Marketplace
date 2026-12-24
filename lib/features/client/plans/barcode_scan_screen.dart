import "package:flutter/material.dart";
import "package:mobile_scanner/mobile_scanner.dart";

import "../../../core/nutrition/open_food_facts.dart";
import "../../../core/nutrition/plate_weight.dart";
import "../../../core/theme/app_colors.dart";
import "../../../core/widgets/widgets.dart";
import "../../../data/models/food_log.dart";
import "barcode_camera.dart";

/// What the scanner hands back to the add-food sheet.
class BarcodeScanOutcome {
  const BarcodeScanOutcome.logged(this.item) : takePhoto = false, enterManually = false;
  const BarcodeScanOutcome.photo() : item = null, takePhoto = true, enterManually = false;
  const BarcodeScanOutcome.manual() : item = null, takePhoto = false, enterManually = true;

  final FoodLogItem? item;
  final bool takePhoto;
  final bool enterManually;
}

/// Camera, then a confirm step, or a miss when the lookup fails.
class BarcodeScanScreen extends StatefulWidget {
  const BarcodeScanScreen({
    super.key,
    required this.mealLabel,
    required this.lookup,
    this.camera,
    this.initial,
  });

  final String mealLabel;
  final Future<BarcodeLookup> Function(String code) lookup;

  /// Replaces the device camera. The widget calls the function with a code.
  final Widget Function(ValueChanged<String> onCode)? camera;

  /// Opens straight on a result. Screenshots and tests use this.
  final BarcodeLookup? initial;

  @override
  State<BarcodeScanScreen> createState() => _BarcodeScanScreenState();
}

enum _Phase { scan, loading, confirm, miss }

class _BarcodeScanScreenState extends State<BarcodeScanScreen> {
  late _Phase _phase;
  BarcodeLookup? _result;
  var _locked = false;

  @override
  void initState() {
    super.initState();
    _result = widget.initial;
    final initial = widget.initial;
    _phase = initial == null
        ? _Phase.scan
        : initial is BarcodeFound
            ? _Phase.confirm
            : _Phase.miss;
  }

  void _onCode(String code) {
    if (_locked || _phase != _Phase.scan) return;
    _locked = true;
    setState(() => _phase = _Phase.loading);
    widget.lookup(code).then((result) {
      if (!mounted) return;
      setState(() {
        _result = result;
        _phase = result is BarcodeFound ? _Phase.confirm : _Phase.miss;
      });
    });
  }

  void _scanAgain() {
    setState(() {
      _locked = false;
      _result = null;
      _phase = _Phase.scan;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: AppBar(
        backgroundColor: AppColors.bg,
        foregroundColor: AppColors.txt,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        title: Text(
          _phase == _Phase.confirm ? "Confirm serving" : "Scan barcode",
          style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18, color: AppColors.txt),
        ),
      ),
      body: switch (_phase) {
        _Phase.scan => _ScannerBody(
            onCode: _onCode,
            camera: widget.camera,
            onTypeInstead: () => Navigator.pop(context, const BarcodeScanOutcome.manual()),
          ),
        _Phase.loading => const _LookupWait(),
        _Phase.confirm => _ConfirmBody(
            mealLabel: widget.mealLabel,
            food: (_result! as BarcodeFound).food,
          ),
        _Phase.miss => _MissBody(
            offline: _result is BarcodeOffline,
            onScanAgain: _scanAgain,
          ),
      },
    );
  }
}

class _ScannerBody extends StatefulWidget {
  const _ScannerBody({required this.onCode, required this.camera, required this.onTypeInstead});

  final ValueChanged<String> onCode;
  final Widget Function(ValueChanged<String> onCode)? camera;
  final VoidCallback onTypeInstead;

  @override
  State<_ScannerBody> createState() => _ScannerBodyState();
}

class _ScannerBodyState extends State<_ScannerBody> with SingleTickerProviderStateMixin {
  late final AnimationController _sweep;
  MobileScannerController? _torch;
  var _lightOn = false;

  @override
  void initState() {
    super.initState();
    _sweep = AnimationController(vsync: this, duration: const Duration(milliseconds: 1800))..repeat(reverse: true);
    if (widget.camera == null) _torch = MobileScannerController();
  }

  @override
  void dispose() {
    _sweep.dispose();
    _torch?.dispose();
    super.dispose();
  }

  Future<void> _toggleLight() async {
    final torch = _torch;
    if (torch == null) {
      setState(() => _lightOn = !_lightOn);
      return;
    }
    try {
      await torch.toggleTorch();
    } catch (_) {}
    if (!mounted) return;
    setState(() => _lightOn = torch.value.torchState == TorchState.on);
  }

  @override
  Widget build(BuildContext context) {
    final preview = widget.camera?.call(widget.onCode) ??
        BarcodeDeviceCamera(onCode: widget.onCode, controller: _torch!);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 10),
          child: Text(
            "Point your camera at the barcode on the package",
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.txt, height: 1.35),
          ),
        ),
        Expanded(
          child: Stack(
            fit: StackFit.expand,
            children: [
              preview,
              IgnorePointer(
                child: Center(
                  child: SizedBox(
                    key: const Key("barcode-scan-frame"),
                    width: 260,
                    height: 150,
                    child: Stack(
                      children: [
                        DecoratedBox(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: AppColors.gold, width: 3),
                          ),
                          child: const SizedBox.expand(),
                        ),
                        AnimatedBuilder(
                          animation: _sweep,
                          builder: (context, _) {
                            return Positioned(
                              key: const Key("barcode-scan-line"),
                              left: 14,
                              right: 14,
                              top: 10 + (116 * _sweep.value),
                              child: Container(
                                height: 3,
                                color: Colors.white,
                              ),
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Text(
          "Hold the barcode inside the frame.",
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 13, color: AppColors.mute, height: 1.3),
        ),
        TextButton.icon(
          key: const Key("barcode-torch"),
          onPressed: _toggleLight,
          icon: Icon(_lightOn ? Icons.flash_on : Icons.flash_off, color: AppColors.gold, size: 20),
          label: Text(
            _lightOn ? "Light on" : "Light",
            style: TextStyle(color: AppColors.txt, fontWeight: FontWeight.w800),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: TextButton(
            key: const Key("barcode-type-instead"),
            onPressed: widget.onTypeInstead,
            child: Text(
              "Type it in instead",
              style: TextStyle(color: AppColors.txt, fontWeight: FontWeight.w800, fontSize: 15, decoration: TextDecoration.underline),
            ),
          ),
        ),
      ],
    );
  }
}

class _LookupWait extends StatelessWidget {
  const _LookupWait();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const CircularProgressIndicator(strokeWidth: 2, color: Color(0xFFD9D9D9)),
          const SizedBox(height: 14),
          Text("Looking up the barcode…", style: TextStyle(color: AppColors.txt, fontWeight: FontWeight.w700)),
        ],
      ),
    );
  }
}

class _ConfirmBody extends StatefulWidget {
  const _ConfirmBody({required this.mealLabel, required this.food});

  final String mealLabel;
  final ScannedFood food;

  @override
  State<_ConfirmBody> createState() => _ConfirmBodyState();
}

class _ConfirmBodyState extends State<_ConfirmBody> {
  late final TextEditingController _serving;
  final _quantity = TextEditingController(text: "1");

  @override
  void initState() {
    super.initState();
    _serving = TextEditingController(text: _trim(widget.food.servingGrams));
  }

  @override
  void dispose() {
    _serving.dispose();
    _quantity.dispose();
    super.dispose();
  }

  FoodLogItem? get _item {
    final serving = double.tryParse(_serving.text.trim()) ?? 0;
    final quantity = double.tryParse(_quantity.text.trim()) ?? 0;
    if (serving <= 0 || quantity <= 0) return null;
    return widget.food.logged(quantity: quantity, servingGrams: serving);
  }

  @override
  Widget build(BuildContext context) {
    final item = _item;
    final food = widget.food;
    return ListView(
      padding: const EdgeInsets.fromLTRB(18, 8, 18, 24),
      children: [
        Text(
          food.name,
          key: const Key("barcode-name"),
          style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: AppColors.txt, height: 1.2),
        ),
        const SizedBox(height: 6),
        Text(
          food.perServing
              ? "Numbers are for one serving. Change the serving or how many you had."
              : "Numbers are per 100 g. Set the serving you ate.",
          style: TextStyle(fontSize: 13, height: 1.4, color: AppColors.mute),
        ),
        const SizedBox(height: 16),
        Text("Serving size (g)", style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.mute)),
        const SizedBox(height: 6),
        AppField(
          key: const Key("barcode-serving"),
          controller: _serving,
          kind: FieldKind.decimal,
          textInputAction: TextInputAction.next,
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 12),
        Text("Quantity", style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.mute)),
        const SizedBox(height: 6),
        AppField(
          key: const Key("barcode-quantity"),
          controller: _quantity,
          kind: FieldKind.decimal,
          textInputAction: TextInputAction.go,
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) {
            if (item == null) return;
            Navigator.pop(context, BarcodeScanOutcome.logged(item));
          },
        ),
        const SizedBox(height: 16),
        _MacroLine(label: "Calories", value: item == null ? "—" : "${item.calories} kcal", valueKey: const Key("barcode-calories")),
        _MacroLine(label: "Protein", value: item == null ? "—" : "${_grams(item.protein)} g", valueKey: const Key("barcode-protein")),
        _MacroLine(label: "Carbs", value: item == null ? "—" : "${_grams(item.carbs)} g", valueKey: const Key("barcode-carbs")),
        _MacroLine(label: "Fat", value: item == null ? "—" : "${_grams(item.fats)} g", valueKey: const Key("barcode-fat")),
        const SizedBox(height: 18),
        BtnGold(
          key: const Key("barcode-log"),
          full: true,
          onPressed: item == null ? null : () => Navigator.pop(context, BarcodeScanOutcome.logged(item)),
          child: Text("Log to ${widget.mealLabel}"),
        ),
      ],
    );
  }
}

class _MacroLine extends StatelessWidget {
  const _MacroLine({required this.label, required this.value, required this.valueKey});

  final String label;
  final String value;
  final Key valueKey;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Expanded(child: Text(label, style: TextStyle(color: AppColors.mute, fontWeight: FontWeight.w700))),
          Text(value, key: valueKey, style: TextStyle(color: AppColors.txt, fontWeight: FontWeight.w800, fontSize: 16)),
        ],
      ),
    );
  }
}

class _MissBody extends StatelessWidget {
  const _MissBody({required this.offline, required this.onScanAgain});

  final bool offline;
  final VoidCallback onScanAgain;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 28, 22, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            offline ? "The lookup didn't go through." : "No food came up for that barcode.",
            key: Key(offline ? "barcode-offline" : "barcode-not-found"),
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: AppColors.txt, height: 1.25),
          ),
          const SizedBox(height: 8),
          Text(
            offline
                ? "You may be offline. Take a photo of the plate, or type the food in yourself."
                : "Take a photo of the plate, or type the food in yourself.",
            style: TextStyle(fontSize: 14, height: 1.4, color: AppColors.mute),
          ),
          if (!offline) ...[
            const SizedBox(height: 14),
            Text(
              hotBarPhotoTip,
              key: const Key("barcode-hot-bar-tip"),
              style: TextStyle(fontSize: 13, height: 1.35, fontWeight: FontWeight.w600, color: AppColors.txt),
            ),
          ],
          const SizedBox(height: 22),
          BtnGold(
            key: const Key("barcode-take-photo"),
            full: true,
            onPressed: () => Navigator.pop(context, const BarcodeScanOutcome.photo()),
            child: const Text("Take a photo instead"),
          ),
          const SizedBox(height: 10),
          OutlinedButton(
            key: const Key("barcode-enter-manually"),
            onPressed: () => Navigator.pop(context, const BarcodeScanOutcome.manual()),
            style: OutlinedButton.styleFrom(
              foregroundColor: AppColors.txt,
              side: BorderSide(color: AppColors.txt),
              padding: const EdgeInsets.symmetric(vertical: 12),
            ),
            child: const Text("Enter manually", style: TextStyle(fontWeight: FontWeight.w800)),
          ),
          const SizedBox(height: 8),
          TextButton(
            onPressed: onScanAgain,
            child: Text("Scan again", style: TextStyle(color: AppColors.mute, fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
  }
}

String _grams(double value) {
  if (value == value.roundToDouble()) return value.round().toString();
  return value.toStringAsFixed(1);
}

String _trim(double value) {
  if (value == value.roundToDouble()) return value.round().toString();
  return value.toStringAsFixed(1);
}
