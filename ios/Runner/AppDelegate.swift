import Flutter
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let widgetBridge = WidgetBridge()

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    UNUserNotificationCenter.current().delegate = self as? UNUserNotificationCenterDelegate
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    guard let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "MobilePresentation") else {
      return
    }
    widgetBridge.attach(registrar)
    // 注册 iOS 26 原生液态玻璃底栏与迷你播放条 PlatformView。
    registrar.register(
      LiquidGlassDockFactory(messenger: registrar.messenger()),
      withId: "thmr/ios_liquid_dock"
    )
    let channel = FlutterMethodChannel(
      name: "thmr/mobile_presentation",
      binaryMessenger: registrar.messenger()
    )
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "isIPad":
        result(UIDevice.current.userInterfaceIdiom == .pad)
      case "supportsLiquidGlass":
        if #available(iOS 26.0, *) {
          result(true)
        } else {
          result(false)
        }
      case "showNativeMenu":
        guard let arguments = call.arguments as? [String: Any] else {
          result(nil)
          return
        }
        LiquidGlassMenuPresenter.present(arguments: arguments, result: result)
      case "setKeepScreenOn":
        UIApplication.shared.isIdleTimerDisabled = call.arguments as? Bool ?? false
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }
}
