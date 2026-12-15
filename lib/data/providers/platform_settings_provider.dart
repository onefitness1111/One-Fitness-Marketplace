import "package:flutter_riverpod/flutter_riverpod.dart";
import "../../core/utils/domain_labels.dart";
import "../../core/utils/offered_catalog.dart";
import "../../core/utils/package_renewal.dart";

/// One place the gym runs sessions at (Customize Platform → Location). The
/// first is the main one; the rest are extra sites a session can be created
/// at. A gym with a single location never sees any of this.
class GymLocation {
  const GymLocation({
    required this.name,
    this.address = "",
    this.hint = "",
    this.lat,
    this.lng,
  });

  final String name;
  final String address;

  /// "Park at the back", "Enter through the side door" — shown with the
  /// address wherever a client sees where their session is.
  final String hint;

  /// Coordinates for [address], resolved once by geocoding it and then kept,
  /// so working out how far a client is from here needs no network and no
  /// repeated lookups. Null until the address has been geocoded, or when it
  /// could not be.
  final double? lat;
  final double? lng;

  bool get hasCoords => lat != null && lng != null;

  GymLocation copyWith({
    String? name,
    String? address,
    String? hint,
    double? lat,
    double? lng,
  }) =>
      GymLocation(
        name: name ?? this.name,
        address: address ?? this.address,
        hint: hint ?? this.hint,
        lat: lat ?? this.lat,
        lng: lng ?? this.lng,
      );
}

/// One fee profile (card or ACH) — mirrors platformSettings.js's
/// `cardFee`/`achFee` shape exactly (payments.cardFee / payments.achFee in
/// the real `platform_settings` row), including `structure` deciding which
/// of percent/flatCents actually applies (see calculateFeeCents.js).
class FeeProfile {
  const FeeProfile({
    this.enabled = false,
    this.label = "",
    this.structure = "percentage_flat", // percentage | flat | percentage_flat
    this.percent = 0,
    this.flatCents = 0,
  });

  final bool enabled;
  final String label;
  final String structure;
  final num percent;
  final int flatCents;
}

/// One owner-defined extra client-intake field — mirrors platformSettings.js
/// `clients.customProfileFields` entries (`{id, label, type}`).
class CustomProfileField {
  const CustomProfileField({required this.id, required this.label, this.type = "text"});

  final String id;
  final String label;
  final String type; // text | number | date
}

/// Mirrors data/platformSettings.js's owner-editable settings object.
/// A handful of read-only client-facing screens still reference the
/// hardcoded defaults in core/utils/platform_settings.dart rather than this
/// live provider (documented there) — this is the coach-facing settings UI
/// itself, which is real and fully interactive.
class PlatformSettings {
  const PlatformSettings({
    this.lateCancellationHours = 12,
    this.blockRescheduleInWindow = true,
    this.lateCancellationFeeCents = 1500,
    this.noShowCancelHours = 4,
    this.noShowFeeCents = 2500,
    this.maxBookingHorizonDays = 30,
    this.minBookingLeadHours = 2,
    this.bookingCoachScope = "assigned",
    this.semiPrivateCap = 4,
    this.twoFactorRequirement = "off",
    this.coachClientScope = "all",
    this.coachCanViewRevenue = false,
    this.coachCanSeeOtherSchedules = false,
    this.coachCanEditClientWorkouts = true,
    this.messageIdentity = "self",
    this.requiredProfileFields = const ["phone", "birthday", "city"],
    this.customProfileFields = const [],
    this.requireWaiverAtSignup = true,
    this.clientsCanMessageAnyCoach = false,
    this.achOffered = false,
    this.cardFee = const FeeProfile(label: "Card Processing Fee"),
    this.achFee = const FeeProfile(label: "Bank Transfer Fee"),
    this.checkoutDisclosureText = "",
    this.defaultBillingAnchorDay,
    this.refundFeeOnRefund = false,
    this.autoCarryOverLastWeight = true,
    this.defaultWeightUnit = "lb",
    this.clientsCanSwapExercises = false,
    this.businessTimeZone = "America/Los_Angeles",
    this.businessName = "ONE Fitness Marketplace",
    this.offeredSessionTypes = const ["semi-private", "one-on-one", "large-group"],
    this.offeredDisciplines = const ["personal-training", "boxing", "hike", "outdoor-hiit", "stretch", "stick-mobility", "yoga"],
    this.sessionTypeCaps = const {},
    this.singleSessionPriceCents = const {},
    this.singleSessionAllowed = const {},
    this.locations = const [],
    this.supportPhone = "",
    this.defaultLocationName = "",
    this.locationLat,
    this.locationLng,
    this.locationName = "",
    this.locationAddress = "",
    this.locationHint = "",
    this.meritBadgeHabitPercent = 80,
    this.meritBadgeHabitWeeks = 3,
    this.badgeFullHouseCents = 2500,
    this.badgePrFactoryCents = 2500,
    this.badgeCheckInCents = 2500,
    this.badgeComebackCents = 3500,
    this.badgeHabitCoachCents = 2500,
    this.badgeChallengeCoachCents = 2500,
    this.badgeCoachOfMonthCents = 5000,
    this.badgeSessionsCoachedCents = 0,
    this.badgeClientMilestoneCents = 0,
    this.badgeRetentionCents = 0,
    this.beepSounds = const {},
    this.renewalDiscountEnabled = true,
    this.renewalDiscountPercent = kRenewDiscountPercent,
    this.renewalDiscountSessions = kRenewDiscountSessions,
  });

  final int lateCancellationHours;
  final bool blockRescheduleInWindow;

  /// The late-cancellation amount ($15). The owner charges this whenever
  /// they mark Late Cancel. A coach charges this only when they mark Late
  /// Cancel more than [noShowCancelHours] before the start. After the
  /// start, a coach can check in or mark a no-show. A client cancelling
  /// their own session is charged this only between [noShowCancelHours]
  /// and [lateCancellationHours].
  /// The session goes back (see membership_utils.dart's
  /// kGiveBackAttendanceStatuses).
  final int lateCancellationFeeCents;

  /// Inside this many hours, a client cancelling their own session pays
  /// [noShowFeeCents]. A coach cannot mark Late Cancel in this window
  /// before the session starts. The owner can. The session is still
  /// returned. A coach-marked no-show is what uses it.
  final int noShowCancelHours;

  /// Charged when a client cancels inside [noShowCancelHours], and when a
  /// coach marks a real no-show. A coach or owner Late Cancel uses
  /// [lateCancellationFeeCents] instead. The client cancel does not use
  /// the session. The no-show does.
  final int noShowFeeCents;

  final int maxBookingHorizonDays;
  final int minBookingLeadHours;
  final String bookingCoachScope; // assigned | any
  final int semiPrivateCap;
  final String twoFactorRequirement; // off | staff | everyone
  final String coachClientScope; // own | all
  final bool coachCanViewRevenue;
  final bool coachCanSeeOtherSchedules;

  /// Off gives coaches read-only Plans — only the owner can build or edit
  /// workout/nutrition programs (see plans_tab.dart / program_builder_screen.dart).
  final bool coachCanEditClientWorkouts;
  final String messageIdentity; // self | business
  final List<String> requiredProfileFields; // subset of phone|birthday|city
  final List<CustomProfileField> customProfileFields;
  final bool requireWaiverAtSignup;
  final bool clientsCanMessageAnyCoach;
  final bool achOffered;
  final FeeProfile cardFee;
  final FeeProfile achFee;
  final String checkoutDisclosureText;

  /// Billing Cycle Anchor Date spec §2 — day-of-month (1-28) new
  /// subscriptions bill on going forward. Null means "off" — a new
  /// membership just bills on whatever day checkout happens, the
  /// pre-this-feature default. Only used at creation time (create-
  /// checkout-session); never retroactively shifts an existing client's
  /// own billing_anchor_day (see ClientInfo.billingAnchorDay).
  final int? defaultBillingAnchorDay;
  final bool refundFeeOnRefund;
  final bool autoCarryOverLastWeight;
  final String defaultWeightUnit; // lb | kg
  final bool clientsCanSwapExercises;
  final String businessTimeZone;
  final String businessName;

  // ── Services tab ──
  /// Which session types and disciplines the gym offers. Everything not
  /// listed disappears from the pickers staff and clients see when creating
  /// or booking a session — the catalogue itself is fixed, this narrows it.
  final List<String> offeredSessionTypes;
  final List<String> offeredDisciplines;

  /// How many clients each session type takes, by type key — the owner's own
  /// class-size limit, including for types they added themselves. A type with
  /// no entry here uses the built-in default (see capFor).
  final Map<String, int> sessionTypeCaps;

  /// One-off session price per session type, in cents, and whether a client
  /// with no membership or package may buy one. A type with no entry (or Off,
  /// or a zero price) requires a membership or package.
  final Map<String, int> singleSessionPriceCents;
  final Map<String, bool> singleSessionAllowed;

  /// The price a single session of [type] costs, or null when single sessions
  /// aren't offered for it.
  int? singleSessionPriceFor(String type) {
    final p = singleSessionPriceCents[type] ?? 0;
    return (singleSessionAllowed[type] ?? false) && p > 0 ? p : null;
  }

  /// Offered types with the retired assessment session types removed, so
  /// they cannot be picked even if an older settings row still lists them.
  List<String> get activeSessionTypes =>
      [for (final t in offeredSessionTypes) if (!isRetiredSessionType(t)) t];

  bool get anySingleSessionOffered => activeSessionTypes.any((t) => singleSessionPriceFor(t) != null);

  /// Every location the gym runs sessions at. Empty means the single
  /// location in [locationName]/[locationAddress]/[locationHint] above.
  final List<GymLocation> locations;

  /// The number clients and coaches reach the gym on — the Chat screen's
  /// call button and the Support page both dial this, so it's changed in one
  /// place. Empty hides both.
  final String supportPhone;

  /// Which of [allLocations] is the gym's default, by name. A coach who
  /// hasn't set a location of their own runs sessions here, and it's what a
  /// client sees pre-selected when booking. Empty means "the first one",
  /// so a gym that never touches this still behaves sensibly.
  final String defaultLocationName;

  /// Cached coordinates for the main location's address — the same
  /// role [GymLocation.lat]/[GymLocation.lng] play for the others.
  final double? locationLat;
  final double? locationLng;

  /// The locations to choose from, always including the main one — so this
  /// is never empty as long as a location name is set.
  List<GymLocation> get allLocations => [
        if (locationName.trim().isNotEmpty)
          GymLocation(
            name: locationName,
            address: locationAddress,
            hint: locationHint,
            lat: locationLat,
            lng: locationLng,
          ),
        ...locations.where((l) => l.name.trim().isNotEmpty && l.name != locationName),
      ];

  /// The default location itself — the one named by [defaultLocationName]
  /// when it still exists, otherwise the first location the gym has. Null
  /// only when no location has been set up at all.
  GymLocation? get defaultLocation {
    final all = allLocations;
    if (all.isEmpty) return null;
    final match = all.where((l) => l.name == defaultLocationName);
    return match.isNotEmpty ? match.first : all.first;
  }

  /// Where a coach's sessions happen: their own location if they set one,
  /// otherwise the gym default. One place so booking, the schedule and the
  /// calendar feed can't disagree about it.
  String? locationForCoach(String? coachLocationName) {
    final own = coachLocationName?.trim() ?? "";
    if (own.isNotEmpty) return own;
    return defaultLocation?.name;
  }

  // ── Location tab ──
  /// The gym's physical location. Shown to clients on sessions whose coach
  /// hasn't set their own, and in the calendar feed.
  final String locationName;
  final String locationAddress;

  /// Parking / arrival notes, e.g. "Side entrance, buzz 4".
  final String locationHint;
  final int meritBadgeHabitPercent;
  final int meritBadgeHabitWeeks;

  /// Coach Merit Badge System — dollar rewards, owner-editable. Changing
  /// one only ever affects FUTURE badge earnings; each earned badge
  /// snapshots its own reward_cents at the moment it's awarded (see
  /// coach_merit_badge_utils.dart / SupabaseService.finalizeCoachBadgesForMonth),
  /// so past payouts never retroactively change.
  final int badgeFullHouseCents;
  final int badgePrFactoryCents;
  final int badgeCheckInCents;
  final int badgeComebackCents;
  final int badgeHabitCoachCents;
  final int badgeChallengeCoachCents;
  final int badgeCoachOfMonthCents;
  final int badgeSessionsCoachedCents;
  final int badgeClientMilestoneCents;
  final int badgeRetentionCents;

  /// Which alert tone each Beep Your Coach request plays on the coach's
  /// phone, keyed by request type ("help" | "spot" | "done"). Set by the
  /// owner and applied to every coach, so the gym sounds the same whoever
  /// is running the floor. A missing or unknown id falls back to that
  /// type's first option — see resolveSound.
  final Map<String, String> beepSounds;

  /// Package renewal discount (Customize Platform → Coupons). Off means a
  /// running-out package is not offered a discount. The full-price reminder
  /// at 2 sessions left is separate and always stays. Defaults match the
  /// offer from before this could be edited: on, 5%, at 8 sessions left.
  final bool renewalDiscountEnabled;
  final int renewalDiscountPercent;
  final int renewalDiscountSessions;

  RenewalOfferSettings get renewalOffer => RenewalOfferSettings(
        enabled: renewalDiscountEnabled,
        percent: renewalDiscountPercent,
        sessionsLeft: renewalDiscountSessions,
      );

  PlatformSettings copyWith({
    int? lateCancellationHours,
    bool? blockRescheduleInWindow,
    int? lateCancellationFeeCents,
    int? noShowCancelHours,
    int? noShowFeeCents,
    int? maxBookingHorizonDays,
    int? minBookingLeadHours,
    String? bookingCoachScope,
    int? semiPrivateCap,
    String? twoFactorRequirement,
    String? coachClientScope,
    bool? coachCanViewRevenue,
    bool? coachCanSeeOtherSchedules,
    bool? coachCanEditClientWorkouts,
    String? messageIdentity,
    List<String>? requiredProfileFields,
    List<CustomProfileField>? customProfileFields,
    bool? requireWaiverAtSignup,
    bool? clientsCanMessageAnyCoach,
    bool? achOffered,
    FeeProfile? cardFee,
    FeeProfile? achFee,
    String? checkoutDisclosureText,
    int? defaultBillingAnchorDay,
    bool clearDefaultBillingAnchorDay = false,
    bool? refundFeeOnRefund,
    bool? autoCarryOverLastWeight,
    String? defaultWeightUnit,
    bool? clientsCanSwapExercises,
    String? businessTimeZone,
    String? businessName,
    List<String>? offeredSessionTypes,
    List<String>? offeredDisciplines,
    Map<String, int>? sessionTypeCaps,
    Map<String, int>? singleSessionPriceCents,
    Map<String, bool>? singleSessionAllowed,
    List<GymLocation>? locations,
    String? supportPhone,
    String? defaultLocationName,
    double? locationLat,
    double? locationLng,
    String? locationName,
    String? locationAddress,
    String? locationHint,
    int? meritBadgeHabitPercent,
    int? meritBadgeHabitWeeks,
    int? badgeFullHouseCents,
    int? badgePrFactoryCents,
    int? badgeCheckInCents,
    int? badgeComebackCents,
    int? badgeHabitCoachCents,
    int? badgeChallengeCoachCents,
    int? badgeCoachOfMonthCents,
    int? badgeSessionsCoachedCents,
    int? badgeClientMilestoneCents,
    int? badgeRetentionCents,
    Map<String, String>? beepSounds,
    bool? renewalDiscountEnabled,
    int? renewalDiscountPercent,
    int? renewalDiscountSessions,
  }) =>
      PlatformSettings(
        lateCancellationHours: lateCancellationHours ?? this.lateCancellationHours,
        blockRescheduleInWindow: blockRescheduleInWindow ?? this.blockRescheduleInWindow,
        lateCancellationFeeCents: lateCancellationFeeCents ?? this.lateCancellationFeeCents,
        noShowCancelHours: noShowCancelHours ?? this.noShowCancelHours,
        noShowFeeCents: noShowFeeCents ?? this.noShowFeeCents,
        maxBookingHorizonDays: maxBookingHorizonDays ?? this.maxBookingHorizonDays,
        minBookingLeadHours: minBookingLeadHours ?? this.minBookingLeadHours,
        bookingCoachScope: bookingCoachScope ?? this.bookingCoachScope,
        semiPrivateCap: semiPrivateCap ?? this.semiPrivateCap,
        twoFactorRequirement: twoFactorRequirement ?? this.twoFactorRequirement,
        coachClientScope: coachClientScope ?? this.coachClientScope,
        coachCanViewRevenue: coachCanViewRevenue ?? this.coachCanViewRevenue,
        coachCanSeeOtherSchedules: coachCanSeeOtherSchedules ?? this.coachCanSeeOtherSchedules,
        coachCanEditClientWorkouts: coachCanEditClientWorkouts ?? this.coachCanEditClientWorkouts,
        messageIdentity: messageIdentity ?? this.messageIdentity,
        requiredProfileFields: requiredProfileFields ?? this.requiredProfileFields,
        customProfileFields: customProfileFields ?? this.customProfileFields,
        requireWaiverAtSignup: requireWaiverAtSignup ?? this.requireWaiverAtSignup,
        clientsCanMessageAnyCoach: clientsCanMessageAnyCoach ?? this.clientsCanMessageAnyCoach,
        achOffered: achOffered ?? this.achOffered,
        cardFee: cardFee ?? this.cardFee,
        achFee: achFee ?? this.achFee,
        checkoutDisclosureText: checkoutDisclosureText ?? this.checkoutDisclosureText,
        defaultBillingAnchorDay: clearDefaultBillingAnchorDay ? null : (defaultBillingAnchorDay ?? this.defaultBillingAnchorDay),
        refundFeeOnRefund: refundFeeOnRefund ?? this.refundFeeOnRefund,
        autoCarryOverLastWeight: autoCarryOverLastWeight ?? this.autoCarryOverLastWeight,
        defaultWeightUnit: defaultWeightUnit ?? this.defaultWeightUnit,
        clientsCanSwapExercises: clientsCanSwapExercises ?? this.clientsCanSwapExercises,
        businessTimeZone: businessTimeZone ?? this.businessTimeZone,
        businessName: businessName ?? this.businessName,
        offeredSessionTypes: offeredSessionTypes ?? this.offeredSessionTypes,
        offeredDisciplines: offeredDisciplines ?? this.offeredDisciplines,
        sessionTypeCaps: sessionTypeCaps ?? this.sessionTypeCaps,
        singleSessionPriceCents: singleSessionPriceCents ?? this.singleSessionPriceCents,
        singleSessionAllowed: singleSessionAllowed ?? this.singleSessionAllowed,
        locations: locations ?? this.locations,
        supportPhone: supportPhone ?? this.supportPhone,
        defaultLocationName: defaultLocationName ?? this.defaultLocationName,
        locationLat: locationLat ?? this.locationLat,
        locationLng: locationLng ?? this.locationLng,
        locationName: locationName ?? this.locationName,
        locationAddress: locationAddress ?? this.locationAddress,
        locationHint: locationHint ?? this.locationHint,
        meritBadgeHabitPercent: meritBadgeHabitPercent ?? this.meritBadgeHabitPercent,
        meritBadgeHabitWeeks: meritBadgeHabitWeeks ?? this.meritBadgeHabitWeeks,
        badgeFullHouseCents: badgeFullHouseCents ?? this.badgeFullHouseCents,
        badgePrFactoryCents: badgePrFactoryCents ?? this.badgePrFactoryCents,
        beepSounds: beepSounds ?? this.beepSounds,
        badgeCheckInCents: badgeCheckInCents ?? this.badgeCheckInCents,
        badgeComebackCents: badgeComebackCents ?? this.badgeComebackCents,
        badgeHabitCoachCents: badgeHabitCoachCents ?? this.badgeHabitCoachCents,
        badgeChallengeCoachCents: badgeChallengeCoachCents ?? this.badgeChallengeCoachCents,
        badgeCoachOfMonthCents: badgeCoachOfMonthCents ?? this.badgeCoachOfMonthCents,
        badgeSessionsCoachedCents: badgeSessionsCoachedCents ?? this.badgeSessionsCoachedCents,
        badgeClientMilestoneCents: badgeClientMilestoneCents ?? this.badgeClientMilestoneCents,
        badgeRetentionCents: badgeRetentionCents ?? this.badgeRetentionCents,
        renewalDiscountEnabled: renewalDiscountEnabled ?? this.renewalDiscountEnabled,
        renewalDiscountPercent: renewalDiscountPercent ?? this.renewalDiscountPercent,
        renewalDiscountSessions: renewalDiscountSessions ?? this.renewalDiscountSessions,
      );
}

class PlatformSettingsNotifier extends Notifier<PlatformSettings> {
  @override
  PlatformSettings build() => const PlatformSettings();

  void update(PlatformSettings Function(PlatformSettings) f) {
    state = f(state);
    LiveCatalog.sessionTypes = state.activeSessionTypes.toSet();
    LiveCatalog.disciplines = state.offeredDisciplines.toSet();
    LiveCatalog.caps = state.sessionTypeCaps;
  }
}

final platformSettingsProvider = NotifierProvider<PlatformSettingsNotifier, PlatformSettings>(PlatformSettingsNotifier.new);

/// Customize Platform → Services is the catalogue: a session type or
/// discipline the owner deleted there is gone from every picker, booking
/// step and coach profile in the app. These are the one check they all use.
extension OfferedCatalog on PlatformSettings {
  /// A blank discipline is Intake (no discipline). "assessment" is only how
  /// older assessment bookings were filed, so those rows still match.
  bool offersDiscipline(String key) =>
      isBlankDiscipline(key) || key == "assessment" || offeredDisciplines.contains(key);

  /// Retired assessment session types are never offered, even if a saved
  /// settings row still lists them.
  bool offersSessionType(String key) => !isRetiredSessionType(key) && offeredSessionTypes.contains(key);
}
