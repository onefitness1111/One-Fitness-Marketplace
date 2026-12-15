import "package:flutter_test/flutter_test.dart";

import "package:onefitness/core/utils/booking_utils.dart";
import "package:onefitness/core/utils/merge_token_utils.dart";
import "package:onefitness/data/models/client_info.dart";
import "package:onefitness/data/models/client_record.dart";
import "package:onefitness/data/models/signature.dart";
import "package:onefitness/data/models/waiver_doc.dart";

void main() {
  const doc = WaiverDoc(
    id: "signup-waiver",
    title: "Liability waiver",
    body: "Semi-Private Coaching terms.",
  );
  final current = documentVersionHash(doc.body);
  const older = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";
  const middle = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb";

  SignedDocument sig({
    required String id,
    required String hash,
    required String signedAt,
    String? docId = "signup-waiver",
    String? guardianName,
  }) =>
      SignedDocument(
        id: id,
        docId: docId,
        title: doc.title,
        signedAt: signedAt,
        documentVersionHash: hash,
        guardianName: guardianName,
      );

  group("outstandingWaivers", () {
    test("any matching signature counts, not only the first", () {
      final out = outstandingWaivers(
        allDocs: const [doc],
        signatures: [
          sig(id: "old", hash: older, signedAt: "2026-01-01T00:00:00Z"),
          sig(id: "new", hash: current, signedAt: "2026-06-01T00:00:00Z"),
        ],
        clientPlanIds: const {},
      );
      expect(out, isEmpty);
    });

    test("an equivalent hash counts, including a chain of wording changes", () {
      final out = outstandingWaivers(
        allDocs: const [doc],
        signatures: [
          sig(id: "first", hash: older, signedAt: "2026-01-01T00:00:00Z"),
        ],
        clientPlanIds: const {},
        equivalents: [
          WaiverEquivalent(docId: doc.id, oldHash: older, newHash: middle),
          WaiverEquivalent(docId: doc.id, oldHash: middle, newHash: current),
        ],
      );
      expect(out, isEmpty);
    });

    test("a hash from another document does not cover this one", () {
      final out = outstandingWaivers(
        allDocs: const [doc],
        signatures: [
          sig(id: "other", hash: older, signedAt: "2026-01-01T00:00:00Z"),
        ],
        clientPlanIds: const {},
        equivalents: [
          WaiverEquivalent(docId: "some-other-doc", oldHash: older, newHash: current),
        ],
      );
      expect(out.map((d) => d.id), [doc.id]);
    });

    test("a failed signature load is not treated as unsigned", () {
      final out = outstandingWaivers(
        allDocs: const [doc],
        signatures: const [],
        clientPlanIds: const {},
        signaturesKnown: false,
      );
      expect(out, isEmpty);
      final check = waiverGateCheck(
        info: const ClientInfo(id: "c1", name: "Amina"),
        record: const ClientRecord(id: "c1"),
        waiverDocs: const [doc],
        signaturesKnown: false,
      );
      expect(check!.reason, "waiver-unavailable");
      expect(check.msg, contains("Try again"));
      expect(check.msg, isNot(contains("before you can book")));
    });
  });

  group("mergeSignedDocuments", () {
    test("keeps every hash and puts the newest first", () {
      final merged = mergeSignedDocuments(
        [
          sig(id: "blob-old", hash: older, signedAt: "2026-01-01T00:00:00Z"),
        ],
        [
          sig(id: "table-new", hash: current, signedAt: "2026-06-01T00:00:00Z"),
        ],
      );
      expect(merged.map((s) => s.id), ["table-new", "blob-old"]);
    });

    test("the table row wins the same signing over an older client record", () {
      final merged = mergeSignedDocuments(
        [
          sig(id: "same", hash: older, signedAt: "Jun 1, 2026", guardianName: "from the record"),
        ],
        [
          sig(id: "same", hash: current, signedAt: "2026-01-01T00:00:00Z", guardianName: "from the table"),
        ],
      );
      expect(merged, hasLength(1));
      expect(merged.first.guardianName, "from the table");
      expect(merged.first.documentVersionHash, current);
    });

    test("a home refresh does not drop the signature already on screen", () {
      final onScreen = ClientRecord(
        id: "c1",
        signatures: [
          sig(id: "table-new", hash: current, signedAt: "2026-06-01T00:00:00Z"),
        ],
      );
      final home = ClientRecord(
        id: "c1",
        signatures: [
          sig(id: "blob-old", hash: older, signedAt: "2026-01-01T00:00:00Z"),
        ],
      );
      final merged = onScreen.mergeHomeFrom(home);
      expect(merged.signatures.map((s) => s.id), containsAll(["table-new", "blob-old"]));
      expect(merged.signatures.first.id, "table-new");
    });
  });
}
