import AppKit
import SwiftUI

extension View {
    /// 마우스를 올리면 설명 말풍선을 띄운다. 상세 창에서 SwiftUI `.help` 툴팁이 뜨지 않아 AppKit 으로 직접 만든다.
    func hoverTip(_ text: String) -> some View {
        overlay(HoverTipArea(text: text)).accessibilityHint(Text(verbatim: text))
    }
}

private struct HoverTipArea: NSViewRepresentable {
    var text: String
    func makeNSView(context: Context) -> HoverTipView { HoverTipView() }
    func updateNSView(_ view: HoverTipView, context: Context) { view.text = text }
    static func dismantleNSView(_ view: HoverTipView, coordinator: ()) { view.hide() }
}

final class HoverTipView: NSView {
    var text = "" { didSet { if text != oldValue, HoverTipPanel.shared.owner === self { show() } } }
    private var pending: DispatchWorkItem?

    /// 클릭·우클릭 메뉴·스크롤은 아래 뷰로 보낸다. 추적 영역은 hitTest 와 무관하게 동작한다.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// `updateTrackingAreas()` 는 SwiftUI 안에서 불리지 않는 경우가 있다 → 만들 때 한 번 단다. `.inVisibleRect` 라 크기는 저절로 따라간다.
    override init(frame: NSRect) {
        super.init(frame: frame)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self))
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func mouseEntered(with event: NSEvent) { schedule() }
    /// 스크롤·창 이동으로 enter 를 놓쳐도 안에서 움직이면 뜬다
    override func mouseMoved(with event: NSEvent) { schedule() }

    private func schedule() {
        guard pending == nil, HoverTipPanel.shared.owner !== self else { return }
        let work = DispatchWorkItem { [weak self] in
            self?.pending = nil
            self?.show()
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
    }

    /// 커서가 아직 이 뷰의 보이는 영역 위에 있는지
    fileprivate var containsMouse: Bool {
        guard let window, window.isVisible else { return false }
        // macOS 14+ 는 clipsToBounds 가 꺼져 있어 visibleRect 가 bounds 보다 클 수 있다
        return visibleRect.intersection(bounds).contains(convert(window.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil))
    }

    override func mouseExited(with event: NSEvent) { hide() }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil { hide() }
    }

    func hide() {
        pending?.cancel()
        pending = nil
        if HoverTipPanel.shared.owner === self { HoverTipPanel.shared.dismiss() }
    }

    private func show() {
        guard let window, containsMouse, !text.isEmpty else { return }
        HoverTipPanel.shared.present(text, for: self, anchor: window.convertToScreen(convert(bounds, to: nil)), screen: window.screen)
    }
}

/// 화면에 하나만 있는 말풍선 창. 포커스와 마우스 이벤트를 받지 않는다.
@MainActor
final class HoverTipPanel: NSPanel {
    static let shared = HoverTipPanel()
    private(set) weak var owner: HoverTipView?
    /// 떠 있는 동안만 도는 확인 — exit 이벤트가 안 와도 말풍선이 남지 않게
    private var watch: Timer?

    private init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        level = .popUpMenu
        isReleasedWhenClosed = false
        animationBehavior = .none
    }

    override var canBecomeKey: Bool { false }

    func present(_ text: String, for view: HoverTipView, anchor: NSRect, screen: NSScreen?) {
        owner = view
        appearance = view.effectiveAppearance
        let host = NSHostingView(rootView: Text(verbatim: text).font(.callout).multilineTextAlignment(.leading)
            .fixedSize().padding(.horizontal, 10).padding(.vertical, 6)
            .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color(nsColor: .separatorColor))))
        let size = host.fittingSize
        contentView = host
        var origin = NSPoint(x: anchor.midX - size.width / 2, y: anchor.minY - size.height - 4)
        if let v = screen?.visibleFrame {
            origin.x = min(max(origin.x, v.minX + 4), v.maxX - size.width - 4)
            if origin.y < v.minY { origin.y = anchor.maxY + 4 }
        }
        setFrame(NSRect(origin: origin, size: size), display: true)
        orderFrontRegardless()
        invalidateShadow()
        watch?.invalidate()
        watch = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { _ in
            MainActor.assumeIsolated {
                let panel = HoverTipPanel.shared
                if panel.owner?.containsMouse != true { panel.dismiss() }
            }
        }
    }

    func dismiss() {
        watch?.invalidate()
        watch = nil
        owner = nil
        orderOut(nil)
    }
}
