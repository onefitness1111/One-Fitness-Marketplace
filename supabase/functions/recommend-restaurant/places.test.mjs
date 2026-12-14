import assert from "node:assert/strict";
import test from "node:test";
import {
  biasRadiusMetres,
  locationBias,
  MAX_BIAS_RADIUS_METRES,
  milesBetween,
  placesFieldMask,
  placesSearchBody,
  publicPlaces,
  searchOrigin,
  sortPlacesByDistance,
  withMiles,
} from "./places.mjs";

const origin = { lat: 34.05, lng: -118.25 };

test("a usable point is kept and a bad one is ignored or clamped", () => {
  assert.deepEqual(searchOrigin(34.05, -118.25), origin);
  assert.deepEqual(searchOrigin("34.05", "-118.25"), origin);
  assert.equal(searchOrigin("nope", 1), null);
  assert.equal(searchOrigin(34.05, null), null);
  assert.equal(searchOrigin(null, null), null);
  assert.equal(searchOrigin("", ""), null);
  assert.equal(searchOrigin(34.05, false), null);
  assert.equal(searchOrigin(undefined, undefined), null);
  assert.deepEqual(searchOrigin(0, 0), { lat: 0, lng: 0 });
  // More than a degree outside the map is not a coordinate.
  assert.equal(searchOrigin(91.2, 10), null);
  assert.equal(searchOrigin(34, 181.2), null);
  // Just outside the legal range is pulled back in.
  assert.deepEqual(searchOrigin(90.4, -180.4), { lat: 90, lng: -180 });
  assert.deepEqual(searchOrigin(-90.2, 180.2), { lat: -90, lng: 180 });
});

test("the bias circle is clamped to the range Places accepts", () => {
  assert.equal(biasRadiusMetres(), MAX_BIAS_RADIUS_METRES);
  assert.equal(biasRadiusMetres(80000), 50000);
  assert.equal(biasRadiusMetres(-4), 0);
  assert.equal(biasRadiusMetres(Number.NaN), 50000);
  assert.equal(biasRadiusMetres("wide"), 50000);

  const bias = locationBias(origin);
  assert.equal(bias.circle.radius, 50000);
  assert.deepEqual(bias.circle.center, { latitude: 34.05, longitude: -118.25 });
  assert.equal(locationBias(null), null);
  assert.equal(locationBias({ lat: 400, lng: 10 }), null);
});

test("without a point the Places request is unchanged", () => {
  assert.deepEqual(placesSearchBody("Harbor Grill", null), {
    textQuery: "Harbor Grill",
    includedType: "restaurant",
    pageSize: 5,
  });
  assert.equal(placesFieldMask(null), "places.id,places.displayName,places.formattedAddress");
  assert.equal("locationBias" in placesSearchBody("Harbor Grill", { lat: 400, lng: 1 }), false);
});

test("with a point the request is a circle bias and asks for location", () => {
  const body = placesSearchBody("Harbor Grill", origin);
  assert.equal(body.rankPreference, "DISTANCE");
  assert.equal(body.textQuery, "Harbor Grill");
  assert.equal(body.locationBias.circle.radius, 50000);
  assert.equal(body.locationBias.circle.center.latitude, origin.lat);
  assert.equal(body.locationBias.circle.center.longitude, origin.lng);
  assert.equal("lat" in body, false);
  assert.equal("lng" in body, false);
  assert.equal(
    placesFieldMask(origin),
    "places.id,places.displayName,places.formattedAddress,places.location",
  );
});

test("a mile north measures about one mile", () => {
  const north = 34 + (1609.344 / 6371000) * (180 / Math.PI);
  const miles = milesBetween(34, -118.25, north, -118.25);
  assert.ok(Math.abs(miles - 1) < 0.01, String(miles));
  assert.equal(milesBetween(34.05, -118.25, 34.05, -118.25), 0);
});

test("places sort nearest first and keep a place with no distance", () => {
  const ranked = publicPlaces(withMiles([
    { id: "far", name: "Market Bowl", address: "800 Olive Avenue", lat: 34.2, lng: -118.25 },
    { id: "none", name: "Night Noodles", address: "400 Airport Way" },
    { id: "near", name: "Corner Tacos", address: "15 Pine Street", lat: 34.056, lng: -118.25 },
    { id: "mid", name: "Harbor Grill", address: "120 Market Street", lat: 34.08, lng: -118.25 },
  ], origin));

  assert.deepEqual(ranked.map((place) => place.name), [
    "Corner Tacos",
    "Harbor Grill",
    "Market Bowl",
    "Night Noodles",
  ]);
  assert.ok(ranked[0].miles < ranked[1].miles);
  assert.ok(ranked[1].miles < ranked[2].miles);
  assert.equal("miles" in ranked[3], false);
  assert.equal(ranked.length, 4);

  const encoded = JSON.stringify(ranked);
  assert.equal(encoded.includes("34.05"), false);
  assert.equal(encoded.includes("-118.25"), false);
  assert.equal(encoded.includes("34.056"), false);
  for (const place of ranked) {
    assert.equal("lat" in place, false);
    assert.equal("lng" in place, false);
    assert.equal("latitude" in place, false);
    assert.equal("longitude" in place, false);
  }
});

test("the same distance keeps the original order", () => {
  const ordered = sortPlacesByDistance([
    { name: "A", miles: 1.5 },
    { name: "B", miles: 1.5 },
    { name: "C", miles: 0.4 },
  ]);
  assert.deepEqual(ordered.map((place) => place.name), ["C", "A", "B"]);
});

test("a missing or negative distance sorts last and is not returned as miles", () => {
  const ordered = sortPlacesByDistance([
    { name: "Bad", miles: -1 },
    { name: "Ok", miles: 3 },
    { name: "Missing", miles: Number.NaN },
  ]);
  assert.deepEqual(ordered.map((place) => place.name), ["Ok", "Bad", "Missing"]);

  const published = publicPlaces([
    { id: "b", name: "B", address: "", miles: 0.149 },
    { id: "a", name: "A", address: "", miles: 0.141 },
    { id: "z", name: "Z", address: "", miles: -2 },
  ]);
  assert.deepEqual(published.map((place) => place.name), ["A", "B", "Z"]);
  assert.equal(published[0].miles, 0.1);
  assert.equal(published[1].miles, 0.1);
  assert.equal("miles" in published[2], false);
});

test("without a point, place coordinates are dropped and order stays", () => {
  const places = publicPlaces(withMiles([
    { id: "1", name: "First", address: "A", lat: 34.2, lng: -118.2 },
    { id: "2", name: "Second", address: "B", lat: 34.01, lng: -118.2 },
  ], null));
  assert.deepEqual(places.map((place) => place.name), ["First", "Second"]);
  assert.equal("miles" in places[0], false);
  assert.equal(JSON.stringify(places).includes("34.2"), false);
});
