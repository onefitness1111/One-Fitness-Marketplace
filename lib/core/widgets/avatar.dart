import "dart:convert";
import "dart:typed_data";

import "package:flutter/material.dart";
import "../platform/local_image.dart";
import "../theme/app_colors.dart";

/// Decoded bytes for `data:` profile photos.
///
/// A roster rebuilds constantly while scrolling, and [base64Decode] on every
/// [Avatar.build] is what made those lists hitch. The same data URL always
/// returns the same [Uint8List], so [MemoryImage] can hit the image cache.
class AvatarDecodeCache {
  AvatarDecodeCache._();

  static const _cap = 64;
  static final Map<String, Uint8List> _bytes = {};

  @visibleForTesting
  static int decodeCount = 0;

  static Uint8List? bytesFor(String src) {
    final cached = _bytes[src];
    if (cached != null) return cached;
    try {
      final comma = src.indexOf(",");
      final decoded = base64Decode(comma >= 0 ? src.substring(comma + 1) : src);
      decodeCount++;
      if (_bytes.length >= _cap) _bytes.remove(_bytes.keys.first);
      _bytes[src] = decoded;
      return decoded;
    } catch (_) {
      return null;
    }
  }

  @visibleForTesting
  static void reset() {
    _bytes.clear();
    decodeCount = 0;
  }
}

/// Mirrors FormPrimitives.jsx `Avatar` — circular photo or initials fallback,
/// with a gold ring when `active` is true.
class Avatar extends StatelessWidget {
  const Avatar({
    super.key,
    this.src,
    required this.name,
    this.size = 32,
    this.active = false,
  });

  final String? src;
  final String name;
  final double size;
  final bool active;

  String get _initials {
    final words = name.trim().isEmpty ? ["?"] : name.trim().split(RegExp(r"\s+"));
    return words.take(2).map((w) => w.isNotEmpty ? w[0] : "").join().toUpperCase();
  }

  ImageProvider? _provider() {
    final value = src;
    if (value == null || value.isEmpty) return null;
    if (value.startsWith("http")) return NetworkImage(value);
    if (value.startsWith("data:")) {
      // A profile photo picked in-app (no real object storage — see
      // updateClientRow's `photo` param) round-trips as a plain base64
      // data URL in profiles.photo_url, same convention the web app uses.
      final bytes = AvatarDecodeCache.bytesFor(value);
      if (bytes == null) return null;
      return MemoryImage(bytes);
    }
    return localFileImage(value);
  }

  ImageProvider _sized(ImageProvider provider, BuildContext context) {
    final px = (size * MediaQuery.devicePixelRatioOf(context)).round().clamp(1, 4096);
    return ResizeImage(provider, width: px, height: px);
  }

  @override
  Widget build(BuildContext context) {
    final borderColor = active ? AppColors.gold : AppColors.line;
    final decoration = BoxDecoration(
      shape: BoxShape.circle,
      border: Border.all(color: borderColor, width: 1.5),
      color: AppColors.gold.withValues(alpha: 0.15),
    );

    if (src != null && src!.isNotEmpty) {
      final raw = _provider();
      if (raw == null) {
        return Container(
          width: size,
          height: size,
          decoration: decoration,
          alignment: Alignment.center,
          child: Text(
            _initials,
            style: TextStyle(
              color: AppColors.gold,
              fontWeight: FontWeight.bold,
              fontSize: size * 0.38,
            ),
          ),
        );
      }
      return Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: borderColor, width: 1.5),
          image: DecorationImage(image: _sized(raw, context), fit: BoxFit.cover),
        ),
      );
    }

    return Container(
      width: size,
      height: size,
      decoration: decoration,
      alignment: Alignment.center,
      child: Text(
        _initials,
        style: TextStyle(
          color: AppColors.gold,
          fontWeight: FontWeight.bold,
          fontSize: size * 0.38,
        ),
      ),
    );
  }
}
