import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "../../../core/privacy/client_email_privacy.dart";
import "../../../data/providers/trainer_providers.dart";
import "../../../core/theme/app_colors.dart";
import "../../../core/widgets/widgets.dart";
import "../../../data/models/client_info.dart";

/// Mirrors ClientSearchPicker.jsx — a compact client search list used
/// inside the scheduling modals. Only the owner sees or searches emails.
class ClientSearchPicker extends ConsumerStatefulWidget {
  const ClientSearchPicker({super.key, required this.roster, required this.onSelect, this.exclude = const []});

  final List<ClientInfo> roster;
  final ValueChanged<ClientInfo> onSelect;
  final List<String> exclude;

  @override
  ConsumerState<ClientSearchPicker> createState() => _ClientSearchPickerState();
}

class _ClientSearchPickerState extends ConsumerState<ClientSearchPicker> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final q = _controller.text.trim().toLowerCase();
    final isOwner = ref.watch(trainerAuthProvider) == "owner";
    final excludeSet = widget.exclude.toSet();
    final visible = widget.roster.where((c) => !excludeSet.contains(c.id)).where((c) => clientMatchesSearch(name: c.name, email: c.email, query: q, viewerIsOwner: isOwner)).take(20).toList();

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AppField(kind: FieldKind.search, controller: _controller, placeholder: "Search clients…", onChanged: (_) => setState(() {})),
        const SizedBox(height: 10),
        SizedBox(
          height: MediaQuery.viewInsetsOf(context).bottom > 0 ? 168 : 260,
          child: visible.isEmpty
              ? const HintBox(text: "No matching clients.")
              : ListView(
                  keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: EdgeInsets.zero,
                  children: visible
                      .map((c) => AppCard(
                            onTap: () => widget.onSelect(c),
                            child: Row(
                              children: [
                                Avatar(src: c.photo, name: c.name, size: 34),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(c.name, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                                      if (clientEmailForViewer(c.email, viewerIsOwner: isOwner) case final email?)
                                        Text(email, style: TextStyle(fontSize: 11, color: AppColors.mute)),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ))
                      .toList(),
                ),
        ),
      ],
    );
  }
}
