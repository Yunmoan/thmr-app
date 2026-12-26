import Foundation

/// 仅共享展示字段和缩略图。主应用和扩展读写同一个原子快照。
struct RadioSnapshot: Codable, Equatable {
  static let kind = "RadioWidget"
  static var location: URL? {
    FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.cn.yunmoan.thmr")?
      .appendingPathComponent("radio.plist")
  }

  var key = ""
  var station = ""
  var title = ""
  var artist = ""
  var playing = false
  var end: Date?
  var sleepUntil: Date?
  var cover: Data?
  var recordedAt = Date()

  static func read() -> RadioSnapshot {
    guard let file = location, let data = try? Data(contentsOf: file),
          let value = try? PropertyListDecoder().decode(Self.self, from: data)
    else { return RadioSnapshot() }
    return value
  }

  // 系统可能延后刷新。曲目过期或应用长时间未更新时，不再声称正在播放。
  var liveUntil: Date {
    [end, sleepUntil, recordedAt.addingTimeInterval(900)].compactMap { $0 }.min()!
  }
}
