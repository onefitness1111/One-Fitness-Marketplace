package com.fitnessworkout.onefitness

import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine

// FlutterFragmentActivity, not FlutterActivity: Stripe's native Payment Sheet
// is presented as an Android fragment, so it needs a FragmentActivity host.
// With plain FlutterActivity the sheet fails to launch at runtime.
// Health Connect's permission request uses that same fragment result API.
// local_auth's biometric prompt also requires a FragmentActivity.
class MainActivity : FlutterFragmentActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        StoryVideoExporter.register(flutterEngine.dartExecutor.binaryMessenger, this)
        SocialShare.register(flutterEngine.dartExecutor.binaryMessenger, this)
    }
}
