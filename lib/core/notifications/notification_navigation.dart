import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../data/providers/client_providers.dart";
import "../../data/providers/trainer_providers.dart";
import "../../features/client/chat/chat_screen.dart";
import "../../features/client/shell/client_shell_state.dart";
import "../../features/trainer/chat/coach_chat_screen.dart";
import "../../features/trainer/schedule/schedule_screen.dart";
import "../../features/trainer/shell/trainer_shell_state.dart";
import "../legal/sms_opt_in_prompt.dart";
import "../updates/app_announcement.dart";
import "notification_router.dart";

/// Opens the screen [target] names for the person who is signed in now.
void applyClientNotification(WidgetRef ref, NotificationTarget target) {
  if (target.openSmsPrompt && smsOptInPushOpensPrompt(const {"kind": "sms-opt-in"})) {
    SmsOptInPromptBus.open();
  }
  if (target.openAppUpdateNotice) {
    AppAnnouncementBus.open(AppAnnouncement.fromPush({
      "announcement_id": target.announcementId,
      "url": target.announcementUrl,
      "body": target.announcementBody,
    }));
  }
  if (target.screen == "chat") {
    final thread = target.threadId;
    if (thread != null && thread.isNotEmpty) {
      ref.read(clientChatOpenRequestProvider.notifier).open(thread);
    }
  }
  if (target.screen == "forms" && target.formKey != null) {
    ref.read(pendingIntakeFormKeyProvider.notifier).set(target.formKey);
  }
  if (target.screen == "day") {
    var date = target.date;
    final bookingId = target.bookingId;
    if ((date == null || date.isEmpty) && bookingId != null) {
      for (final booking in ref.read(clientBookingsProvider)) {
        if (booking.id == bookingId) {
          date = booking.date;
          break;
        }
      }
    }
    if (date != null && date.isNotEmpty) {
      ref.read(pendingDayDetailDateProvider.notifier).set(date);
      ref.read(clientScreenProvider.notifier).go("day");
      return;
    }
    ref.read(clientScreenProvider.notifier).go("booking");
    return;
  }
  ref.read(clientScreenProvider.notifier).go(target.screen);
}

void applyStaffNotification(WidgetRef ref, NotificationTarget target) {
  if (target.screen == "clients" && target.clientId != null && target.clientId!.isNotEmpty) {
    ref.read(trainerModeProvider.notifier).openClient(target.clientId!);
    return;
  }
  if (target.screen == "chat") {
    if (target.teamChat) {
      ref.read(pendingTeamChatProvider.notifier).open(target.threadId);
    } else if (target.clientId != null && target.clientId!.isNotEmpty) {
      ref.read(coachChatOpenRequestProvider.notifier).open(target.clientId!);
    }
  }
  if (target.screen == "schedule") {
    var date = target.date;
    final bookingId = target.bookingId;
    if ((date == null || date.isEmpty) && bookingId != null) {
      for (final booking in ref.read(allBookingsProvider)) {
        if (booking.id == bookingId) {
          date = booking.date;
          break;
        }
      }
    }
    if (date != null && date.isNotEmpty) {
      ref.read(pendingScheduleDateProvider.notifier).set(date);
    }
  }
  if (target.screen == "reports") {
    ref.read(trainerModeProvider.notifier).openReport("payroll");
    return;
  }
  ref.read(trainerModeProvider.notifier).go(target.screen);
}
