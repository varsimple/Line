import SwiftUI

// A plain button owns short taps; a separate long-press gesture owns movement.
// This avoids UIButton's primary-action menu consuming the long press.
struct TrackMenuButton: UIViewRepresentable {
    var menu: UIMenu
    var dragID: UUID?
    var onReorder: ((UUID, CGFloat, UIGestureRecognizer.State) -> Void)?
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> MenuHandleView {
        let container = MenuHandleView()
        let button = UIButton(type: .system)
        button.setImage(UIImage(systemName: "ellipsis"), for: .normal)
        button.tintColor = UIColor.secondaryLabel
        button.menu = menu; button.showsMenuAsPrimaryAction = true
        button.preferredMenuElementOrder = .fixed
        // The container receives touches, so UIKit cannot open the menu on touch-down.
        // A completed short tap asks the button to present its original native menu.
        button.isUserInteractionEnabled = false
        button.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(button)
        NSLayoutConstraint.activate([button.leadingAnchor.constraint(equalTo: container.leadingAnchor), button.trailingAnchor.constraint(equalTo: container.trailingAnchor), button.topAnchor.constraint(equalTo: container.topAnchor), button.bottomAnchor.constraint(equalTo: container.bottomAnchor)])
        context.coordinator.menuButton = button
        let hold = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.hold(_:)))
        hold.minimumPressDuration = 0.3; hold.allowableMovement = 12; hold.cancelsTouchesInView = true
        container.addGestureRecognizer(hold); context.coordinator.holdGesture = hold
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tap))
        tap.require(toFail: hold); container.addGestureRecognizer(tap)
        container.isAccessibilityElement = true; container.accessibilityLabel = "Меню трека"; container.accessibilityTraits = .button
        container.activate = { [weak coordinator = context.coordinator] in coordinator?.tap() }
        return container
    }
    func updateUIView(_ container: MenuHandleView, context: Context) {
        context.coordinator.parent = self; context.coordinator.menuButton?.menu = menu
        context.coordinator.holdGesture?.isEnabled = dragID != nil
        container.accessibilityHint = dragID == nil ? nil : "Удерживай и перетащи вверх или вниз"
    }
    final class Coordinator: NSObject {
        var parent: TrackMenuButton
        weak var menuButton: UIButton?
        weak var holdGesture: UILongPressGestureRecognizer?
        init(_ parent: TrackMenuButton) { self.parent = parent }
        @objc func tap() {
            if #available(iOS 17.4, *) { menuButton?.performPrimaryAction() }
        }
        @objc func hold(_ gesture: UILongPressGestureRecognizer) {
            guard let id = parent.dragID else { return }
            if gesture.state == .began { menuButton?.contextMenuInteraction?.dismissMenu(); UIImpactFeedbackGenerator(style: .light).impactOccurred() }
            parent.onReorder?(id, gesture.location(in: nil).y, gesture.state)
        }
    }
}
final class MenuHandleView: UIView {
    var activate: (() -> Void)?
    override func accessibilityActivate() -> Bool { activate?(); return true }
}
private struct FavoriteFrames: PreferenceKey {
    static var defaultValue: [UUID: CGRect] = [:]
    static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) { value.merge(nextValue(), uniquingKeysWith: { _, latest in latest }) }
}
struct FavoriteTrackList: View {
    @EnvironmentObject var store: MusicStore
    let tracks: [Track]
    @State private var dragging: UUID?
    @State private var frames: [UUID: CGRect] = [:]
    @State private var lastMove = Date.distantPast
    var body: some View {
        LazyVStack(spacing: 16) {
            ForEach(tracks) { track in
                TrackRow(track: track, context: tracks, reorder: true, onReorder: reorder)
                    .padding(.vertical, 2)
                    .background(dragging == track.id ? accent.opacity(0.10) : .clear, in: RoundedRectangle(cornerRadius: 12))
                    .scaleEffect(dragging == track.id ? 1.015 : 1)
                    .zIndex(dragging == track.id ? 1 : 0)
                    .background(GeometryReader { proxy in Color.clear.preference(key: FavoriteFrames.self, value: [track.id: proxy.frame(in: .global)]) })
                    .accessibilityAction(named: "Выше") { move(track.id, direction: -1) }
                    .accessibilityAction(named: "Ниже") { move(track.id, direction: 1) }
            }
        }.onPreferenceChange(FavoriteFrames.self) { frames = $0 }
            .animation(.easeInOut(duration: 0.16), value: tracks.map(\.id))
    }
    private func move(_ id: UUID, direction: Int) {
        guard let index = tracks.firstIndex(where: { $0.id == id }), tracks.indices.contains(index + direction) else { return }
        store.moveFavorite(id, to: tracks[index + direction].id)
    }
    private func reorder(_ id: UUID, y: CGFloat, state: UIGestureRecognizer.State) {
        switch state {
        case .began: dragging = id; lastMove = .distantPast
        case .changed:
            guard dragging == id, Date().timeIntervalSince(lastMove) > 0.16 else { return }
            guard let target = frames.min(by: { abs($0.value.midY - y) < abs($1.value.midY - y) })?.key, target != id else { return }
            lastMove = Date(); store.moveFavorite(id, to: target)
            UISelectionFeedbackGenerator().selectionChanged()
        case .ended, .cancelled, .failed: dragging = nil
        default: break
        }
    }
}
