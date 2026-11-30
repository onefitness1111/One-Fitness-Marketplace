/// One-time how-to flags, stored on `clients.tour_seen` and also under
/// `client_records.data.tourSeen` as `{dashboard, drawer}`.
typedef TourSeenFlags = ({bool dashboard, bool drawer});

TourSeenFlags emptyTourSeen = (dashboard: false, drawer: false);

TourSeenFlags tourSeenFromJson(dynamic raw) {
  if (raw is Map) {
    return (dashboard: raw["dashboard"] == true, drawer: raw["drawer"] == true);
  }
  return emptyTourSeen;
}

TourSeenFlags mergeTourSeen(TourSeenFlags a, TourSeenFlags b) =>
    (dashboard: a.dashboard || b.dashboard, drawer: a.drawer || b.drawer);

Map<String, bool> tourSeenToJson(TourSeenFlags flags) => {
  "dashboard": flags.dashboard,
  "drawer": flags.drawer,
};
