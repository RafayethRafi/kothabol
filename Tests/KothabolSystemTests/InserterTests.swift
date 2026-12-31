import AppKit
import Testing

@testable import KothabolSystem

/// On a clipboard of their own: nothing here touches the user's, presses a key or needs a window.
@MainActor @Suite(.serialized) struct InserterTests {
  private let clipboard = NSPasteboard.withUniqueName()
  private let picture = Data([1, 2, 3])

  private func fill() {
    clipboard.clearContents()
    let first = NSPasteboardItem(), second = NSPasteboardItem()
    first.setString("mine", forType: .string)
    first.setData(picture, forType: .png)
    second.setString("file:///tmp/a", forType: .fileURL)
    clipboard.writeObjects([first, second])
  }

  private var isRestored: Bool {
    let items = clipboard.pasteboardItems ?? []
    return items.count == 2 && items[0].string(forType: .string) == "mine" && items[0].data(forType: .png) == picture && items[1].string(forType: .fileURL) == "file:///tmp/a"
  }

  @Test func theAppReadsTheTextAndTheClipboardComesBack() async {
    fill()
    var read: String?
    let inserter = Inserter(clipboard: clipboard) { [clipboard] in
      #expect(clipboard.types?.contains(.init("org.nspasteboard.TransientType")) == true)
      read = clipboard.string(forType: .string)
    }
    #expect(await inserter.insert("আমি বলি", direct: { false }) == .pasted)
    await inserter.settled()
    #expect(read == "আমি বলি" && isRestored)
  }

  @Test func nobodyReads() async {
    fill()
    let inserter = Inserter(clipboard: clipboard) {}
    #expect(await inserter.insert("text", patience: .milliseconds(50), direct: { false }) == .refused)
    #expect(isRestored)
    #expect(await inserter.insert("text", patience: .milliseconds(50), direct: { true }) == .typedDirectly)
    #expect(isRestored)
  }

  @Test func whatIsCopiedMeanwhileStays() async {
    fill()
    let inserter = Inserter(clipboard: clipboard) { [clipboard] in _ = clipboard.string(forType: .string) }
    #expect(await inserter.insert("text", direct: { false }) == .pasted)
    clipboard.clearContents()
    clipboard.setString("new", forType: .string)
    await inserter.settled()
    #expect(clipboard.string(forType: .string) == "new")
  }

  @Test func twoQuickOnesDoNotMixUp() async {
    fill()
    var read: [String?] = []
    let inserter = Inserter(clipboard: clipboard) { [clipboard] in read.append(clipboard.string(forType: .string)) }
    _ = await inserter.insert("one", direct: { false })
    _ = await inserter.insert("two", direct: { false })
    await inserter.settled()
    #expect(read == ["one", "two"] && isRestored)
  }

  @Test func manySentencesInARow() async {
    fill()
    var read: [String?] = []
    let inserter = Inserter(clipboard: clipboard) { [clipboard] in read.append(clipboard.string(forType: .string)) }
    for number in 0..<6 {
      #expect(await inserter.insert("\(number)", whileHolding: true, direct: { false }) == .pasted)
      // sometimes before the clipboard is given back, sometimes after
      try? await Task.sleep(for: .milliseconds(number * 180))
    }
    await inserter.settled()
    #expect(read == ["0", "1", "2", "3", "4", "5"] && isRestored)
  }

  @Test func whatIsCopiedBetweenTwoSentencesStays() async {
    fill()
    let inserter = Inserter(clipboard: clipboard) { [clipboard] in _ = clipboard.string(forType: .string) }
    _ = await inserter.insert("one", direct: { false })
    clipboard.clearContents()
    clipboard.setString("new", forType: .string)
    _ = await inserter.insert("two", direct: { false })
    await inserter.settled()
    #expect(clipboard.string(forType: .string) == "new")
  }

  @Test func anEmptyClipboardIsEmptyAgain() async {
    clipboard.clearContents()
    let inserter = Inserter(clipboard: clipboard) { [clipboard] in _ = clipboard.string(forType: .string) }
    _ = await inserter.insert("text", direct: { false })
    await inserter.settled()
    #expect(clipboard.string(forType: .string) == nil)
  }
}
