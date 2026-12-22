import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:lucide_flutter/lucide_flutter.dart";
import "package:shared_preferences/shared_preferences.dart";
import "../../../core/navigation/local_back_stack.dart";
import "../../../core/theme/app_colors.dart";
import "../../../core/utils/report_utils.dart";
import "../../../core/widgets/widgets.dart";
import "../../../data/models/report_range.dart";
import "../../../data/providers/coach_permissions_provider.dart";
import "../../../data/providers/trainer_providers.dart";
import "attendance_reports.dart";
import "date_range_filter.dart";
import "financial_reports.dart";
import "activity_log_report.dart";
import "items_sold_report.dart";
import "payroll_reports.dart";
import "profitability_report.dart";
import "rewards_report.dart";

class _ReportDef {
  const _ReportDef(
    this.key,
    this.title,
    this.description,
    this.icon,
    this.defaultPreset,
    this.builder,
  );
  final String key;
  final String title;
  final String description;
  final IconData icon;
  final String defaultPreset;
  final Widget Function(ReportRange) builder;
}

class _Category {
  const _Category(this.title, this.reports);
  final String title;
  final List<_ReportDef> reports;
}

/// Real-Time Charges — the Financial ledger (refund and waive).
const realtimeChargesReportKey = "realtime";

/// Reports that show money. A coach sees these only with "See own revenue"
/// on, and then only their own figures.
const revenueReportKeys = {
  "sales",
  "items-sold",
  realtimeChargesReportKey,
  "projected",
  "commissions",
  "payroll",
  "meritBadges",
  "profitability",
};

/// Reports only the owner opens. The activity log covers everyone's edits.
const ownerOnlyReportKeys = {"activity"};

/// Which reports a person gets. The owner gets all of them. A coach gets the
/// same reports, scoped to their own sessions and clients; the ones that show
/// money need "See own revenue", and the owner's oversight log is not theirs.
bool reportAvailable(String key, {required bool isOwner, required bool canSeeRevenue}) {
  if (isOwner) return true;
  if (ownerOnlyReportKeys.contains(key)) return false;
  if (revenueReportKeys.contains(key)) return canSeeRevenue;
  return true;
}

_ReportDef? _reportByKey(String key) {
  for (final cat in _catalog) {
    for (final report in cat.reports) {
      if (report.key == key) return report;
    }
  }
  return null;
}

final _catalog = [
  _Category("Financial", [
    _ReportDef(
      "sales",
      "Itemized Sales",
      "Every real charge in range",
      LucideIcons.receipt,
      "month",
      (r) => ItemizedSalesReport(range: r),
    ),
    _ReportDef(
      "items-sold",
      "Items Sold",
      "Memberships, packages and products — counts and previous months",
      LucideIcons.package,
      "month",
      (r) => ItemsSoldReport(range: r),
    ),
    _ReportDef(
      realtimeChargesReportKey,
      "Real-Time Charges",
      "Recent charges with refund/waive",
      LucideIcons.creditCard,
      "today",
      (r) => RealTimeChargesReport(range: r),
    ),
    _ReportDef(
      "projected",
      "Projected Revenue",
      "Active members by plan",
      LucideIcons.trendingUp,
      "month",
      (r) => ProjectedRevenueReport(range: r),
    ),
  ]),
  _Category("Visit & Utilization", [
    _ReportDef(
      "attendance",
      "Attendance Summary",
      "Sessions by attendance status",
      LucideIcons.calendarCheck,
      "month",
      (r) => AttendanceSummaryReport(range: r),
    ),
    _ReportDef(
      "utilization",
      "Session Utilization",
      "Booked vs. available slots",
      LucideIcons.percent,
      "week",
      (r) => SessionUtilizationReport(range: r),
    ),
  ]),
  _Category("Trainer & Payroll", [
    _ReportDef(
      "hours",
      "Staff Hours",
      "Estimated hours per coach",
      LucideIcons.clock,
      "month",
      (r) => StaffHoursReport(range: r),
    ),
    _ReportDef(
      "commissions",
      "Service Commissions",
      "Commission earned per coach",
      LucideIcons.badgePercent,
      "month",
      (r) => ServiceCommissionsReport(range: r),
    ),
    _ReportDef(
      "payroll",
      "Payroll Summary",
      "Pay owed per coach",
      LucideIcons.wallet,
      "month",
      (r) => CoachMeritBadgeAutoFinalize(child: PayrollSummaryReport(range: r)),
    ),
    _ReportDef(
      "meritBadges",
      "Coach Merit Badges",
      "Monthly coaching-performance badge payouts",
      LucideIcons.award,
      "month",
      (r) => CoachMeritBadgeAutoFinalize(
        child: MeritBadgeEarningsReport(range: r),
      ),
    ),
  ]),
  _Category("Profitability", [
    _ReportDef(
      "profitability",
      "Revenue vs. Payroll",
      "Net profit and margin",
      LucideIcons.scale,
      "month",
      (r) => RevenueVsPayrollReport(range: r),
    ),
  ]),
  _Category("Oversight", [
    _ReportDef(
      "activity",
      "Activity Log",
      "Who changed what — sales, edits, sessions moved or cancelled",
      LucideIcons.history,
      "month",
      (r) => ActivityLogReport(range: r),
    ),
  ]),
  _Category("Rewards", [
    _ReportDef(
      "rewards",
      "Rewards & Points",
      "Issued, redeemed, expired, and coach grants",
      LucideIcons.gift,
      "month",
      (r) => RewardsPointsReport(range: r),
    ),
  ]),
];

const _favoritesPrefKey = "onefit:report-favorites";

/// Mirrors ReportsHub.jsx (owner-only) — a catalog of reports grouped by
/// category, each opening full-screen with a shared date-range filter.
/// Search + favorites are ported (favorites persist per-device via
/// SharedPreferences, same "local, not synced across devices" behavior as
/// web's `window.storage`). CSV export is ported too, via a per-report
/// [DownloadCsvButton] (web's version is one shared `<table>` component
/// every report renders through; this port never had that, so each report
/// screen builds its own CSV rows next to its own card layout instead) —
/// same column layout/order as web's `ReportTable`, handed to the OS share
/// sheet instead of triggering a browser download.
class ReportsHubScreen extends ConsumerStatefulWidget {
  const ReportsHubScreen({super.key, this.initialReportKey});

  /// Catalog key to open immediately, such as [realtimeChargesReportKey].
  /// Null shows the report list.
  final String? initialReportKey;

  @override
  ConsumerState<ReportsHubScreen> createState() => _ReportsHubScreenState();
}

class _ReportsHubScreenState extends ConsumerState<ReportsHubScreen> {
  _ReportDef? _open;
  ReportRange? _range;
  String _query = "";
  Set<String> _favorites = {};
  MorphOrigin? _origin;

  @override
  void initState() {
    super.initState();
    _loadFavorites();
    final key = widget.initialReportKey;
    if (key != null) {
      final auth = ref.read(trainerAuthProvider);
      final isOwner = auth == null || auth == "owner";
      if (reportAvailable(key, isOwner: isOwner, canSeeRevenue: ref.read(reportRevenueVisibleProvider))) {
        _open = _reportByKey(key);
      }
    }
  }

  Future<void> _loadFavorites() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getStringList(_favoritesPrefKey);
    if (mounted && saved != null) setState(() => _favorites = saved.toSet());
  }

  Future<void> _toggleFavorite(String key) async {
    setState(() {
      _favorites = {..._favorites};
      _favorites.contains(key) ? _favorites.remove(key) : _favorites.add(key);
    });
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_favoritesPrefKey, _favorites.toList());
  }

  @override
  Widget build(BuildContext context) {
    Widget? detail;
    if (_open != null) {
      final range = _range ?? presetRange(_open!.defaultPreset);
      detail = LocalBackScope(
        isOpen: true,
        onBack: () => setState(() => _open = null),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              BackBar(
                onBack: () => setState(() => _open = null),
                title: _open!.title,
              ),
              const SizedBox(height: 4),
              Text(
                _open!.description,
                style: TextStyle(fontSize: 12, color: AppColors.mute),
              ),
              const SizedBox(height: 12),
              DateRangeFilter(
                range: range,
                onChange: (r) => setState(() => _range = r),
              ),
              const SizedBox(height: 14),
              _open!.builder(range),
            ],
          ),
        ),
      );
    }

    final auth = ref.watch(trainerAuthProvider);
    final isOwner = auth == null || auth == "owner";
    final canSeeRevenue = ref.watch(reportRevenueVisibleProvider);
    final visibleCatalog = [
      for (final cat in _catalog)
        _Category(cat.title, [
          for (final r in cat.reports)
            if (reportAvailable(r.key, isOwner: isOwner, canSeeRevenue: canSeeRevenue)) r,
        ]),
    ].where((cat) => cat.reports.isNotEmpty).toList();
    final q = _query.trim().toLowerCase();
    final filteredCatalog = q.isEmpty
        ? visibleCatalog
        : visibleCatalog
              .map(
                (cat) => _Category(
                  cat.title,
                  cat.reports
                      .where((r) => r.title.toLowerCase().contains(q))
                      .toList(),
                ),
              )
              .where((cat) => cat.reports.isNotEmpty)
              .toList();
    final favReports = [
      for (final cat in filteredCatalog)
        ...cat.reports.where((r) => _favorites.contains(r.key)),
    ];

    final list = SingleChildScrollView(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AppField(kind: FieldKind.search,
            placeholder: "Search reports…",
            onChanged: (v) => setState(() => _query = v),
          ),
          const SizedBox(height: 14),
          if (!isOwner) ...[
            HintBox(
              key: const Key("reports-coach-scope"),
              text: canSeeRevenue
                  ? "These reports cover only the sessions you ran and the clients you booked or served. Money figures are your own."
                  : "These reports cover only the sessions you ran and the clients you booked or served. Money figures are hidden.",
            ),
            const SizedBox(height: 14),
          ],
          if (favReports.isNotEmpty) ...[
            const SectionLabel("Favorites"),
            ...favReports.map(
              (r) => _ReportCard(
                report: r,
                isFavorite: true,
                onToggleFavorite: () => _toggleFavorite(r.key),
                onOpen: (card) => setState(() {
                  _origin = MorphOrigin.capture(card, radius: AppCard.radius);
                  _open = r;
                  _range = null;
                }),
              ),
            ),
            const SizedBox(height: 14),
          ],
          for (final cat in filteredCatalog) ...[
            SectionLabel(cat.title),
            ...cat.reports.map(
              (r) => _ReportCard(
                report: r,
                isFavorite: _favorites.contains(r.key),
                onToggleFavorite: () => _toggleFavorite(r.key),
                onOpen: (card) => setState(() {
                  _origin = MorphOrigin.capture(card, radius: AppCard.radius);
                  _open = r;
                  _range = null;
                }),
              ),
            ),
          ],
          if (filteredCatalog.isEmpty)
            const HintBox(text: "No reports match your search."),
        ],
      ),
    );
    return FluidDetailSwitch(
      origin: _origin,
      detail: detail == null ? null : CrispEntrance(child: detail),
      child: list,
    );
  }
}

class _ReportCard extends StatelessWidget {
  const _ReportCard({
    required this.report,
    required this.isFavorite,
    required this.onToggleFavorite,
    required this.onOpen,
  });
  final _ReportDef report;
  final bool isFavorite;
  final VoidCallback onToggleFavorite;
  final void Function(BuildContext card) onOpen;

  @override
  Widget build(BuildContext context) {
    return AppCard(
      onTapFrom: onOpen,
      child: Row(
        children: [
          Icon(report.icon, size: 18, color: AppColors.gold),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  report.title,
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 14,
                  ),
                ),
                Text(
                  report.description,
                  style: TextStyle(fontSize: 11, color: AppColors.mute),
                ),
              ],
            ),
          ),
          TapHighlight(
            onTap: onToggleFavorite,
            borderRadius: BorderRadius.circular(20),
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: Icon(
                LucideIcons.star,
                size: 17,
                color: isFavorite ? AppColors.gold : AppColors.mute,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
