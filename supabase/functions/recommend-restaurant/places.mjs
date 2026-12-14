// Distance for a restaurant name search.
// No network and no secrets. The client's coordinates are used to build
// one Places request and to measure the results. They are not returned,
// logged, or stored.
//
// fits() and the protein order live in menu.mjs and are not touched here.

const EARTH_METRES = 6371000;
const METRES_PER_MILE = 1609.344;

/** Largest circle Places Text Search accepts, in metres. */
export const MAX_BIAS_RADIUS_METRES = 50000;

const FIELD_MASK = "places.id,places.displayName,places.formattedAddress";

function finite(value) {
  // Number(null) and Number("") are 0. A missing coordinate must not
  // become the equator or the prime meridian.
  if (value == null || typeof value === "boolean") return null;
  if (typeof value === "string" && value.trim() === "") return null;
  const n = typeof value === "string" ? Number(value.trim()) : Number(value);
  return Number.isFinite(n) ? n : null;
}

/**
 * A latitude or longitude the search can use.
 * A non-number is ignored. A value more than a degree outside the legal
 * range is ignored too — clamping that onto the pole or the date line
 * would aim the search at the wrong place. A value just outside the range
 * is pulled back in.
 */
function clampCoord(value, min, max) {
  const n = finite(value);
  if (n == null) return null;
  if (n < min - 1 || n > max + 1) return null;
  return Math.min(max, Math.max(min, n));
}

/** The client's point, or null when the phone did not send a usable one. */
export function searchOrigin(lat, lng) {
  const latitude = clampCoord(lat, -90, 90);
  const longitude = clampCoord(lng, -180, 180);
  if (latitude == null || longitude == null) return null;
  return { lat: latitude, lng: longitude };
}

/** Circle radius in metres, clamped to the range Places accepts. */
export function biasRadiusMetres(value = MAX_BIAS_RADIUS_METRES) {
  const n = finite(value);
  const chosen = n == null ? MAX_BIAS_RADIUS_METRES : n;
  return Math.min(MAX_BIAS_RADIUS_METRES, Math.max(0, chosen));
}

/**
 * locationBias for places:searchText. A circle around the client, not a
 * hard boundary, so a match farther out can still come back. Null when
 * there is no usable point — the request then stays exactly as it was.
 */
export function locationBias(origin) {
  const point = origin ? searchOrigin(origin.lat, origin.lng) : null;
  if (!point) return null;
  return {
    circle: {
      center: { latitude: point.lat, longitude: point.lng },
      radius: biasRadiusMetres(),
    },
  };
}

/** Body for places:searchText. Coordinates appear only inside locationBias. */
export function placesSearchBody(query, origin) {
  const body = {
    textQuery: String(query ?? ""),
    includedType: "restaurant",
    pageSize: 5,
  };
  const bias = locationBias(origin);
  if (!bias) return body;
  // DISTANCE asks Places for the nearest matches in this short list.
  // The circle is a bias, so a farther match can still be included.
  return { ...body, locationBias: bias, rankPreference: "DISTANCE" };
}

/** Field mask. places.location is requested only when we can measure it. */
export function placesFieldMask(origin) {
  return searchOrigin(origin?.lat, origin?.lng) ? `${FIELD_MASK},places.location` : FIELD_MASK;
}

export function milesBetween(aLat, aLng, bLat, bLng) {
  const toRad = (deg) => (deg * Math.PI) / 180;
  const dLat = toRad(bLat - aLat);
  const dLng = toRad(bLng - aLng);
  const lat1 = toRad(aLat);
  const lat2 = toRad(bLat);
  const h = Math.sin(dLat / 2) ** 2 +
    Math.cos(lat1) * Math.cos(lat2) * Math.sin(dLng / 2) ** 2;
  const metres = 2 * EARTH_METRES * Math.asin(Math.min(1, Math.sqrt(h)));
  return metres / METRES_PER_MILE;
}

/**
 * Nearest first. A place with no usable distance stays at the end, in the
 * order it arrived. Nothing is removed.
 */
export function sortPlacesByDistance(places) {
  const list = Array.isArray(places) ? places : [];
  return list
    .map((place, index) => ({ place, index }))
    .sort((a, b) => {
      const da = Number(a.place?.miles);
      const db = Number(b.place?.miles);
      const aOk = Number.isFinite(da) && da >= 0;
      const bOk = Number.isFinite(db) && db >= 0;
      if (aOk && bOk && da !== db) return da - db;
      if (aOk !== bOk) return aOk ? -1 : 1;
      return a.index - b.index;
    })
    .map((row) => row.place);
}

/**
 * Attach miles from [origin] and drop the place coordinates. Without a
 * usable origin, the places come back unchanged apart from those coordinates.
 */
export function withMiles(places, origin) {
  const list = Array.isArray(places) ? places : [];
  const point = origin ? searchOrigin(origin.lat, origin.lng) : null;
  return list.map((place) => {
    const row = place && typeof place === "object" ? place : {};
    const lat = finite(row.lat);
    const lng = finite(row.lng);
    const base = { id: row.id, name: row.name, address: row.address };
    const usable = point &&
      lat != null &&
      lng != null &&
      lat >= -90 &&
      lat <= 90 &&
      lng >= -180 &&
      lng <= 180;
    if (!usable) return base;
    return { ...base, miles: milesBetween(point.lat, point.lng, lat, lng) };
  });
}

/** What the phone receives. No coordinates. Miles to one decimal. */
export function publicPlaces(places) {
  return sortPlacesByDistance(places).map((place) => {
    const out = {
      id: place?.id == null ? "" : String(place.id),
      name: place?.name == null ? "" : String(place.name),
      address: place?.address == null ? "" : String(place.address),
    };
    const miles = Number(place?.miles);
    if (Number.isFinite(miles) && miles >= 0) {
      out.miles = Math.round(miles * 10) / 10;
    }
    return out;
  });
}
