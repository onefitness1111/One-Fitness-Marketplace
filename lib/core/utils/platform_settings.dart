/// Mirrors src/data/platformSettings.js's DEFAULT_PLATFORM_SETTINGS —
/// fallback values only. The real, owner-editable settings live in
/// `data/providers/platform_settings_provider.dart`'s `platformSettingsProvider`
/// (loaded from the real `platform_settings` Supabase row at bootstrap).
/// These consts exist purely so `core/utils/booking_utils.dart`'s plain
/// (non-Riverpod) functions have a sensible default parameter value when a
/// caller genuinely can't reach the live provider — every real UI call site
/// must pass the live value instead of relying on the default here.
library;

// scheduling defaults (DEFAULT_PLATFORM_SETTINGS.scheduling)
// The owner Late Cancel uses [kLateCancellationFeeCents] whenever it is
// marked. A coach uses that fee only more than [kNoShowCancelHours] before
// the start. Inside that window before the start, a coach cannot mark
// Late Cancel. After the start, a coach can check in or mark a no-show.
// [kNoShowFeeCents] is a client
// self-cancel inside [kNoShowCancelHours], and a coach-marked no-show.
// A client self-cancel outside [kLateCancellationHours] is free, and one
// between that and [kNoShowCancelHours] is [kLateCancellationFeeCents].
const int kLateCancellationHours = 12;
const bool kBlockRescheduleInWindow = true;
const int kLateCancellationFeeCents = 1500;
const int kNoShowCancelHours = 4;
const int kNoShowFeeCents = 2500;
const int kMaxBookingHorizonDays = 30;
const int kMinBookingLeadHours = 2;
const int kSemiPrivateCap = 4;
