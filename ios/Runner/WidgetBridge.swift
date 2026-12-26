import Flutter
import UIKit
import WidgetKit

final class WidgetBridge: NSObject, FlutterSceneLifeCycleDelegate {
  private var channel: FlutterMethodChannel?
  private var ready = false
  private var pending = ""
  private var current = RadioSnapshot()
  private var reload: DispatchWorkItem?

  func attach(_ registrar: FlutterPluginRegistrar) {
    guard let plugins = Bundle.main.builtInPlugInsURL,
          FileManager.default.fileExists(atPath: plugins.appendingPathComponent("RadioWidget.appex").path),
          RadioSnapshot.location != nil else { return }
    registrar.addSceneDelegate(self)
    current = RadioSnapshot.read()
    let channel = FlutterMethodChannel(name: "thmr/home", binaryMessenger: registrar.messenger())
    self.channel = channel
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { return result(nil) }
      let args = call.arguments as? [String: Any] ?? [:]
      switch call.method {
      case "ready":
        self.ready = true
        result(self.pending)
        self.pending = ""
      case "publish":
        var next = self.current
        let key = args["key"] as? String ?? ""
        let hasCover = args["hasCover"] as? Bool == true
        if key != next.key || !hasCover { next.cover = nil }
        next.key = key
        next.title = args["title"] as? String ?? ""
        next.artist = args["artist"] as? String ?? ""
        next.station = args["station"] as? String ?? ""
        next.playing = args["phase"] as? String != "idle" && args["paused"] as? Bool == false
        next.end = Self.date(args["endMs"])
        next.sleepUntil = Self.date(args["sleepUntilMs"])
        self.save(next)
        result(hasCover && next.cover == nil)
      case "cover":
        if args["key"] as? String == self.current.key,
           let data = (args["bytes"] as? FlutterStandardTypedData)?.data, data.count <= 262144 {
          var next = self.current
          next.cover = data
          self.save(next)
        }
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private static func date(_ value: Any?) -> Date? {
    guard let ms = value as? NSNumber, ms.doubleValue > 0 else { return nil }
    return Date(timeIntervalSince1970: ms.doubleValue / 1000)
  }

  private func save(_ snapshot: RadioSnapshot) {
    guard snapshot != current, let url = RadioSnapshot.location else { return }
    var next = snapshot
    next.recordedAt = Date()
    do {
      let data = try PropertyListEncoder().encode(next)
      try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
      current = next
      reload?.cancel()
      let work = DispatchWorkItem { WidgetCenter.shared.reloadTimelines(ofKind: RadioSnapshot.kind) }
      reload = work
      if UIApplication.shared.applicationState == .active {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
      } else {
        work.perform()
      }
    } catch {
      NSLog("无法写入 THMR 小组件快照")
    }
  }

  private func open(_ contexts: Set<UIOpenURLContext>) -> Bool {
    for context in contexts {
      let url = context.url
      guard let action = url.host, ["listen", "play", "pause", "collections"].contains(action),
            url.absoluteString == "thmr-widget://\(action)" else { continue }
      if ready { channel?.invokeMethod("open", arguments: action) }
      else { pending = action }
      return true
    }
    return false
  }

  func scene(_ scene: UIScene, willConnectTo session: UISceneSession,
             options connectionOptions: UIScene.ConnectionOptions?) -> Bool {
    open(connectionOptions?.urlContexts ?? [])
  }

  func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) -> Bool {
    open(URLContexts)
  }
}
