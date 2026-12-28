import SwiftUI
import TaktCore
import UIKit

enum BoardRegion: Hashable {
  case card(String)
  case column(String)
}

// A page-style TabView gives each page its own hosting controller, so a
// preference from its cell is not guaranteed to reach the outer board.
// Resolve frames at touch time, including scrolling and page transitions.
private final class BoardFrames: ObservableObject {
  final class WeakAnchor {
    weak var view: UIView?
    init(_ view: UIView) { self.view = view }
  }
  var anchors: [BoardRegion: WeakAnchor] = [:]
  subscript(_ key: BoardRegion) -> CGRect? {
    guard let view = anchors[key]?.view, let window = view.window else { return nil }
    return view.convert(view.bounds, to: window)
  }
}

private struct RegionAnchor: UIViewRepresentable {
  @EnvironmentObject var frames: BoardFrames
  let key: BoardRegion
  func makeUIView(context: Context) -> UIView {
    let view = UIView()
    view.isUserInteractionEnabled = false
    return view
  }
  func updateUIView(_ uiView: UIView, context: Context) {
    if frames.anchors[key]?.view !== uiView {
      frames.anchors = frames.anchors.filter { $0.value.view != nil }
      frames.anchors[key] = BoardFrames.WeakAnchor(uiView)
    }
  }
}

extension View {
  func boardFrame(_ key: BoardRegion) -> some View {
    background(RegionAnchor(key: key))
  }
}

// Keep the recognizer attached to the board host across page changes. SwiftUI
// buttons start tracking immediately, so let their tap recognizer coexist until
// the hold wins. Movement before the timer expires remains a normal scroll.
private final class BoardHold: UIGestureRecognizer {
  var changed: ((UIGestureRecognizer.State, CGPoint) -> Void)?
  private var timer: Timer?
  private var start = CGPoint.zero
  private var current = CGPoint.zero

  override func canBePrevented(by other: UIGestureRecognizer) -> Bool {
    other is UIPanGestureRecognizer && state == .possible
  }

  override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
    guard numberOfTouches <= 1, let touch = touches.first, timer == nil else {
      stop()
      return
    }
    start = touch.location(in: view)
    current = start
    let hold = Timer(timeInterval: 0.34, repeats: false) { [weak self] _ in
      MainActor.assumeIsolated {
        guard let self, self.state == .possible else { return }
        self.state = .began
        self.changed?(.began, self.start)
      }
    }
    timer = hold
    RunLoop.main.add(hold, forMode: .common)
  }

  override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
    guard let touch = touches.first else { return }
    current = touch.location(in: view)
    if state == .possible {
      if hypot(current.x - start.x, current.y - start.y) > 12 { stop() }
    } else if state == .began || state == .changed {
      state = .changed
      changed?(.changed, current)
    }
  }

  override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
    guard state == .began || state == .changed else {
      stop()
      return
    }
    changed?(.ended, touches.first?.location(in: view) ?? current)
    state = .ended
  }

  override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { stop() }

  private func stop() {
    timer?.invalidate()
    timer = nil
    if state == .possible {
      state = .failed
    } else if state == .began || state == .changed {
      changed?(.cancelled, current)
      state = .cancelled
    }
  }

  override func reset() {
    timer?.invalidate()
    timer = nil
    super.reset()
  }
}

private struct DragSensor: UIViewRepresentable {
  let accepts: (CGPoint) -> Bool
  let change: (UIGestureRecognizer.State, CGPoint) -> Void

  final class Anchor: UIView, UIGestureRecognizerDelegate {
    var accepts: ((CGPoint) -> Bool)?
    let press = BoardHold(target: nil, action: nil)

    override func willMove(toWindow target: UIWindow?) {
      if window !== target {
        window?.removeGestureRecognizer(press)
        press.delegate = self
        target?.addGestureRecognizer(press)
      }
      super.willMove(toWindow: target)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch)
      -> Bool
    {
      guard let window, window.isKeyWindow, !isHidden, alpha > 0 else { return false }
      return accepts?(touch.location(in: window)) == true
    }
  }

  func makeUIView(context: Context) -> Anchor {
    let anchor = Anchor()
    anchor.isUserInteractionEnabled = false
    return anchor
  }
  func updateUIView(_ uiView: Anchor, context: Context) {
    uiView.accepts = accepts
    uiView.press.changed = change
  }
  static func dismantleUIView(_ uiView: Anchor, coordinator: ()) {
    uiView.accepts = nil
    uiView.press.changed = nil
    uiView.window?.removeGestureRecognizer(uiView.press)
  }
}

struct BoardDragSurface: ViewModifier {
  @ObservedObject var board: BoardStore
  @Binding var selected: String?
  let enabled: Bool
  @StateObject private var frames = BoardFrames()
  @State private var held: TaskRecord?
  @State private var pointer = CGPoint.zero
  @State private var advance: Task<Void, Never>?
  @State private var direction = 0

  func body(content: Content) -> some View {
    content
      .environmentObject(frames)
      .overlay {
        GeometryReader { proxy in
          let area = proxy.frame(in: .global)
          if enabled {
            DragSensor(accepts: { hit($0, area) != nil }) { state, point in
              handle(state, point, area)
            }
            .frame(width: area.width, height: area.height)
          }
          if let held {
            Text(held.title).lineLimit(2).font(.subheadline.weight(.semibold))
              .foregroundColor(TaktStyle.ink).padding(10)
              .frame(width: min(226, max(120, area.width - 22)), alignment: .leading)
              .background(TaktStyle.surface, in: RoundedRectangle(cornerRadius: 8))
              .overlay(RoundedRectangle(cornerRadius: 8).stroke(TaktStyle.teal, lineWidth: 2))
              .shadow(radius: 5, y: 3)
              .position(
                x: min(area.width - 118, max(118, pointer.x - area.minX)),
                y: max(42, pointer.y - area.minY - 38)
              )
              .accessibilityHidden(true)
          }
        }.allowsHitTesting(false)
      }
      .onDisappear { end() }
      .onChange(of: enabled) { if !$0 { end() } }
  }

  private func column(_ point: CGPoint, _ area: CGRect) -> String? {
    if area.width < 600 {
      return board.statuses.first(where: { $0.id == selected })?.id ?? board.statuses.first?.id
    }
    return board.statuses.first { status in
      guard let bounds = frames[.column(status.id)] else { return false }
      return bounds.minX <= point.x && bounds.maxX >= point.x
    }?.id
  }

  private func hit(_ point: CGPoint, _ area: CGRect) -> TaskRecord? {
    guard area.contains(point), !board.moving, let key = column(point, area) else { return nil }
    return board.tasks[key]?.first { frames[.card($0.id)]?.contains(point) == true }
  }

  private func handle(_ state: UIGestureRecognizer.State, _ point: CGPoint, _ area: CGRect) {
    #if DEBUG && targetEnvironment(simulator)
      if state != .changed { NSLog("TaktBoardGesture phase=%ld", state.rawValue) }
    #endif
    switch state {
    case .began:
      guard let task = hit(point, area) else { return }
      held = task
      pointer = point
      UIImpactFeedbackGenerator(style: .light).impactOccurred()
    case .changed:
      guard held != nil else { return }
      pointer = point
      let step = point.x > area.maxX - 40 ? 1 : (point.x < area.minX + 40 ? -1 : 0)
      schedule(step: area.contains(point) ? step : 0, area: area)
    case .ended:
      defer { end() }
      guard let task = held, area.contains(point), let target = column(point, area) else { return }
      let peers = (board.tasks[target] ?? []).filter { $0.id != task.id }
      let visible = peers.enumerated().compactMap { offset, peer -> (Int, CGFloat)? in
        guard let frame = frames[.card(peer.id)] else { return nil }
        return (offset, frame.midY)
      }
      let slot = visible.first(where: { point.y < $0.1 })?.0 ?? visible.last.map { $0.0 + 1 } ?? 0
      Task {
        await board.move(task, column: target, slot: slot) {
          withAnimation { selected = task.statusId }
        }
      }
    default:
      end()
    }
  }

  private func schedule(step: Int, area: CGRect) {
    guard step != direction else { return }
    advance?.cancel()
    direction = step
    guard step != 0 else { return }
    advance = Task { @MainActor in
      var interval: UInt64 = 280_000_000
      while !Task.isCancelled {
        do { try await Task.sleep(nanoseconds: interval) } catch { return }
        guard held != nil, let current = column(pointer, area) ?? selected,
          let index = board.statuses.firstIndex(where: { $0.id == current }),
          board.statuses.indices.contains(index + step)
        else { return }
        withAnimation(.easeInOut(duration: 0.19)) { selected = board.statuses[index + step].id }
        interval = 960_000_000
      }
    }
  }

  private func end() {
    advance?.cancel()
    advance = nil
    direction = 0
    held = nil
  }
}
