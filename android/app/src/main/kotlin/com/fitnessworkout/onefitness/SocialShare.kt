package com.fitnessworkout.onefitness

import android.content.ClipData
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File

/// Hands a workout card to Instagram, Facebook, or X.
/// Meta tracking stays off. The App ID is only passed on the share intent.
object SocialShare {
    private const val channelName = "com.onefitness/social_share"

    fun register(messenger: BinaryMessenger, activity: FlutterFragmentActivity) {
        MethodChannel(messenger, channelName).setMethodCallHandler { call, result ->
            when (call.method) {
                "installed" -> {
                    val app = (call.arguments as? Map<*, *>)?.get("app") as? String ?: ""
                    result.success(installed(activity, app))
                }
                "share" -> {
                    val args = call.arguments as? Map<*, *>
                    if (args == null) {
                        result.success("failed")
                        return@setMethodCallHandler
                    }
                    result.success(share(activity, args))
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun installed(activity: FlutterFragmentActivity, app: String): Boolean {
        val pkg = packageName(app) ?: return false
        return try {
            activity.packageManager.getPackageInfo(pkg, 0)
            true
        } catch (_: PackageManager.NameNotFoundException) {
            false
        }
    }

    private fun packageName(app: String): String? {
        return when (app) {
            "instagram" -> "com.instagram.android"
            "facebook" -> "com.facebook.katana"
            "x" -> "com.twitter.android"
            else -> null
        }
    }

    private fun share(activity: FlutterFragmentActivity, args: Map<*, *>): String {
        val action = args["action"] as? String ?: return "failed"
        val path = args["path"] as? String ?: return "failed"
        val mime = args["mime"] as? String ?: return "failed"
        val appId = (args["appId"] as? String ?: "").trim()
        val file = File(path)
        if (!file.exists()) return "failed"
        return try {
            when (action) {
                "instagram_story" -> story(
                    activity,
                    action = "com.instagram.share.ADD_TO_STORY",
                    pkg = "com.instagram.android",
                    appId = appId,
                    file = file,
                    mime = mime,
                )
                "instagram_reel" -> reel(activity, appId, file, mime)
                "instagram_send" -> send(activity, "com.instagram.android", file, mime)
                "facebook_story" -> facebookStory(activity, appId, file, mime)
                "x_send" -> send(activity, "com.twitter.android", file, mime)
                else -> "unsupported"
            }
        } catch (_: Exception) {
            "failed"
        }
    }

    private fun appIdIsReal(appId: String): Boolean {
        if (appId.length < 6 || appId.contains("PLACEHOLDER")) return false
        return appId.all { it.isDigit() }
    }

    private fun story(
        activity: FlutterFragmentActivity,
        action: String,
        pkg: String,
        appId: String,
        file: File,
        mime: String,
    ): String {
        if (!appIdIsReal(appId)) return "failed"
        if (!installed(activity, if (pkg.contains("instagram")) "instagram" else "facebook")) {
            return "not_installed"
        }
        val uri = uriFor(activity, file)
        val intent = Intent(action)
        intent.setPackage(pkg)
        intent.setDataAndType(uri, mime)
        intent.putExtra("source_application", appId)
        intent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        intent.clipData = ClipData.newUri(activity.contentResolver, "workout", uri)
        activity.grantUriPermission(pkg, uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
        if (intent.resolveActivity(activity.packageManager) == null) return "not_installed"
        activity.startActivity(intent)
        return "opened"
    }

    private fun reel(
        activity: FlutterFragmentActivity,
        appId: String,
        file: File,
        mime: String,
    ): String {
        if (!appIdIsReal(appId)) return "failed"
        if (!installed(activity, "instagram")) return "not_installed"
        val uri = uriFor(activity, file)
        val intent = Intent("com.instagram.share.ADD_TO_REEL")
        intent.setPackage("com.instagram.android")
        intent.setDataAndType(uri, mime)
        intent.putExtra(Intent.EXTRA_STREAM, uri)
        intent.putExtra("com.instagram.platform.extra.APPLICATION_ID", appId)
        intent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        intent.clipData = ClipData.newUri(activity.contentResolver, "workout", uri)
        activity.grantUriPermission(
            "com.instagram.android",
            uri,
            Intent.FLAG_GRANT_READ_URI_PERMISSION,
        )
        if (intent.resolveActivity(activity.packageManager) == null) return "not_installed"
        activity.startActivity(intent)
        return "opened"
    }

    private fun facebookStory(
        activity: FlutterFragmentActivity,
        appId: String,
        file: File,
        mime: String,
    ): String {
        if (!appIdIsReal(appId)) return "failed"
        if (!installed(activity, "facebook")) return "not_installed"
        val uri = uriFor(activity, file)
        val intent = Intent("com.facebook.stories.ADD_TO_STORY")
        intent.setPackage("com.facebook.katana")
        intent.setDataAndType(uri, mime)
        intent.putExtra("com.facebook.platform.extra.APPLICATION_ID", appId)
        intent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        intent.clipData = ClipData.newUri(activity.contentResolver, "workout", uri)
        activity.grantUriPermission(
            "com.facebook.katana",
            uri,
            Intent.FLAG_GRANT_READ_URI_PERMISSION,
        )
        if (intent.resolveActivity(activity.packageManager) == null) return "not_installed"
        activity.startActivity(intent)
        return "opened"
    }

    private fun send(
        activity: FlutterFragmentActivity,
        pkg: String,
        file: File,
        mime: String,
    ): String {
        val app = when (pkg) {
            "com.instagram.android" -> "instagram"
            "com.twitter.android" -> "x"
            else -> return "failed"
        }
        if (!installed(activity, app)) return "not_installed"
        val uri = uriFor(activity, file)
        val intent = Intent(Intent.ACTION_SEND)
        intent.setPackage(pkg)
        intent.type = mime
        intent.putExtra(Intent.EXTRA_STREAM, uri)
        intent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        intent.clipData = ClipData.newUri(activity.contentResolver, "workout", uri)
        activity.grantUriPermission(pkg, uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
        if (intent.resolveActivity(activity.packageManager) == null) return "not_installed"
        activity.startActivity(intent)
        return "opened"
    }

    private fun uriFor(activity: FlutterFragmentActivity, file: File): Uri {
        return FileProvider.getUriForFile(
            activity,
            "${activity.packageName}.share",
            file,
        )
    }
}
