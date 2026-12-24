import "dart:convert";
import "package:flutter/foundation.dart" show kIsWeb;
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:lucide_flutter/lucide_flutter.dart";
import "../../../core/auth/biometric_sign_in.dart";
import "../../../core/navigation/local_back_stack.dart";
import "../../../core/supabase/supabase_service.dart";
import "../../../core/theme/app_colors.dart";
import "../../../core/web/portal_layout.dart";
import "../../../core/utils/membership_utils.dart";
import "../../../core/utils/photo_picker_utils.dart";
import "../../../core/legal/sms_consent.dart";
import "../../../core/legal/terms_screen.dart";
import "../../../core/widgets/calendar_sync_section.dart";
import "../../../core/widgets/blocked_users_screen.dart";
import "../../../core/widgets/delete_account_screen.dart";
import "../../../core/notifications/ios_preview_tip.dart";
import "../../../core/notifications/push_prompt.dart";
import "../../../core/widgets/change_password_form.dart";
import "../../../core/widgets/widgets.dart";
import "../../auth/biometric_sign_in_ui.dart";
import "../../../data/models/booking.dart";
import "../../../data/models/client_info.dart";
import "../../../data/models/membership_plan.dart";
import "../../../data/providers/client_providers.dart";
import "../../shared/balance_card.dart";
import "../badges/badge_gallery_screen.dart";
import "../shop/my_orders_section.dart";
import "client_visits_section.dart";
import "membership_hub_screen.dart";
import "payment_details_section.dart";
import "../../../core/utils/phone_guard.dart";
import "../sms/sms_opt_in_prompt.dart";

/// Mirrors ProfileSettingsScreen.jsx, trimmed to the rows that don't need
/// Stripe/2FA/the full intake questionnaire: Edit Profile (name/email/
/// phone/city), Access Hub (reuses MembershipHubScreen), Merit Badges, a disabled Payment
/// Details row, and a Notifications row that opens the App notifications +
/// Text messages (SMS) switches. The
/// Two-Factor row is skipped entirely since it's gated behind a platform
/// setting that defaults to "off".
class ProfileSettingsScreen extends ConsumerStatefulWidget {
  const ProfileSettingsScreen({super.key, required this.onReschedule, this.onOpenHistory});

  /// Reuses client_shell.dart's own `startReschedule` — moves the app to the
  /// Booking tab with the given booking pre-loaded for rescheduling, same as
  /// every other Reschedule entry point in the app.
  final ValueChanged<Booking> onReschedule;

  /// Opens History, the one full past-sessions list (U6). Visits links there.
  final VoidCallback? onOpenHistory;

  @override
  ConsumerState<ProfileSettingsScreen> createState() =>
      _ProfileSettingsScreenState();
}

class _ProfileSettingsScreenState extends ConsumerState<ProfileSettingsScreen> {
  String? _section;

  @override
  Widget build(BuildContext context) {
    if (_section == "profile") {
      return LocalBackScope(
        isOpen: true,
        onBack: () => setState(() => _section = null),
        child: _EditProfileSection(
          onBack: () => setState(() => _section = null),
        ),
      );
    }
    if (_section == "visits") {
      return LocalBackScope(
        isOpen: true,
        onBack: () => setState(() => _section = null),
        child: ClientVisitsSection(
          onBack: () => setState(() => _section = null),
          onReschedule: widget.onReschedule,
          onOpenHistory: widget.onOpenHistory,
        ),
      );
    }
    // U5: the client's Merit Badges open from here and nowhere else.
    if (_section == "badges") {
      final clientId = ref.watch(clientInfoProvider).id;
      return LocalBackScope(
        isOpen: true,
        onBack: () => setState(() => _section = null),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 18, 0),
              child: BackBar(onBack: () => setState(() => _section = null), title: "Profile Settings"),
            ),
            Expanded(child: BadgeGalleryScreen(clientId: clientId)),
          ],
        ),
      );
    }
    if (_section == "notifications") {
      return LocalBackScope(
        isOpen: true,
        onBack: () => setState(() => _section = null),
        child: _NotificationPreferencesSection(
          onBack: () => setState(() => _section = null),
        ),
      );
    }
    if (_section == "payment") {
      return LocalBackScope(
        isOpen: true,
        onBack: () => setState(() => _section = null),
        child: PaymentDetailsSection(onBack: () => setState(() => _section = null)),
      );
    }
    if (_section == "orders") {
      return LocalBackScope(
        isOpen: true,
        onBack: () => setState(() => _section = null),
        child: MyOrdersSection(onBack: () => setState(() => _section = null)),
      );
    }
    if (_section == "calendar") {
      return LocalBackScope(
        isOpen: true,
        onBack: () => setState(() => _section = null),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              BackBar(onBack: () => setState(() => _section = null), title: "Profile Settings"),
              const SizedBox(height: 10),
              const SectionLabel("Calendar Sync"),
              const SizedBox(height: 8),
              const CalendarSyncSection(),
            ],
          ),
        ),
      );
    }
    if (_section == "blocked") {
      return LocalBackScope(
        isOpen: true,
        onBack: () => setState(() => _section = null),
        child: BlockedUsersScreen(onBack: () => setState(() => _section = null)),
      );
    }
    if (_section == "privacy") {
      return LocalBackScope(
        isOpen: true,
        onBack: () => setState(() => _section = null),
        child: PrivacyPolicyScreen(onBack: () => setState(() => _section = null)),
      );
    }
    if (_section == "terms") {
      return LocalBackScope(
        isOpen: true,
        onBack: () => setState(() => _section = null),
        child: TermsScreen(onBack: () => setState(() => _section = null)),
      );
    }
    if (_section == "delete") {
      return LocalBackScope(
        isOpen: true,
        onBack: () => setState(() => _section = null),
        child: DeleteAccountScreen(
          onBack: () => setState(() => _section = null),
          onDeleted: () {
            // Back to the welcome screen with everything cleared — the
            // session is already dead server-side.
            ref.read(accountDeletedNoticeProvider.notifier).show();
            ref.read(clientSignedInProvider.notifier).signOut();
          },
        ),
      );
    }
    if (_section == "membership") {
      return LocalBackScope(
        isOpen: true,
        onBack: () => setState(() => _section = null),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 18, 0),
              child: BackBar(
                onBack: () => setState(() => _section = null),
                title: "Profile Settings",
              ),
            ),
            const Expanded(child: MembershipHubScreen()),
          ],
        ),
      );
    }

    final info = ref.watch(clientInfoProvider);
    final bookings = ref.watch(clientBookingsProvider);
    final plan = ref
        .watch(membershipPlansProvider.notifier)
        .byId(info.membershipPlanId);
    final mStatus = plan != null
        ? membershipStatusLabel(info, plan, bookings)
        : null;

    final wide = portalIsWide(context);
    return SingleChildScrollView(
      padding: EdgeInsets.all(wide ? 28 : 18),
      child: _profileLayout(
        wide: wide,
        children: [
          const SectionLabel("Profile Settings"),
          BalanceCard(clientId: info.id),
          _SettingRow(
            icon: LucideIcons.user,
            label: "Edit Profile",
            detail: "${info.name} · ${info.email ?? ''}",
            onTap: () => setState(() => _section = "profile"),
          ),
          // U4: the client's plan page is called Access Hub everywhere.
          _SettingRow(
            icon: LucideIcons.creditCard,
            label: "Access Hub",
            detail: plan != null
                ? "${plan.name} · ${mStatus ?? '—'} sessions remaining"
                : "No membership",
            badge: plan == null ? "None" : null,
            onTap: () => setState(() => _section = "membership"),
          ),
          _SettingRow(
            icon: LucideIcons.wallet,
            label: "Payment Details",
            detail: "Billing address, cards, and bank accounts",
            onTap: () => setState(() => _section = "payment"),
          ),
          _SettingRow(
            icon: LucideIcons.award,
            label: "Merit Badges",
            detail: "Badges you've earned and how to earn the rest",
            onTap: () => setState(() => _section = "badges"),
          ),
          _SettingRow(
            icon: LucideIcons.calendarClock,
            label: "Visits",
            detail: "Upcoming sessions · past sessions are in History",
            onTap: () => setState(() => _section = "visits"),
          ),
          _SettingRow(
            icon: LucideIcons.shoppingBag,
            label: "My Orders",
            detail: "Track what you've bought from the Shop",
            onTap: () => setState(() => _section = "orders"),
          ),
          _SettingRow(
            icon: LucideIcons.calendar,
            label: "Calendar Sync",
            detail: "Add your sessions to Google Calendar",
            onTap: () => setState(() => _section = "calendar"),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 24),
            child: Container(
              padding: const EdgeInsets.only(top: 16),
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: AppColors.line)),
              ),
              child: _SettingRow(
                icon: LucideIcons.bell,
                label: "Notifications",
                detail: notificationsRowDetail(
                  pushOptIn: info.pushOptIn,
                  pushAllowedOnDevice: ref.watch(pushNoticeProvider).authorized,
                  smsOptIn: info.smsOptIn,
                ),
                onTap: () => setState(() => _section = "notifications"),
              ),
            ),
          ),

          // ── Account ──
          // Deleting your own account has to be doable from inside the app,
          // in a couple of taps, without contacting support (Apple guideline
          // 5.1.1(v)).
          const SizedBox(height: 18),
          const ThemeModePicker(),
          const SizedBox(height: 18),
          BiometricSignInSetting(
            role: BiometricAccountRole.client,
            email: info.email,
          ),
          const SectionLabel("Account"),
          _SettingRow(
            icon: LucideIcons.ban,
            label: "Blocked users",
            detail: "People you've blocked from contacting you",
            onTap: () => setState(() => _section = "blocked"),
          ),
          _SettingRow(
            icon: LucideIcons.fileText,
            label: "Terms of Use",
            detail: "What you agreed to when you joined",
            onTap: () => setState(() => _section = "terms"),
          ),
          _SettingRow(
            icon: LucideIcons.shieldCheck,
            label: "Privacy Policy",
            detail: "How we handle your information",
            onTap: () => setState(() => _section = "privacy"),
          ),
          _SettingRow(
            icon: LucideIcons.trash2,
            label: "Delete Account",
            detail: "Permanently delete your account and data",
            danger: true,
            onTap: () => setState(() => _section = "delete"),
          ),
          const SizedBox(height: 10),
        ],
      ),
    );
  }
}

String membershipStatusLabel(
  ClientInfo info,
  MembershipPlan plan,
  List<Booking> bookings,
) {
  return "${sessionsRemainingBalance(info, plan, bookings)}";
}

/// One-line summary under the Notifications row. App notifications only
/// count as on when the switch is on and the phone allows them.
String notificationsRowDetail({
  required bool pushOptIn,
  required bool pushAllowedOnDevice,
  required bool smsOptIn,
}) {
  final app = !pushOptIn
      ? "off"
      : pushAllowedOnDevice
          ? "on"
          : "off in phone settings";
  return "App notifications $app · Texts ${smsOptIn ? "on" : "off"}";
}

Widget _profileLayout({required bool wide, required List<Widget> children}) {
  if (!wide) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: children);
  }
  return LayoutBuilder(
    builder: (context, constraints) {
      final half = (constraints.maxWidth - 16) / 2;
      return Wrap(
        spacing: 16,
        runSpacing: 4,
        children: [
          for (final child in children)
            SizedBox(
              width: child is _SettingRow || child is BalanceCard ? half : constraints.maxWidth,
              child: child,
            ),
        ],
      );
    },
  );
}

class _SettingRow extends StatelessWidget {
  const _SettingRow({
    required this.icon,
    required this.label,
    required this.detail,
    this.badge,
    this.danger = false,
    this.onTap,
  });

  final IconData icon;
  final String label;
  final String detail;
  final String? badge;
  final VoidCallback? onTap;

  /// Destructive actions (Delete Account) read in red, not gold.
  final bool danger;

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: 1,
      child: AppCard(
        onTap: onTap,
        child: Row(
          children: [
            Icon(icon, size: 18, color: danger ? AppColors.errorText : AppColors.gold),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: const TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 14,
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      detail,
                      style: TextStyle(
                        fontSize: 12,
                        color: AppColors.mute,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (badge != null)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: AppColors.warning.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(5),
                ),
                child: Text(
                  "None",
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: AppColors.warning,
                  ),
                ),
              ),
            Icon(
                LucideIcons.chevronRight,
                size: 15,
                color: AppColors.mute,
              ),
          ],
        ),
      ),
    );
  }
}

/// Notifications spec — the channels a client controls directly: app (push)
/// notifications and SMS, both on by default. Email notifications (plan
/// assigned, milestones, payment receipts) are transactional, not marketing,
/// so they aren't gated behind a toggle here.
/// Shown on the Text messages card only when the profile had replied STOP.
const kSmsRestartNote =
    "You texted STOP to ONE Fitness before. After turning texts on, also text "
    "START to the ONE Fitness number (the one our texts come from), or your "
    "carrier will keep blocking them.";

class _NotificationPreferencesSection extends ConsumerStatefulWidget {
  const _NotificationPreferencesSection({required this.onBack});
  final VoidCallback onBack;

  @override
  ConsumerState<_NotificationPreferencesSection> createState() => _NotificationPreferencesSectionState();
}

class _NotificationPreferencesSectionState extends ConsumerState<_NotificationPreferencesSection> {
  bool _saving = false;

  /// True when the profile had replied STOP (profiles.sms_opted_out) when
  /// this screen opened. Turning texts back on here clears our flag, but
  /// Twilio keeps blocking the number until the person texts START, so they
  /// get a short note.
  bool _wasOptedOut = false;

  @override
  void initState() {
    super.initState();
    SupabaseService.mySmsOptedOut().then((optedOut) {
      if (mounted && optedOut) setState(() => _wasOptedOut = true);
    });
  }

  /// On records consent the same way the opt-in prompt does: the exact
  /// disclosure on this screen, and it clears a previous STOP. Off is a
  /// decline.
  Future<void> _toggle(bool value) => _save(() async {
        final info = ref.read(clientInfoProvider);
        if (value) {
          final signedIn = SupabaseService.currentUser?.id ?? info.id;
          final saved = await SupabaseService.recordSmsConsent(signedIn);
          if (!saved) throw StateError("sms consent not saved");
        } else {
          await SupabaseService.updateSmsOptIn(info.id, false);
        }
        ref.read(clientInfoProvider.notifier).update((c) => c.copyWith(smsOptIn: value));
        try {
          await ref.read(smsOptInPromptProvider.notifier).refresh();
        } catch (_) {}
      });

  /// Turning app notifications on also asks the phone for permission (or
  /// opens this app's Settings page if it was refused before).
  Future<void> _togglePush(bool value) => _save(() async {
        final info = ref.read(clientInfoProvider);
        await SupabaseService.updatePushOptIn(info.id, value);
        ref.read(clientInfoProvider.notifier).update((c) => c.copyWith(pushOptIn: value));
        if (value && !kIsWeb && mounted) {
          await requestPushThenIosTip(context, () => ref.read(pushNoticeProvider.notifier).enable());
        }
      });

  Future<void> _save(Future<void> Function() write) async {
    setState(() => _saving = true);
    try {
      await write();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text("Couldn't save — check your connection and try again.")),
        );
      }
    }
    if (mounted) setState(() => _saving = false);
  }

  @override
  Widget build(BuildContext context) {
    final info = ref.watch(clientInfoProvider);
    final pushNotice = ref.watch(pushNoticeProvider);
    return SingleChildScrollView(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          BackBar(onBack: widget.onBack, title: "Notification Preferences"),
          const SizedBox(height: 14),
          AppCard(
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text("App notifications", style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
                      SizedBox(height: 2),
                      Text(
                        kIsWeb
                            ? "Available in the mobile app. This switch is saved for the phone app. The website does not pop up alerts."
                            : "Booking confirmations, reminders, messages from your coach and other updates on this phone.",
                        style: TextStyle(fontSize: 12, color: AppColors.mute),
                      ),
                      const IosPreviewTipNote(),
                    ],
                  ),
                ),
                ElasticSwitch(
                  value: info.pushOptIn,
                  onChanged: _saving ? null : _togglePush,
                  activeThumbColor: AppColors.gold,
                ),
              ],
            ),
          ),
          if (!kIsWeb && info.pushOptIn && pushNotice.known && !pushNotice.authorized)
            Padding(
              padding: const EdgeInsets.only(top: 6, left: 4),
              child: GestureDetector(
                onTap: () => requestPushThenIosTip(
                  context,
                  () => ref.read(pushNoticeProvider.notifier).enable(),
                ),
                child: Text(
                  "Notifications are turned off in your phone's settings. Tap to open them.",
                  style: TextStyle(fontSize: 12, color: AppColors.gold),
                ),
              ),
            ),
          const SizedBox(height: 10),
          // The SMS opt-in, worded to satisfy carrier review for A2P 10DLC:
          // who is texting, what about, how often, that rates may apply, and
          // how to stop. Off unless the client turns it on — a default-on
          // switch is not consent, and is what got the campaign rejected.
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Expanded(
                      child: Text("Text messages (SMS)",
                          style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
                    ),
                    ElasticSwitch(
                      value: info.smsOptIn,
                      onChanged: _saving ? null : _toggle,
                      activeThumbColor: AppColors.gold,
                    ),
                  ],
                ),
                if (_wasOptedOut) ...[
                  const SizedBox(height: 2),
                  Container(
                    width: double.infinity,
                    margin: const EdgeInsets.only(bottom: 6),
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    decoration: BoxDecoration(
                      color: AppColors.gold.withValues(alpha: 0.10),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: AppColors.gold.withValues(alpha: 0.45)),
                    ),
                    child: Text(
                      kSmsRestartNote,
                      style: TextStyle(fontSize: 12, color: AppColors.txt, height: 1.4),
                    ),
                  ),
                ],
                const SizedBox(height: 2),
                Text(
                  kSmsConsentLabel,
                  style: TextStyle(fontSize: 12.5, color: AppColors.txt, height: 1.45),
                ),
                const SizedBox(height: 6),
                Text(
                  kSmsConsentDisclosure,
                  style: TextStyle(fontSize: 11, color: AppColors.mute, height: 1.45),
                ),
                // The disclosure names both documents, so they have to be
                // reachable from the same screen — a carrier reviewing the
                // campaign checks the person consenting can actually read
                // them.
                Row(
                  children: [
                    TextButton(
                      onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                        builder: (ctx) => TermsScreen(onBack: () => Navigator.of(ctx).pop()),
                      )),
                      style: TextButton.styleFrom(
                        foregroundColor: AppColors.gold,
                        padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 6),
                        minimumSize: Size.zero,
                      ),
                      child: const Text("Terms of Use",
                          style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800)),
                    ),
                    Text("  ·  ", style: TextStyle(fontSize: 11, color: AppColors.mute)),
                    TextButton(
                      onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                        builder: (ctx) => PrivacyPolicyScreen(onBack: () => Navigator.of(ctx).pop()),
                      )),
                      style: TextButton.styleFrom(
                        foregroundColor: AppColors.gold,
                        padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 6),
                        minimumSize: Size.zero,
                      ),
                      child: const Text("Privacy Policy",
                          style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800)),
                    ),
                  ],
                ),
                if (info.smsOptIn) ...[
                  const SizedBox(height: 8),
                  Text(
                    "Texts go to ${info.phone?.isNotEmpty == true ? info.phone : "the phone number on your profile"}.",
                    style: TextStyle(fontSize: 11, color: AppColors.mute, height: 1.4),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _EditProfileSection extends ConsumerStatefulWidget {
  const _EditProfileSection({required this.onBack});
  final VoidCallback onBack;

  @override
  ConsumerState<_EditProfileSection> createState() =>
      _EditProfileSectionState();
}

class _EditProfileSectionState extends ConsumerState<_EditProfileSection> {
  late final _name = TextEditingController(
    text: ref.read(clientInfoProvider).name,
  );
  late final _email = TextEditingController(
    text: ref.read(clientInfoProvider).email ?? "",
  );
  late final _phone = TextEditingController(
    text: ref.read(clientInfoProvider).phone ?? "",
  );
  late final _city = TextEditingController(
    text: ref.read(clientInfoProvider).city ?? "",
  );
  late final _state = TextEditingController(
    text: ref.read(clientInfoProvider).state ?? "",
  );
  late final _birthday = TextEditingController(
    text: ref.read(clientInfoProvider).birthday ?? "",
  );
  String? _photoDataUrl;
  bool _pickingPhoto = false;

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _phone.dispose();
    _city.dispose();
    _state.dispose();
    _birthday.dispose();
    super.dispose();
  }

  bool _saving = false;
  String? _error;

  Future<void> _pickPhoto() async {
    setState(() => _pickingPhoto = true);
    final dataUrl = await pickProfilePhotoDataUrl(context);
    if (!mounted) return;
    setState(() {
      _pickingPhoto = false;
      if (dataUrl != null) _photoDataUrl = dataUrl;
    });
  }

  Future<void> _pickBirthday() async {
    final now = DateTime.now();
    final initial =
        DateTime.tryParse(_birthday.text) ??
        DateTime(now.year - 25, now.month, now.day);
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(now.year - 100),
      lastDate: now,
    );
    if (picked != null) {
      setState(() => syncControllerText(
            _birthday,
            "${picked.year.toString().padLeft(4, '0')}-${picked.month.toString().padLeft(2, '0')}-${picked.day.toString().padLeft(2, '0')}",
          ));
    }
  }

  Future<void> _save() async {
    final previousEmail = ref.read(clientInfoProvider).email ?? "";
    final name = _name.text.trim();
    final email = _email.text.trim();
    final phone = _phone.text.trim();
    final city = _city.text.trim();
    final state = _state.text.trim();
    final birthday = _birthday.text.trim();
    final gymErr = gymNumberError(context, phone);
    if (gymErr != null) {
      setState(() => _error = gymErr);
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await SupabaseService.updateClientRow(
        ref.read(clientInfoProvider).id,
        name: name,
        email: email,
        phone: phone,
        city: city,
        state: state,
        birthday: birthday.isEmpty ? null : birthday,
        photo: _photoDataUrl,
      );
      ref
          .read(clientInfoProvider.notifier)
          .update(
            (info) => info.copyWith(
              name: name,
              email: email,
              phone: phone,
              city: city,
              state: state,
              birthday: birthday.isEmpty ? null : birthday,
              photo: _photoDataUrl,
            ),
          );
      if (previousEmail.isNotEmpty && email.isNotEmpty && previousEmail != email) {
        try {
          await ref.read(biometricSignInProvider).syncEmailChange(
                previousEmail: previousEmail,
                nextEmail: email,
              );
        } catch (_) {}
      }
      widget.onBack();
    } catch (e) {
      setState(() {
        _saving = false;
        _error =
            "Couldn't save your profile — check your connection and try again.";
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final info = ref.watch(clientInfoProvider);
    return SingleChildScrollView(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          BackBar(onBack: widget.onBack, title: "Profile Settings"),
          const SizedBox(height: 10),
          const SectionLabel("Edit Profile"),
          Center(
            child: Column(
              children: [
                TapHighlight(
                  onTap: _pickingPhoto ? null : _pickPhoto,
                  shape: BoxShape.circle,
                  child: Container(
                    width: 80,
                    height: 80,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(color: AppColors.line, width: 2),
                      image: _photoDataUrl != null
                          ? DecorationImage(
                              image: MemoryImage(
                                base64Decode(
                                  _photoDataUrl!.substring(
                                    _photoDataUrl!.indexOf(",") + 1,
                                  ),
                                ),
                              ),
                              fit: BoxFit.cover,
                            )
                          : null,
                    ),
                    child: _photoDataUrl == null
                        ? Avatar(src: info.photo, name: info.name, size: 80)
                        : null,
                  ),
                ),
                const SizedBox(height: 10),
                TextButton.icon(
                  onPressed: _pickingPhoto ? null : _pickPhoto,
                  style: TextButton.styleFrom(foregroundColor: AppColors.gold),
                  icon: const Icon(LucideIcons.image, size: 14),
                  label: Text(
                    _pickingPhoto
                        ? "Opening…"
                        : ((_photoDataUrl ?? info.photo) != null
                              ? "Change photo"
                              : "Add photo"),
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          FieldLabeled(
            label: "Name",
            child: AppField(kind: FieldKind.name, controller: _name, textInputAction: TextInputAction.next),
          ),
          const SizedBox(height: 10),
          FieldLabeled(
            label: "Email",
            child: AppField(
              controller: _email,
              keyboardType: TextInputType.emailAddress,
              textInputAction: TextInputAction.next,
            ),
          ),
          const SizedBox(height: 10),
          FieldLabeled(
            label: "Phone",
            child: AppField(
              controller: _phone,
              keyboardType: TextInputType.phone,
              textInputAction: TextInputAction.next,
            ),
          ),
          const SizedBox(height: 10),
          FieldLabeled(label: "City", child: AppField(kind: FieldKind.name, controller: _city, textInputAction: TextInputAction.next)),
          const SizedBox(height: 8),
          FieldLabeled(
            label: "State",
            child: AppField(
              kind: FieldKind.text,
              controller: _state,
              textInputAction: TextInputAction.go,
              onSubmitted: (_) {
                if (_saving) return;
                _save();
              },
            ),
          ),
          Padding(
            padding: EdgeInsets.only(top: 4),
            child: Text(
              "Personalized training near you",
              style: TextStyle(
                fontSize: 11,
                color: AppColors.mute,
                fontStyle: FontStyle.italic,
              ),
            ),
          ),
          const SizedBox(height: 10),
          FieldLabeled(
            label: "Birthday",
            child: TapHighlight(
              onTap: _pickBirthday,
              child: InputDecorator(
                decoration: InputDecoration(
                  filled: true,
                  fillColor: AppColors.bg,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 14,
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide: BorderSide(color: AppColors.line),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide: BorderSide(color: AppColors.line),
                  ),
                ),
                child: Text(
                  _birthday.text.isEmpty ? "Select date" : _birthday.text,
                  style: TextStyle(
                    fontSize: 14,
                    color: _birthday.text.isEmpty
                        ? AppColors.mute
                        : AppColors.txt,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 18),
          ChangePasswordForm(email: _email.text.trim()),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(
                _error!,
                style: TextStyle(color: AppColors.errorText, fontSize: 12),
              ),
            ),
          const SizedBox(height: 18),
          Row(
            children: [
              Expanded(
                child: FluidActionButton(
                  busy: _saving,
                  failed: _error != null,
                  onPressed: _save,
                  child: const Text("Save"),
                ),
              ),
              const SizedBox(width: 8),
              BtnGhost(onPressed: widget.onBack, child: const Text("Cancel")),
            ],
          ),
        ],
      ),
    );
  }
}
