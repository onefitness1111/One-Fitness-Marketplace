import Flutter
import Photos
import UIKit

/// Hands a workout card to Instagram, Facebook, or X.
/// Meta tracking stays off. The App ID is only a source id on the share URL.
enum SocialShare {
  static func register(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "com.onefitness/social_share",
      binaryMessenger: messenger
    )
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "installed":
        let app = (call.arguments as? [String: Any])?["app"] as? String ?? ""
        result(isInstalled(app))
      case "share":
        guard let args = call.arguments as? [String: Any] else {
          result("failed")
          return
        }
        share(args, result: result)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private static func isInstalled(_ app: String) -> Bool {
    let scheme: String
    switch app {
    case "instagram":
      scheme = "instagram://app"
    case "facebook":
      scheme = "facebook-stories://share"
    case "x":
      scheme = "twitter://post"
    default:
      return false
    }
    guard let url = URL(string: scheme) else { return false }
    return UIApplication.shared.canOpenURL(url)
  }

  private static func share(_ args: [String: Any], result: @escaping FlutterResult) {
    let action = args["action"] as? String ?? ""
    let path = args["path"] as? String ?? ""
    let mime = args["mime"] as? String ?? ""
    let appId = (args["appId"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    switch action {
    case "instagram_story":
      openPasteboard(
        urlString: "instagram-stories://share?source_application=\(appId)",
        installedProbe: "instagram://app",
        backgroundKey: mime.hasPrefix("video")
          ? "com.instagram.sharedSticker.backgroundVideo"
          : "com.instagram.sharedSticker.backgroundImage",
        appIdKey: "com.instagram.sharedSticker.appID",
        path: path,
        appId: appId,
        result: result
      )
    case "instagram_reel":
      openPasteboard(
        urlString: "instagram-reels://share",
        installedProbe: "instagram://app",
        backgroundKey: "com.instagram.sharedSticker.backgroundVideo",
        appIdKey: "com.instagram.sharedSticker.appID",
        path: path,
        appId: appId,
        result: result
      )
    case "facebook_story":
      openPasteboard(
        urlString: "facebook-stories://share",
        installedProbe: "facebook-stories://share",
        backgroundKey: mime.hasPrefix("video")
          ? "com.facebook.sharedSticker.backgroundVideo"
          : "com.facebook.sharedSticker.backgroundImage",
        appIdKey: "com.facebook.sharedSticker.appID",
        path: path,
        appId: appId,
        result: result
      )
    case "instagram_library":
      openInstagramLibrary(path: path, result: result)
    default:
      result("unsupported")
    }
  }

  private static func appIdIsReal(_ appId: String) -> Bool {
    guard appId.count >= 6, !appId.contains("PLACEHOLDER") else { return false }
    return appId.unicodeScalars.allSatisfy { CharacterSet.decimalDigits.contains($0) }
  }

  private static func openPasteboard(
    urlString: String,
    installedProbe: String,
    backgroundKey: String,
    appIdKey: String,
    path: String,
    appId: String,
    result: @escaping FlutterResult
  ) {
    guard appIdIsReal(appId) else {
      result("failed")
      return
    }
    guard let probe = URL(string: installedProbe), UIApplication.shared.canOpenURL(probe) else {
      result("not_installed")
      return
    }
    guard let url = URL(string: urlString) else {
      result("failed")
      return
    }
    let file = URL(fileURLWithPath: path)
    guard let data = try? Data(contentsOf: file), !data.isEmpty else {
      result("failed")
      return
    }
    let item: [String: Any] = [
      backgroundKey: data,
      appIdKey: appId,
    ]
    let options: [UIPasteboard.OptionsKey: Any] = [
      .expirationDate: Date().addingTimeInterval(5 * 60)
    ]
    UIPasteboard.general.setItems([item], options: options)
    UIApplication.shared.open(url, options: [:]) { opened in
      result(opened ? "opened" : "failed")
    }
  }

  /// Instagram has no public way to drop a still into the Reel composer.
  /// Saving the photo and opening the library is the hand-off that puts
  /// the card in Instagram so the person can post it as a Reel.
  private static func openInstagramLibrary(path: String, result: @escaping FlutterResult) {
    guard let probe = URL(string: "instagram://app"), UIApplication.shared.canOpenURL(probe) else {
      result("not_installed")
      return
    }
    let file = URL(fileURLWithPath: path)
    guard let data = try? Data(contentsOf: file), let image = UIImage(data: data) else {
      result("failed")
      return
    }
    PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
      guard status == .authorized || status == .limited else {
        finish(result, "failed")
        return
      }
      var localId: String?
      PHPhotoLibrary.shared().performChanges({
        let request = PHAssetChangeRequest.creationRequestForAsset(from: image)
        localId = request.placeholderForCreatedAsset?.localIdentifier
      }) { success, _ in
        guard success, let localId else {
          finish(result, "failed")
          return
        }
        var parts = URLComponents()
        parts.scheme = "instagram"
        parts.host = "library"
        parts.queryItems = [URLQueryItem(name: "LocalIdentifier", value: localId)]
        guard let url = parts.url else {
          finish(result, "failed")
          return
        }
        DispatchQueue.main.async {
          UIApplication.shared.open(url, options: [:]) { opened in
            result(opened ? "opened" : "failed")
          }
        }
      }
    }
  }

  private static func finish(_ result: @escaping FlutterResult, _ value: String) {
    DispatchQueue.main.async { result(value) }
  }
}
