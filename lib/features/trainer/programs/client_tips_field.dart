import "package:flutter/material.dart";

import "../../../core/theme/app_colors.dart";
import "../../../core/widgets/section_label.dart";

/// Optional notes a coach or the owner writes for the client.
class ClientTipsField extends StatelessWidget {
  const ClientTipsField({super.key, required this.controller, this.onChanged});

  final TextEditingController controller;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionLabel("Tips for client"),
        Text(
          "Tips, tricks and hints your client will see.",
          style: TextStyle(fontSize: 12, color: AppColors.mute, height: 1.35),
        ),
        const SizedBox(height: 8),
        TextField(
          key: const Key("tips-for-client"),
          controller: controller,
          maxLines: 4,
          minLines: 3,
          style: TextStyle(color: AppColors.txt, fontSize: 13, height: 1.35),
          onChanged: onChanged,
          decoration: InputDecoration(
            hintText: "Optional",
            hintStyle: TextStyle(color: AppColors.mute),
            filled: true,
            fillColor: AppColors.card,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: BorderSide(color: AppColors.line),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: BorderSide(color: AppColors.line),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: BorderSide(color: AppColors.gold),
            ),
          ),
        ),
      ],
    );
  }
}
