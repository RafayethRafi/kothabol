import AppKit
import KothabolCore
import SwiftUI

/// What the pill shows. Without a state there is no pill at all.
@MainActor @Observable final class PillModel {
  enum State: Equatable {
    case listening, working
    /// The language that is on now, for a moment.
    case language
    case problem(Problem)
  }

  struct Problem: Equatable {
    var title: String
    /// A text that could not be put in, still to be had.
    var text: String?
    var button: Button?
    /// The text may be there after all.
    var isUncertain = false

    enum Button: Equatable { case accessibility, microphone, models, insertHere, restart }
  }

  var state: State?
  var level = 0.0
  var language = "en"
  var words = ""
}

struct PillView: View {
  var model: PillModel
  var copy: () -> Void
  var press: (PillModel.Problem.Button) -> Void
  var close: () -> Void

  var body: some View {
    Group {
      switch model.state {
      case .listening, .working:
        VStack(spacing: Theme.small) {
          if !model.words.isEmpty {
            // the end of what was said, on one line
            Text(model.words).font(.system(size: 12)).foregroundStyle(.white.opacity(0.85)).lineLimit(1).truncationMode(.head).frame(maxWidth: 320)
          }
          HStack(spacing: 6) {
            letter
            Stitches(level: model.level, isWorking: model.state == .working).frame(width: 36, height: 14)
          }
        }
        .padding(.horizontal, 10).padding(.vertical, 5)
        .accessibilityElement().accessibilityLabel(model.state == .working ? "Writing" : "Listening, \(Language.name(model.language))")
      case .language:
        Text(Language.name(model.language)).font(.system(size: 12, weight: .medium)).foregroundStyle(.white).padding(.horizontal, 12).padding(.vertical, 5)
      case .problem(let problem): show(problem)
      case nil: EmptyView()
      }
    }
    .background { RoundedRectangle(cornerRadius: 13, style: .continuous).fill(Color(white: 0.09).opacity(0.94)) }
    .overlay { RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(.white.opacity(0.14), lineWidth: 0.5) }
    .fixedSize()
    .padding(12)  // room for the shadow
    .environment(\.colorScheme, .dark)
  }

  private var letter: some View {
    Text(Language.letter(model.language)).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.7)).frame(minWidth: 11)
  }

  private func show(_ problem: PillModel.Problem) -> some View {
    HStack(spacing: Theme.medium) {
      VStack(alignment: .leading, spacing: 2) {
        Text(problem.title).font(.system(size: 12, weight: .medium)).foregroundStyle(.white).lineLimit(2)
        if let text = problem.text { Text(text).font(.system(size: 11)).foregroundStyle(.white.opacity(0.65)).lineLimit(1) }
      }
      // a fixed width where it breaks: the pill takes its size from the text, and must know the lines
      .frame(width: problem.title.count > 44 ? 260 : nil, alignment: .leading)
      .frame(maxWidth: 260, alignment: .leading)
      .fixedSize(horizontal: false, vertical: true)
      if problem.text != nil { Button("Copy", action: copy) }
      switch problem.button {
      case .accessibility: Button("Allow…") { press(.accessibility) }
      case .microphone: Button("Open Settings") { press(.microphone) }
      case .models: Button("Download…") { press(.models) }
      case .insertHere: Button("Insert here") { press(.insertHere) }
      case .restart: Button("Restart") { press(.restart) }
      case nil: EmptyView()
      }
      Button(action: close) { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }.buttonStyle(.plain).foregroundStyle(.white.opacity(0.6)).accessibilityLabel("Close")
    }
    .controlSize(.small)
    .padding(.horizontal, 12).padding(.vertical, 8)
  }
}

/// The window of the pill: above everything, on every desktop, never with the keyboard.
@MainActor final class PillWindow {
  let model = PillModel()
  var copy: () -> Void = {}
  var press: (PillModel.Problem.Button) -> Void = { _ in }

  private var panel: NSPanel?
  private var hiding: Task<Void, Never>?

  func show(_ state: PillModel.State, for time: Duration? = nil) {
    hiding?.cancel()
    model.state = state
    let panel = panel ?? make()
    self.panel = panel
    // clicks go through it, except where there is something to press
    if case .problem = state { panel.ignoresMouseEvents = false } else { panel.ignoresMouseEvents = true }
    place(panel)
    panel.orderFrontRegardless()
    if let time {
      hiding = Task { [weak self] in
        try? await Task.sleep(for: time)
        if !Task.isCancelled { self?.hide() }
      }
    }
  }

  func hide() {
    hiding?.cancel()
    model.state = nil
    model.words = ""
    model.level = 0
    panel?.orderOut(nil)
  }

  /// Follows the size of its content; call it when words come.
  func layout() { if let panel, model.state != nil { place(panel) } }

  private func place(_ panel: NSPanel) {
    guard let view = panel.contentView else { return }
    view.layoutSubtreeIfNeeded()
    let size = view.fittingSize, mouse = NSEvent.mouseLocation
    guard let area = (NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main)?.visibleFrame else { return }
    panel.setFrame(NSRect(x: (area.midX - size.width / 2).rounded(), y: area.minY + 4, width: size.width, height: size.height), display: true)
  }

  private func make() -> NSPanel {
    let panel = Panel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
    panel.level = .statusBar
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    (panel.isOpaque, panel.hasShadow, panel.hidesOnDeactivate, panel.isReleasedWhenClosed) = (false, false, false, false)
    panel.backgroundColor = .clear
    panel.contentView = NSHostingView(rootView: PillView(model: model, copy: { [weak self] in self?.copy() }, press: { [weak self] in self?.press($0) }, close: { [weak self] in self?.hide() }))
    return panel
  }

  private final class Panel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
  }
}
