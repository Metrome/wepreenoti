
import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate {

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions:
      [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {

    GeneratedPluginRegistrant.register(with: self)

    let result = super.application(
      application,
      didFinishLaunchingWithOptions: launchOptions
    )

    DispatchQueue.main.async {
      NSLog("WEPREE APNS: Requesting registration")
      application.registerForRemoteNotifications()
    }

    return result
  }

  override func application(
    _ application: UIApplication,
    didRegisterForRemoteNotificationsWithDeviceToken
      deviceToken: Data
  ) {
    NSLog("WEPREE APNS: Native registration SUCCESS")

    // Preserve Firebase/Flutter notification handling.
    super.application(
      application,
      didRegisterForRemoteNotificationsWithDeviceToken:
        deviceToken
    )
  }

  override func application(
    _ application: UIApplication,
    didFailToRegisterForRemoteNotificationsWithError
      error: Error
  ) {
    NSLog(
      "WEPREE APNS: Native registration FAILED: \(error)"
    )

    super.application(
      application,
      didFailToRegisterForRemoteNotificationsWithError:
        error
    )
  }
}
