import SwiftUI

/// The look in one place. The motif is the running stitch of kantha, the quilts of Bengal: short marks in a row, which
/// a voice lifts.
enum Theme {
  /// Marigold: warm on dark and on light.
  static let marigold = Color(red: 0.96, green: 0.66, blue: 0.20)
  /// Its darker shade, for text and small marks on light backgrounds.
  static let turmeric = Color(red: 0.72, green: 0.42, blue: 0.04)
  static let alta = Color(red: 0.86, green: 0.25, blue: 0.22)

  static let small: CGFloat = 4, medium: CGFloat = 8, large: CGFloat = 16, huge: CGFloat = 24
  static let quick = Animation.easeOut(duration: 0.16)
}

/// The stitches. `level`: from 0 to 1.
struct Stitches: View {
  var level: Double
  var isWorking = false
  var color = Theme.marigold
  var count = 7

  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    // the clock runs only while the stitches are on the screen and something moves
    TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { time in
      Canvas { context, size in
        let now = time.date.timeIntervalSinceReferenceDate, step = size.width / Double(count)
        for index in 0..<count {
          let height = height(index, now)
          let box = CGRect(x: -1.25, y: -size.height * height / 2, width: 2.5, height: size.height * height)
          var stitch = context
          stitch.translateBy(x: step * (Double(index) + 0.5), y: size.height / 2)
          stitch.rotate(by: .degrees(12))
          stitch.fill(Path(roundedRect: box, cornerRadius: 1.25), with: .color(color.opacity(isWorking && height < 0.4 ? 0.55 : 1)))
        }
      }
    }
    .accessibilityHidden(true)
  }

  /// A part of the whole height.
  private func height(_ index: Int, _ now: Double) -> Double {
    if isWorking {
      // a needle that goes along the row
      let place: Double = reduceMotion ? 0 : (now * 9).truncatingRemainder(dividingBy: Double(count + 2))
      return abs(place - Double(index)) < 1 ? 0.45 : 0.2
    }
    let center = Double(count - 1) / 2
    let middle: Double = 1 - abs(Double(index) - center) / Double(count)
    let sway: Double = reduceMotion ? 1 : 0.72 + 0.28 * sin(now * 11 + Double(index) * 1.9)
    return max(0.2, min(1, level * middle * sway * 1.15))
  }
}
