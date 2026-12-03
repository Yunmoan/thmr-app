import Cocoa
import XCTest

final class RunnerTests: XCTestCase {
  @MainActor
  func testCustomTitleBarKeepsNativeWindowActions() throws {
    let window = try XCTUnwrap(NSApplication.shared.windows.first { $0.canBecomeMain })
    XCTAssertTrue(window.styleMask.isSuperset(of: [
      .titled, .closable, .miniaturizable, .resizable, .fullSizeContentView,
    ]))
    XCTAssertEqual(window.titleVisibility, .hidden)
    XCTAssertTrue(window.titlebarAppearsTransparent)
    XCTAssertTrue(window.hasShadow)
    let buttons: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
    for button in buttons {
      XCTAssertEqual(window.standardWindowButton(button)?.isHidden, true)
    }

    let content = try XCTUnwrap(window.contentView)
    let frameView = try XCTUnwrap(content.superview)
    let titleY = content.isFlipped ? content.bounds.minY + 19 : content.bounds.maxY - 19
    for x in [120, content.bounds.maxX - 22] {
      let point = content.convert(NSPoint(x: x, y: titleY), to: frameView.superview)
      let hit = try XCTUnwrap(frameView.hitTest(point))
      XCTAssertTrue(hit === content || hit.isDescendant(of: content))
    }

    let originalDelegate = window.delegate
    let close = CloseObserver()
    defer { window.delegate = originalDelegate }
    window.delegate = close
    window.performClose(nil)
    XCTAssertEqual(close.requests, 1)
  }
}

@MainActor
private final class CloseObserver: NSObject, NSWindowDelegate {
  var requests = 0

  func windowShouldClose(_ sender: NSWindow) -> Bool {
    requests += 1
    return false
  }
}
