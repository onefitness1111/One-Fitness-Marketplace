import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/analytics/meta_events.dart";

void main() {
  test("placeholder ids keep every Meta call silent", () async {
    expect(kMetaAppId, "META_APP_ID_PLACEHOLDER");
    expect(kMetaClientToken, "META_CLIENT_TOKEN_PLACEHOLDER");
    expect(MetaEvents.isConfigured, isFalse);

    MetaEvents.start();
    MetaEvents.logCompletedRegistration();
    MetaEvents.logSubmitApplication();
    MetaEvents.logInitiateCheckout(amountCents: 2500, contentType: MetaEvents.contentMembership);
    MetaEvents.logInitiateCheckout(amountCents: null, contentType: MetaEvents.contentProduct);
    MetaEvents.logCardPurchase(cardSettled: true, amountCents: 2500, chargeId: "pi_test");
    MetaEvents.logCardPurchase(cardSettled: false, amountCents: 2500, chargeId: "pi_test");
    MetaEvents.logSchedule();
    await MetaEvents.requestTrackingIfNeeded();
  });
}
