import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "../../core/theme/app_colors.dart";
import "../../core/web/portal_layout.dart";
import "../../core/widgets/segmented_toggle.dart";
import "../../data/providers/role_provider.dart";

/// Mirrors AppShell.jsx's `Header` — the Coach/Client pill toggle used to
/// pick which sign-in form to show. Hidden entirely once someone is
/// actually signed in (client or staff) — their own shell takes the full
/// screen with no reserved space above it, matching the source's
/// `!(role === "client" && activeClient)` condition, extended the same way
/// for the staff side.
class AppHeader extends ConsumerWidget {
  const AppHeader({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final role = ref.watch(roleProvider);

    return Container(
      color: AppColors.bg,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 12),
          child: Align(
            alignment: Alignment.center,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: portalIsWide(context) ? 480 : double.infinity),
              child: SegmentedToggle(
                labels: const ["Coach", "Client"],
                index: role == "trainer" ? 0 : 1,
                onChanged: (i) => ref.read(roleProvider.notifier).set(i == 0 ? "trainer" : "client"),
                fontSize: 14,
                trackRadius: 50,
                pillRadius: 50,
                verticalPadding: 9,
                letterSpacing: 0.3,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
