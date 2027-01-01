import AppKit
import Testing

@testable import Inkblot

@MainActor @Suite(.serialized)
struct SidebarLayoutTests {
  @Test(
    arguments: [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 38, 100, 108, 999, 1000, 9999, 12345, 123456],
    [98, 110, 142, 230])
  func labelAndCount(total: Int, width: Int) throws {
    _ = NSApplication.shared
    for icon in ["folder", "lock.fill", "lock.open", "number", "trash"] {
      let node = Sidebar.Node(.folder(UUID()), "아주 긴 폴더명과 이모지 🗂️ 프로젝트 보관함", icon)
      let view = SidebarCell(node, count: total)
      view.frame = NSRect(x: 0, y: 0, width: width, height: 28)
      view.needsLayout = true
      view.layoutSubtreeIfNeeded()
      let count = view.count
      let label = try #require(view.textField)
      let symbol = try #require(view.imageView)
      let digits = (String(total) as NSString).size(withAttributes: [.font: count.font!])
      #expect(count.stringValue == String(total))
      #expect(count.frame.width >= ceil(digits.width) + 8)
      #expect(count.frame.height >= ceil(digits.height))
      #expect(view.bounds.contains(count.frame))
      #expect(symbol.frame.midY == label.frame.midY && label.frame.midY == count.frame.midY)
      #expect(symbol.frame.maxX <= label.frame.minX && label.frame.maxX <= count.frame.minX)
    }
  }
}
