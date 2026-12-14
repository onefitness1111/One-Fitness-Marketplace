import assert from "node:assert/strict";
import test from "node:test";
import { smsStatusMovesForward } from "./smsStatus.mjs";

test("delivery status only moves forward", () => {
  assert.equal(smsStatusMovesForward("", "queued"), true);
  assert.equal(smsStatusMovesForward("queued", "sending"), true);
  assert.equal(smsStatusMovesForward("queued", "sent"), true);
  assert.equal(smsStatusMovesForward("sending", "sent"), true);
  assert.equal(smsStatusMovesForward("sent", "delivered"), true);
  assert.equal(smsStatusMovesForward("accepted", "sent"), true);
  assert.equal(smsStatusMovesForward("queued", "queued"), false);
  assert.equal(smsStatusMovesForward("sent", "queued"), false);
  assert.equal(smsStatusMovesForward("sent", "sending"), false);
  assert.equal(smsStatusMovesForward("delivered", "sent"), false);
  assert.equal(smsStatusMovesForward("delivered", "queued"), false);
  assert.equal(smsStatusMovesForward("delivered", "delivered"), false);
});

test("failed and undelivered are final, and a late failure does not erase delivered", () => {
  assert.equal(smsStatusMovesForward("queued", "failed"), true);
  assert.equal(smsStatusMovesForward("sent", "undelivered"), true);
  assert.equal(smsStatusMovesForward("sending", "canceled"), true);
  assert.equal(smsStatusMovesForward("failed", "sent"), false);
  assert.equal(smsStatusMovesForward("failed", "delivered"), false);
  assert.equal(smsStatusMovesForward("undelivered", "queued"), false);
  assert.equal(smsStatusMovesForward("undelivered", "failed"), false);
  assert.equal(smsStatusMovesForward("failed", "undelivered"), false);
  assert.equal(smsStatusMovesForward("delivered", "failed"), false);
  assert.equal(smsStatusMovesForward("delivered", "undelivered"), false);
  assert.equal(smsStatusMovesForward("canceled", "sent"), false);
});

test("a read receipt never changes the stored status", () => {
  assert.equal(smsStatusMovesForward("", "read"), false);
  assert.equal(smsStatusMovesForward("sent", "read"), false);
  assert.equal(smsStatusMovesForward("delivered", "read"), false);
  assert.equal(smsStatusMovesForward("queued", "READ"), false);
  assert.equal(smsStatusMovesForward("sent", ""), false);
  assert.equal(smsStatusMovesForward("sent", "mystery"), false);
});
