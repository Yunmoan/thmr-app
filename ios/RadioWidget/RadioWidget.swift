import SwiftUI
import UIKit
import WidgetKit

private struct RadioEntry: TimelineEntry {
  let date: Date
  let radio: RadioSnapshot
  var playing: Bool { radio.playing && date < radio.liveUntil }
  var action: URL { URL(string: playing ? "thmr-widget://pause" : "thmr-widget://play")! }
}

private struct Provider: TimelineProvider {
  func placeholder(in context: Context) -> RadioEntry {
    RadioEntry(date: Date(), radio: RadioSnapshot(station: "THMR", title: "电台直播", artist: "正在收听"))
  }

  func getSnapshot(in context: Context, completion: @escaping (RadioEntry) -> Void) {
    completion(RadioEntry(date: Date(), radio: .read()))
  }

  func getTimeline(in context: Context, completion: @escaping (Timeline<RadioEntry>) -> Void) {
    let now = Date()
    let radio = RadioSnapshot.read()
    var entries = [RadioEntry(date: now, radio: radio)]
    // 无需每秒唤醒扩展，预先安排状态切换。
    let dates = Set([radio.liveUntil, radio.sleepUntil].compactMap { $0 }.filter { $0 > now })
    for date in dates.sorted() {
      entries.append(RadioEntry(date: date, radio: radio))
    }
    completion(Timeline(entries: entries, policy: .never))
  }
}

private struct RadioView: View {
  let entry: RadioEntry
  @Environment(\.widgetFamily) private var family
  private var radio: RadioSnapshot { entry.radio }
  private var station: String { radio.station.isEmpty ? "THMR" : radio.station }
  private var title: String { radio.title.isEmpty ? "打开 THMR 收听" : radio.title }
  private var icon: String { entry.playing ? "pause.fill" : "play.fill" }
  private var status: String {
    if entry.playing { return "正在收听" }
    return radio.title.isEmpty ? "电台直播" : "最近曲目"
  }

  private var backdrop: some View {
    LinearGradient(colors: [Color(red: 0.53, green: 0.12, blue: 0.24),
                            Color(red: 0.15, green: 0.08, blue: 0.18)],
                   startPoint: .topLeading, endPoint: .bottomTrailing)
  }

  @ViewBuilder private var artwork: some View {
    if let bytes = radio.cover, let image = UIImage(data: bytes) {
      Image(uiImage: image).resizable().scaledToFill()
    } else {
      ZStack {
        Color.white.opacity(0.13)
        Image(systemName: "waveform").font(.title2)
      }
    }
  }

  private var details: some View {
    VStack(alignment: .leading, spacing: 3) {
      Text(title).font(.headline)
      if !radio.artist.isEmpty {
        Text(radio.artist).font(.caption).opacity(0.85)
      }
    }.lineLimit(1)
  }

  @ViewBuilder private var indicator: some View {
    if let deadline = radio.sleepUntil, deadline > entry.date {
      HStack(spacing: 3) {
        Image(systemName: "moon.fill")
        Text(deadline, style: .time).monospacedDigit()
      }.accessibilityLabel("定时关闭 \(deadline, style: .time)")
    } else {
      Text(status)
    }
  }

  private var home: some View {
    let wide = family == .systemMedium
    return HStack(spacing: 14) {
      if wide {
        artwork.frame(width: 100, height: 100)
          .clipShape(RoundedRectangle(cornerRadius: 16)).accessibilityHidden(true)
      }
      VStack(alignment: .leading, spacing: 6) {
        HStack(spacing: 4) {
          Image(systemName: "antenna.radiowaves.left.and.right")
          Text(station).fontWeight(.semibold)
        }.font(.caption).lineLimit(1)
        Spacer(minLength: 0)
        if !wide {
          artwork.frame(width: 36, height: 36)
            .clipShape(RoundedRectangle(cornerRadius: 8)).accessibilityHidden(true)
        }
        details
        Spacer(minLength: 0)
        HStack(spacing: 6) {
          indicator.font(.caption2).lineLimit(1).minimumScaleFactor(0.75)
          Spacer(minLength: 0)
          if wide {
            Link(destination: URL(string: "thmr-widget://collections")!) {
              Image(systemName: "heart").frame(width: 32, height: 32)
            }.accessibilityLabel("打开收藏")
            Link(destination: entry.action) { playIcon }
          } else {
            playIcon
          }
        }
      }
    }
    .foregroundColor(.white)
    .widgetURL(wide ? URL(string: "thmr-widget://listen") : entry.action)
  }

  private var playIcon: some View {
    Image(systemName: icon).font(.footnote.bold())
      .frame(width: 30, height: 30).background(.white.opacity(0.2), in: Circle())
      .accessibilityLabel(entry.playing ? "打开并暂停" : "打开并播放")
  }

  @ViewBuilder private var content: some View {
    if #available(iOSApplicationExtension 16.0, *), family == .accessoryRectangular {
      VStack(alignment: .leading, spacing: 2) {
        HStack {
          Image(systemName: icon)
          Text(station)
          Spacer()
          indicator
        }.font(.caption2).lineLimit(1)
        details
      }.widgetURL(entry.action)
    } else {
      home
    }
  }

  var body: some View {
    if #available(iOSApplicationExtension 17.0, *) {
      content.containerBackground(for: .widget) { backdrop }
    } else if #available(iOSApplicationExtension 16.0, *), family == .accessoryRectangular {
      content
    } else {
      content.padding(12).background(backdrop)
    }
  }
}

@main
struct RadioWidget: Widget {
  private var families: [WidgetFamily] {
    if #available(iOSApplicationExtension 16.0, *) {
      return [.systemSmall, .systemMedium, .accessoryRectangular]
    }
    return [.systemSmall, .systemMedium]
  }

  var body: some WidgetConfiguration {
    StaticConfiguration(kind: RadioSnapshot.kind, provider: Provider()) { entry in
      RadioView(entry: entry)
    }
    .configurationDisplayName("THMR 电台")
    .description("查看曲目和定时关闭时间，轻点打开应用播放或暂停。")
    .supportedFamilies(families)
  }
}
