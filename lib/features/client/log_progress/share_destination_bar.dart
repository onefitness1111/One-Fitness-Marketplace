import "package:flutter/material.dart";
import "package:flutter/services.dart";

import "../../../core/platform/social_share_plan.dart";
import "../../../core/session/login_prompts.dart";
import "../../../core/widgets/app_buttons.dart";

/// Gold ring on the round share buttons. Matches the share card edge.
const shareDestinationGold = Color(0xFFD9A531);

/// Round app logos and the existing share button.
class ShareDestinationBar extends StatelessWidget {
  const ShareDestinationBar({super.key, required this.onPressed, this.busy = false});

  final ValueChanged<ShareDestination> onPressed;
  final bool busy;

  static const _items = <_ShareMark>[
    _ShareMark(ShareDestination.story, "Story", "assets/images/share/instagram.png", true),
    _ShareMark(ShareDestination.reel, "Reel", "assets/images/share/reels.png", true),
    _ShareMark(ShareDestination.facebook, "Facebook", "assets/images/share/facebook.png", true),
    _ShareMark(ShareDestination.x, "X", "assets/images/share/x.png", false),
  ];

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 2, 10, 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final item in _items)
                  Expanded(
                    child: _RoundShare(
                      item: item,
                      enabled: !busy,
                      onPressed: () => onPressed(item.destination),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: BtnGold(
                key: const Key("share-dest-more"),
                onPressed: busy ? null : () => onPressed(ShareDestination.more),
                full: true,
                child: const Text("More options"),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ShareMark {
  const _ShareMark(this.destination, this.label, this.asset, this.tile);

  final ShareDestination destination;
  final String label;
  final String asset;

  /// App icons fill the circle. The X lettermark stays inset on the dark fill.
  final bool tile;
}

class _RoundShare extends StatelessWidget {
  const _RoundShare({
    required this.item,
    required this.enabled,
    required this.onPressed,
  });

  final _ShareMark item;
  final bool enabled;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: enabled ? 1 : 0.5,
      child: GestureDetector(
        key: Key("share-dest-${item.label.toLowerCase()}"),
        onTap: enabled
            ? () {
                if (LoginPrompts.claim()) return;
                HapticFeedback.lightImpact();
                onPressed();
              }
            : null,
        child: Column(
          children: [
            Container(
              width: 52,
              height: 52,
              padding: const EdgeInsets.all(1.5),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: shareDestinationGold, width: 1.5),
              ),
              child: ClipOval(
                child: ColoredBox(
                  color: const Color(0xFF161617),
                  child: item.tile
                      ? Image.asset(
                          item.asset,
                          fit: BoxFit.cover,
                          filterQuality: FilterQuality.high,
                          gaplessPlayback: true,
                        )
                      : Padding(
                          padding: const EdgeInsets.all(11),
                          child: Image.asset(
                            item.asset,
                            fit: BoxFit.contain,
                            filterQuality: FilterQuality.high,
                            gaplessPlayback: true,
                          ),
                        ),
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              item.label,
              textAlign: TextAlign.center,
              maxLines: 1,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 11,
                height: 1.15,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

