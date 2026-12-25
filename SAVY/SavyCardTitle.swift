import Combine
import SwiftUI
import UIKit

/// Display titles belong to the card's stable identity, never to its position or
/// original writing. The same entry uses the same identity on every page.
struct SavyCardTitle: Equatable {
    let id: String
    let original: String

    static func reminder(_ reminder: Reminder, title: String? = nil) -> Self {
        Self(id: "reminder:\(reminder.id.uuidString)", original: title ?? reminder.title)
    }

    static func home(_ card: HomeLeverageCard) -> Self {
        Self(id: "home:\(card.sectionID)", original: card.title)
    }

    static func source(_ item: LeverageItem, title: String? = nil) -> Self {
        Self(id: "source:\(item.id)", original: title ?? item.title)
    }

    static func connection(_ entry: ConnectionEntry) -> Self {
        Self(id: "connection:\(entry.id.uuidString)", original: entry.preview.title)
    }

    static func post(_ post: SocialPost) -> Self {
        Self(id: "post:\(post.id.uuidString)", original: SavedPost.legacy(post).preview.title)
    }

    static func story(_ story: Story) -> Self {
        Self(id: "story:\(story.id.uuidString)", original: story.trimmedTitle)
    }

    var fallback: String { original.isEmpty ? "Untitled" : original }
}

enum SavyCardTitleCuePosition: Equatable {
    case trailing
    case bottomTrailing
    case aboveTrailing
}

@MainActor
final class SavyCardTitleStore: ObservableObject {
    static let shared = SavyCardTitleStore()
    static let defaultsKey = "savy.cardTitles.v1"
    @Published private(set) var titles: [String: String]
    let changes = PassthroughSubject<Void, Never>()
    private let defaults: UserDefaults

    init(defaults: UserDefaults? = nil) {
        self.defaults = defaults ?? SavyCardPreferences.defaults
        titles = self.defaults.dictionary(forKey: Self.defaultsKey) as? [String: String] ?? [:]
    }

    func title(for card: SavyCardTitle, fallback: String? = nil) -> String {
        guard let title = titles[card.id], !title.isEmpty else { return fallback ?? card.fallback }
        return title
    }

    @discardableResult
    func rename(_ card: SavyCardTitle, to title: String) -> Bool {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        guard self.title(for: card) != title else { return true }
        var updated = titles
        updated[card.id] = title
        save(updated)
        recordChange(card)
        changes.send()
        return true
    }

    func restoreOriginal(_ card: SavyCardTitle) {
        // A durable empty value carries the reset across devices without losing its timestamp.
        var updated = titles
        updated[card.id] = ""
        save(updated)
        recordChange(card)
        changes.send()
    }

    private func recordChange(_ card: SavyCardTitle) {
        NotificationCenter.default.post(name: Notification.Name("EntryCardTitleDidChange"), object: nil,
                                        userInfo: ["id": card.id, "date": Date()])
    }

    func applySynced(_ values: [String: String]) { save(values) }

    private func save(_ values: [String: String]) {
        guard values != titles else { return }
        defaults.set(values, forKey: Self.defaultsKey)
        titles = values
    }
}

/// A separate document keeps older apps from treating unfamiliar title keys as
/// deleted card preferences. Each title merges independently in the existing sync engine.
@MainActor
final class CardTitlesSyncAdapter: SavySyncAdapter {
    let documentKey = "card-titles"
    let isReady = true
    private let store: SavyCardTitleStore

    init(store: SavyCardTitleStore) { self.store = store }
    var localChanges: AnyPublisher<Void, Never> { store.changes.eraseToAnyPublisher() }
    func snapshot() -> [String: SyncJSON] { store.titles.mapValues(SyncJSON.string) }

    func stamp(key: String, value: SyncJSON, context: SyncChangeContext) -> SyncStamp {
        switch context {
        case .firstRun:
            // Unlike automatic Home pins, every stored title is an explicit user edit.
            SyncStamp(modifiedAt: 1, uploads: true)
        case .change(let previous, let now):
            SyncStamp(modifiedAt: SyncChangeContext.stampAfter(previous, now: now), uploads: true)
        }
    }

    func apply(_ values: [String: SyncJSON]) {
        store.applySynced(values.compactMapValues(\.stringValue))
    }

    func applyAndConfirm(_ values: [String: SyncJSON]) -> Bool {
        guard values.values.allSatisfy({ $0.stringValue != nil }) else { return false }
        apply(values)
        return snapshot() == values
    }
}

/// Gives inline writing the space normally reserved for iPhone navigation.
@MainActor
final class SavyCardTitleEditingState: ObservableObject {
    static let shared = SavyCardTitleEditingState()
    @Published var isEditing = false
}

@MainActor
final class SavyCardTitleSession: ObservableObject {
    private static weak var active: SavyCardTitleSession?
    fileprivate let cardRegions = NSHashTable<UIView>.weakObjects()
    let titleRegions = NSHashTable<UIView>.weakObjects()
    @Published private(set) var card: SavyCardTitle?
    @Published private(set) var revealedCard: SavyCardTitle?
    @Published var draft = ""
    var onMoveUp: (() -> Void)?
    var onMoveDown: (() -> Void)?
    var onDelete: (() -> Void)?
    var isEditing: Bool { card != nil }
    var isPressRevealing: Bool { revealedCard != nil && card == nil }

    func revealEditOption(_ card: SavyCardTitle) {
        guard !isEditing else { return }
        if let previous = Self.active, previous !== self {
            previous.finish()
        }
        revealedCard = card
        Self.active = self
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    func dismissReveal() {
        revealedCard = nil
        if Self.active === self, !isEditing {
            Self.active = nil
        }
    }

    func begin(_ card: SavyCardTitle) {
        guard !isEditing else { return }
        if let previous = Self.active, previous !== self {
            previous.finish()
        }
        revealedCard = nil
        draft = SavyCardTitleStore.shared.title(for: card)
        self.card = card
        Self.active = self
        SavyCardTitleEditingState.shared.isEditing = true
    }

    func save() {
        guard let card, SavyCardTitleStore.shared.rename(card, to: draft) else { return }
        cancel()
    }

    func finish() {
        if isEditing {
            save()
            // An empty draft retains the saved title, but still finishes editing.
            cancel()
        } else if isPressRevealing {
            dismissReveal()
        }
    }

    func cancel() {
        card = nil
        revealedCard = nil
        if Self.active === self {
            Self.active = nil
            SavyCardTitleEditingState.shared.isEditing = false
        }
    }

    func restoreOriginal() {
        if let card { SavyCardTitleStore.shared.restoreOriginal(card) }
        cancel()
    }

    func containsTitlePoint(_ point: CGPoint, in window: UIWindow) -> Bool {
        titleRegions.allObjects.contains { region in
            region.window === window && region.convert(region.bounds, to: window).insetBy(dx: -6, dy: -6).contains(point)
        }
    }
}

enum SavyCardHoverZone: Equatable {
    case none
    case title
    case body
}

/// Shared visual styling matching Think Bigger's Momentum hover-to-edit surfaces and floating Edit pills.
enum SavyHoverEditStyle {
    static func cueBackground(isDark: Bool) -> Color {
        isDark ? SavyTheme.deepNavy : .white
    }

    static func cueForeground(isDark: Bool) -> Color {
        isDark ? SavyTheme.darkSand : SavyTheme.deepNavy
    }

    static func cueBorder(isDark: Bool) -> Color {
        isDark ? SavyTheme.darkSand.opacity(0.65) : SavyTheme.deepNavy.opacity(0.22)
    }

    static func hoverFill(isDark: Bool) -> Color {
        isDark ? SavyTheme.darkSand.opacity(0.12) : Color.black.opacity(0.08)
    }

    static func hoverStroke(isDark: Bool) -> Color {
        isDark ? SavyTheme.darkSand.opacity(0.45) : Color.black.opacity(0.32)
    }
}

/// Coordinates Momentum-matched hover delay (0.5s) and scroll suppression so scrolling
/// over entries never triggers edit affordances immediately.
@MainActor
final class SavyHoverDelayController<Target: Equatable> {
    static var defaultDelay: TimeInterval { 0.5 }
    static var scrollJitterCooldown: TimeInterval { 0.25 }
    static var scrollMovementThreshold: CGFloat { 2.0 }

    let delay: TimeInterval
    let emptyTarget: Target
    var onTargetChange: (Target) -> Void

    private(set) var reportedTarget: Target
    private var pendingTarget: Target?
    private var pendingWorkItem: DispatchWorkItem?
    private var lastScrollTime: TimeInterval = -10
    private var scrollPointerLocation: CGPoint?

    init(
        emptyTarget: Target,
        delay: TimeInterval = 0.5,
        onTargetChange: @escaping (Target) -> Void
    ) {
        self.emptyTarget = emptyTarget
        self.delay = max(0, delay)
        self.reportedTarget = emptyTarget
        self.onTargetChange = onTargetChange
    }

    func updatePointer(
        target: Target,
        location: CGPoint? = nil,
        now: TimeInterval = ProcessInfo.processInfo.systemUptime
    ) {
        if target == emptyTarget {
            cancelPending()
            setReported(emptyTarget)
            return
        }

        if let location,
           now - lastScrollTime < Self.scrollJitterCooldown,
           isStationarySinceScroll(location) {
            return
        }
        scrollPointerLocation = nil

        if target == reportedTarget {
            cancelPending()
            return
        }

        if reportedTarget != emptyTarget {
            setReported(emptyTarget)
        }

        if pendingTarget == target, pendingWorkItem != nil {
            return
        }

        cancelPending()
        if delay == 0 {
            setReported(target)
            return
        }

        pendingTarget = target
        let scheduledScrollTime = lastScrollTime
        let workItem = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pendingWorkItem = nil
            let nextTarget = self.pendingTarget ?? self.emptyTarget
            self.pendingTarget = nil
            guard self.lastScrollTime == scheduledScrollTime else {
                self.setReported(self.emptyTarget)
                return
            }
            self.setReported(nextTarget)
        }
        pendingWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: workItem)
    }

    func handleScroll(
        pointerLocation: CGPoint? = nil,
        now: TimeInterval = ProcessInfo.processInfo.systemUptime
    ) {
        lastScrollTime = now
        if let pointerLocation {
            scrollPointerLocation = pointerLocation
        }
        cancelPending()
        setReported(emptyTarget)
    }

    func reset() {
        scrollPointerLocation = nil
        cancelPending()
        setReported(emptyTarget)
    }

    private func isStationarySinceScroll(_ location: CGPoint) -> Bool {
        guard let scrollPointerLocation else { return false }
        return hypot(location.x - scrollPointerLocation.x, location.y - scrollPointerLocation.y) < Self.scrollMovementThreshold
    }

    private func cancelPending() {
        pendingWorkItem?.cancel()
        pendingWorkItem = nil
        pendingTarget = nil
    }

    private func setReported(_ target: Target) {
        guard target != reportedTarget else { return }
        reportedTarget = target
        onTargetChange(target)
    }
}

/// Observes the nearest enclosing UIScrollView's contentOffset so scrolling immediately
/// suppresses pending and active hover edit cues.
struct SavyScrollActivityObserver: UIViewRepresentable {
    let onScroll: () -> Void

    func makeUIView(context: Context) -> ObserverView {
        ObserverView(onScroll: onScroll)
    }

    func updateUIView(_ uiView: ObserverView, context: Context) {
        uiView.onScroll = onScroll
    }

    static func dismantleUIView(_ uiView: ObserverView, coordinator: ()) {
        uiView.stop()
    }

    final class ObserverView: UIView {
        var onScroll: () -> Void
        private var offsetObservation: NSKeyValueObservation?
        private var lastOffset: CGPoint?

        init(onScroll: @escaping () -> Void) {
            self.onScroll = onScroll
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            accessibilityElementsHidden = true
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { nil }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            stop()
            guard window != nil else { return }
            var ancestor = superview
            while let current = ancestor {
                if let scrollView = current as? UIScrollView {
                    lastOffset = scrollView.contentOffset
                    offsetObservation = scrollView.observe(\.contentOffset, options: [.new]) { [weak self] sv, _ in
                        Task { @MainActor [weak self, weak sv] in
                            guard let self, let sv else { return }
                            let offset = sv.contentOffset
                            if let previous = self.lastOffset,
                               abs(offset.x - previous.x) <= 0.5 && abs(offset.y - previous.y) <= 0.5 {
                                return
                            }
                            self.lastOffset = offset
                            self.onScroll()
                        }
                    }
                    break
                }
                ancestor = current.superview
            }
        }

        func stop() {
            offsetObservation?.invalidate()
            offsetObservation = nil
            lastOffset = nil
        }
    }
}

struct SavyHoverTrackingModifier: ViewModifier {
    var delay: TimeInterval = SavyHoverDelayController<Bool>.defaultDelay
    var isEnabled: Bool = true
    let onHoverChange: (Bool) -> Void

    @State private var controller: SavyHoverDelayController<Bool>?

    func body(content: Content) -> some View {
        content
            .background {
                if isEnabled {
                    SavyScrollActivityObserver {
                        controller?.handleScroll()
                    }
                }
            }
            .onHover { hovered in
                guard isEnabled else {
                    controller?.reset()
                    onHoverChange(false)
                    return
                }
                let activeController = controller ?? {
                    let created = SavyHoverDelayController(emptyTarget: false, delay: delay, onTargetChange: onHoverChange)
                    controller = created
                    return created
                }()
                activeController.onTargetChange = onHoverChange
                activeController.updatePointer(target: hovered)
            }
            .onDisappear {
                controller?.reset()
                onHoverChange(false)
            }
    }
}

struct SavyHoverEditPill: View {
    let title: String
    let accessibilityLabel: String
    let accessibilityID: String
    var expanded: Bool = false
    var action: (() -> Void)? = nil
    @Environment(\.colorScheme) private var colorScheme

    private var isDark: Bool { colorScheme == .dark }

    private var pillLabel: some View {
        Text(title)
            .font(.system(size: expanded ? 11 : 10.5, weight: .semibold))
            .foregroundStyle(SavyHoverEditStyle.cueForeground(isDark: isDark))
            .padding(.horizontal, expanded ? 9 : 6)
            .padding(.vertical, expanded ? 3 : 2)
            .background(
                SavyHoverEditStyle.cueBackground(isDark: isDark),
                in: RoundedRectangle(cornerRadius: expanded ? 999 : 4, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: expanded ? 999 : 4, style: .continuous)
                    .strokeBorder(SavyHoverEditStyle.cueBorder(isDark: isDark), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.28), radius: 4, y: 2)
    }

    var body: some View {
        if let action {
            Button(action: action) {
                pillLabel
            }
            .buttonStyle(.plain)
            .accessibilityLabel(accessibilityLabel)
            .accessibilityIdentifier(accessibilityID)
        } else {
            pillLabel
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

/// Momentum-style delayed hover highlight + floating Edit pill for entry wording/body areas in lists.
struct SavyHoverEditableBodyModifier: ViewModifier {
    var isEnabled: Bool = true
    var isExternallyHovered: Bool = false
    var usesExternalHover: Bool = false
    var pillAlignment: Alignment = .topTrailing
    var onEdit: (() -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEditingSavyCardTitle) private var isEditingTitle
    @State private var isLocallyHovered = false

    private var isDark: Bool { colorScheme == .dark }
    private var showHover: Bool {
        guard isEnabled, !isEditingTitle else { return false }
        return usesExternalHover ? isExternallyHovered : isLocallyHovered
    }

    func body(content: Content) -> some View {
        ZStack(alignment: pillAlignment) {
            content
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(showHover ? SavyHoverEditStyle.hoverFill(isDark: isDark) : .clear)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(showHover ? SavyHoverEditStyle.hoverStroke(isDark: isDark) : .clear, lineWidth: 1)
                )

            if showHover {
                SavyHoverEditPill(
                    title: "Edit",
                    accessibilityLabel: "Edit entry",
                    accessibilityID: "editEntryBodyCue",
                    action: onEdit
                )
                .padding(.top, pillAlignment == .topTrailing ? 4 : 0)
                .padding(.trailing, 4)
                .transition(.opacity)
            }
        }
        .padding(.horizontal, -6)
        .padding(.vertical, -4)
        .modifier(SavyHoverTrackingModifier(isEnabled: isEnabled && !usesExternalHover) { hovered in
            isLocallyHovered = hovered
        })
        .animation(.easeOut(duration: 0.12), value: showHover)
    }
}

private struct SavyCardTitleSessionKey: EnvironmentKey {
    static let defaultValue: SavyCardTitleSession? = nil
}
private struct SavyCardTitleEditingKey: EnvironmentKey {
    static let defaultValue = false
}
private struct SavyCardHoverKey: EnvironmentKey {
    static let defaultValue = false
}
private struct SavyCardBodyHoverKey: EnvironmentKey {
    static let defaultValue = false
}
private struct SavyCardExternallyHoverTrackedKey: EnvironmentKey {
    static let defaultValue = false
}
private struct SavyCardPressRevealKey: EnvironmentKey {
    static let defaultValue = false
}
private struct SavyCardClickToEditKey: EnvironmentKey {
    static let defaultValue = false
}
private struct SavyCardCuePositionKey: EnvironmentKey {
    static let defaultValue: SavyCardTitleCuePosition = .bottomTrailing
}
private struct SavyCardCompactEditorKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var savyCardTitleSession: SavyCardTitleSession? {
        get { self[SavyCardTitleSessionKey.self] }
        set { self[SavyCardTitleSessionKey.self] = newValue }
    }
    var isEditingSavyCardTitle: Bool {
        get { self[SavyCardTitleEditingKey.self] }
        set { self[SavyCardTitleEditingKey.self] = newValue }
    }
    var isHoveringSavyCard: Bool {
        get { self[SavyCardHoverKey.self] }
        set { self[SavyCardHoverKey.self] = newValue }
    }
    var isHoveringSavyCardBody: Bool {
        get { self[SavyCardBodyHoverKey.self] }
        set { self[SavyCardBodyHoverKey.self] = newValue }
    }
    var isSavyCardExternallyHoverTracked: Bool {
        get { self[SavyCardExternallyHoverTrackedKey.self] }
        set { self[SavyCardExternallyHoverTrackedKey.self] = newValue }
    }
    var isPressRevealingSavyCardTitle: Bool {
        get { self[SavyCardPressRevealKey.self] }
        set { self[SavyCardPressRevealKey.self] = newValue }
    }
    var savyCardTitleClickToEdit: Bool {
        get { self[SavyCardClickToEditKey.self] }
        set { self[SavyCardClickToEditKey.self] = newValue }
    }
    var savyCardTitleCuePosition: SavyCardTitleCuePosition {
        get { self[SavyCardCuePositionKey.self] }
        set { self[SavyCardCuePositionKey.self] = newValue }
    }
    var isCompactSavyCardTitle: Bool {
        get { self[SavyCardCompactEditorKey.self] }
        set { self[SavyCardCompactEditorKey.self] = newValue }
    }
}

/// Replaces only the title, inside its existing card. At rest there is zero visual indicator;
/// only after hovering the heading for 0.5s (Mac/pointer) or pressing (iOS) does the edit cue appear.
struct SavyCardTitleText: View {
    let card: SavyCardTitle
    var fallback: String? = nil
    var accessibilityIdentifier: String? = nil
    @ObservedObject private var titles = SavyCardTitleStore.shared
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.savyCardTitleSession) private var session
    @Environment(\.isEditingSavyCardTitle) private var isEditing
    @Environment(\.isHoveringSavyCard) private var isHoveringExternalTitle
    @Environment(\.isSavyCardExternallyHoverTracked) private var isExternallyHoverTracked
    @Environment(\.isPressRevealingSavyCardTitle) private var isPressRevealing
    @Environment(\.savyCardTitleClickToEdit) private var clickToEdit
    @Environment(\.savyCardTitleCuePosition) private var cuePosition
    @Environment(\.isCompactSavyCardTitle) private var isCompact
    @State private var isHoveringTitleLocally = false

    private var isDark: Bool { colorScheme == .dark }

    private var isHoveringTitle: Bool {
        isExternallyHoverTracked ? isHoveringExternalTitle : isHoveringTitleLocally
    }

    private var showsRevealChrome: Bool {
        guard !isEditing, session != nil, clickToEdit else { return false }
        return isHoveringTitle || isPressRevealing
    }

    private var acceptsDirectClick: Bool {
        guard !isEditing, session != nil, clickToEdit else { return false }
        #if targetEnvironment(macCatalyst)
        return true
        #else
        return isHoveringTitle || isPressRevealing
        #endif
    }

    var body: some View {
        if isEditing, let session {
            SavyInlineCardTitle(session: session, isCompact: isCompact)
        } else {
            let baseText = Text(titles.title(for: card, fallback: fallback))
                .accessibilityIdentifier(accessibilityIdentifier ?? "cardTitleText")

            if clickToEdit, let session {
                baseText
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(showsRevealChrome
                                ? SavyHoverEditStyle.hoverFill(isDark: isDark)
                                : .clear)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .strokeBorder(showsRevealChrome
                                ? SavyHoverEditStyle.hoverStroke(isDark: isDark)
                                : .clear, lineWidth: 1)
                    )
                    .overlay(alignment: cueAlignment) {
                        if showsRevealChrome {
                            editCuePill(session: session)
                                .offset(y: cuePosition == .aboveTrailing ? -20 : 0)
                                .transition(.opacity)
                        }
                    }
                    .padding(.horizontal, -5)
                    .padding(.vertical, -2)
                    .background {
                        SavyCardTitleHitRegion(session: session)
                    }
                    .contentShape(Rectangle())
                    .modifier(SavyHoverTrackingModifier(isEnabled: !isExternallyHoverTracked) { hovered in
                        isHoveringTitleLocally = hovered
                    })
                    .highPriorityGesture(
                        TapGesture().onEnded {
                            session.begin(card)
                        },
                        including: acceptsDirectClick ? .all : .none
                    )
                    .animation(.easeOut(duration: 0.12), value: showsRevealChrome)
            } else {
                baseText
            }
        }
    }

    private var cueAlignment: Alignment {
        switch cuePosition {
        case .trailing: .trailing
        case .bottomTrailing: .bottomTrailing
        case .aboveTrailing: .topTrailing
        }
    }

    private func editCuePill(session: SavyCardTitleSession) -> some View {
        SavyHoverEditPill(
            title: isPressRevealing ? "Edit Title" : "Edit",
            accessibilityLabel: "Edit Title",
            accessibilityID: "editCardTitleCue",
            expanded: isPressRevealing
        ) {
            session.begin(card)
        }
        .padding(.trailing, 3)
        .padding(.bottom, cuePosition == .bottomTrailing ? 2 : 0)
    }
}

private struct SavyInlineCardTitle: View {
    @ObservedObject var session: SavyCardTitleSession
    var isCompact: Bool = false
    @Environment(\.colorScheme) private var colorScheme
    @State private var selection: TextSelection?
    @FocusState private var focused: Bool

    var body: some View {
        Group {
            if isCompact {
                compactBody
            } else {
                standardBody
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, isCompact ? 3 : 5)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(colorScheme == .dark ? SavyTheme.deepNavy.opacity(0.62) : Color.black.opacity(0.18))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(colorScheme == .dark ? SavyTheme.darkSand : .white, lineWidth: 1)
        )
        .padding(.horizontal, -6)
        .padding(.vertical, isCompact ? -3 : -5)
        .onAppear {
            selection = TextSelection(insertionPoint: session.draft.endIndex)
            focused = true
        }
    }

    private var compactBody: some View {
        HStack(spacing: 6) {
            TextField("", text: $session.draft, selection: $selection)
                .textFieldStyle(.plain)
                .lineLimit(1)
                .focused($focused)
                .submitLabel(.done)
                .onSubmit { session.save() }
                .onKeyPress(.escape) {
                    session.cancel()
                    return .handled
                }
                .accessibilityLabel("Card title")
                .accessibilityIdentifier("cardTitleField")
            compactControl("Cancel", icon: "xmark", id: "cancelCardTitle", action: session.cancel)
            compactControl("Save", icon: "checkmark", id: "saveCardTitle", action: session.save)
                .disabled(session.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    private var standardBody: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("", text: $session.draft, selection: $selection, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(1...8)
                .focused($focused)
                .submitLabel(.done)
                .onSubmit { session.save() }
                .onKeyPress(.escape) {
                    session.cancel()
                    return .handled
                }
                .accessibilityLabel("Card title")
                .accessibilityIdentifier("cardTitleField")
            HStack(spacing: 12) {
                if let remove = session.onDelete {
                    control("Delete", icon: "trash", id: "deleteCard", action: {
                        session.cancel()
                        remove()
                    })
                }
                if let move = session.onMoveUp {
                    control("Move up", icon: "chevron.up", id: "reorderUp", action: move)
                }
                if let move = session.onMoveDown {
                    control("Move down", icon: "chevron.down", id: "reorderDown", action: move)
                }
                Spacer(minLength: 0)
                if let card = session.card, let title = SavyCardTitleStore.shared.titles[card.id], !title.isEmpty {
                    control("Use Original Title", icon: "arrow.uturn.backward", id: "restoreCardTitle", action: session.restoreOriginal)
                }
                control("Cancel", icon: "xmark", id: "cancelCardTitle", action: session.cancel)
                control("Save", icon: "checkmark", id: "saveCardTitle", action: session.save)
                    .disabled(session.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .font(.system(size: 13, weight: .semibold))
        }
    }

    private func compactControl(_ title: String, icon: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .bold))
                .frame(width: 24, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(icon == "checkmark" ? SavyTheme.deepNavy : .clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityIdentifier(id)
    }

    private func control(_ title: String, icon: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).frame(width: 28, height: 28).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityIdentifier(id)
    }
}

private struct SavyCardTitleContext: ViewModifier {
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject var session: SavyCardTitleSession
    func body(content: Content) -> some View {
        content
            .environment(\.savyCardTitleSession, session)
            .environment(\.isEditingSavyCardTitle, session.isEditing)
            .environment(\.isPressRevealingSavyCardTitle, session.isPressRevealing)
            .background {
                if session.isEditing || session.isPressRevealing {
                    SavyCardTitleOutsideTapRegion(session: session)
                }
            }
            .onDisappear { session.finish() }
            .onChange(of: scenePhase) { _, phase in
                if phase != .active { session.save() }
            }
    }
}

/// Registers the title's own screen frame so gesture-hosted cards know whether a click landed
/// on the title itself or on the rest of the card.
private struct SavyCardTitleHitRegion: UIViewRepresentable {
    let session: SavyCardTitleSession

    func makeUIView(context: Context) -> SavyCardTitleHitRegionView {
        SavyCardTitleHitRegionView(session: session)
    }

    func updateUIView(_ uiView: SavyCardTitleHitRegionView, context: Context) {}

    static func dismantleUIView(_ uiView: SavyCardTitleHitRegionView, coordinator: ()) {
        uiView.unregister()
    }
}

private final class SavyCardTitleHitRegionView: UIView {
    private weak var session: SavyCardTitleSession?

    init(session: SavyCardTitleSession) {
        self.session = session
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        session.titleRegions.add(self)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func unregister() {
        session?.titleRegions.remove(self)
    }
}

/// Observes taps in the card's own window without covering the page or taking
/// touches away from its controls. Keyboard touches belong to another window.
private struct SavyCardTitleOutsideTapRegion: UIViewRepresentable {
    let session: SavyCardTitleSession

    func makeUIView(context: Context) -> SavyCardTitleOutsideTapView {
        SavyCardTitleOutsideTapView(session: session)
    }

    func updateUIView(_ uiView: SavyCardTitleOutsideTapView, context: Context) {}

    static func dismantleUIView(_ uiView: SavyCardTitleOutsideTapView, coordinator: ()) {
        uiView.stopObserving()
    }
}

private final class SavyCardTitleOutsideTapView: UIView, UIGestureRecognizerDelegate {
    private weak var session: SavyCardTitleSession?
    private weak var observedWindow: UIWindow?
    private lazy var outsideTap = UITapGestureRecognizer(target: self, action: #selector(finishEditing))

    init(session: SavyCardTitleSession) {
        self.session = session
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        outsideTap.cancelsTouchesInView = false
        outsideTap.delegate = self
        session.cardRegions.add(self)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        observedWindow?.removeGestureRecognizer(outsideTap)
        observedWindow = window
        window?.addGestureRecognizer(outsideTap)
    }

    func stopObserving() {
        observedWindow?.removeGestureRecognizer(outsideTap)
        observedWindow = nil
        session?.cardRegions.remove(self)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard let session, session.isEditing || session.isPressRevealing,
              let window, touch.window === window else { return false }
        let point = touch.location(in: window)
        // Completed cards share one session with their title button. Treat all
        // of that card's regions as inside, including padding and other controls.
        return !session.cardRegions.allObjects.contains { region in
            region.window === window && region.convert(region.bounds, to: window).contains(point)
        }
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        true
    }

    @objc private func finishEditing() {
        guard outsideTap.state == .ended else { return }
        session?.finish()
    }
}

private struct SavyCardTitleHold: ViewModifier {
    let card: SavyCardTitle
    @ObservedObject var session: SavyCardTitleSession
    var revealsOnPress: Bool = false

    func body(content: Content) -> some View {
        let base = content
            .contentShape(Rectangle())
            .highPriorityGesture(
                LongPressGesture(minimumDuration: 0.35).onEnded { _ in
                    if revealsOnPress {
                        withAnimation(.snappy) { session.revealEditOption(card) }
                    } else {
                        session.begin(card)
                    }
                }
            )
            .accessibilityAction(named: "Change Title") { session.begin(card) }

        #if targetEnvironment(macCatalyst)
        base.contextMenu { Button("Edit Title", systemImage: "pencil") { session.begin(card) } }
        #else
        if revealsOnPress {
            base
        } else {
            base.contextMenu { Button("Change Title", systemImage: "pencil") { session.begin(card) } }
        }
        #endif
    }
}

/// While editing, the label is a plain card instead of a navigation control.
/// Tapping its text or editing controls can never open the entry underneath it.
struct SavyEditableCardLink<Destination: View, Label: View>: View {
    let cardTitle: SavyCardTitle
    var enablesHoverClickToEdit: Bool = true
    @ViewBuilder var destination: Destination
    @ViewBuilder var label: Label
    @StateObject private var session = SavyCardTitleSession()

    var body: some View {
        Group {
            if session.isEditing { label }
            else {
                NavigationLink { destination } label: { label }
                    .buttonStyle(.plain)
                    .modifier(SavyCardTitleHold(card: cardTitle, session: session, revealsOnPress: enablesHoverClickToEdit))
            }
        }
        .environment(\.savyCardTitleClickToEdit, enablesHoverClickToEdit)
        .savyCardTitleContext(session)
    }
}

struct SavyEditableCardButton<Label: View>: View {
    let cardTitle: SavyCardTitle
    var enablesHoverClickToEdit: Bool = true
    var action: () -> Void
    @ViewBuilder var label: Label
    @StateObject private var session: SavyCardTitleSession

    init(cardTitle: SavyCardTitle, session: SavyCardTitleSession? = nil,
         enablesHoverClickToEdit: Bool = true,
         action: @escaping () -> Void, @ViewBuilder label: () -> Label) {
        self.cardTitle = cardTitle
        self.enablesHoverClickToEdit = enablesHoverClickToEdit
        self.action = action
        self.label = label()
        _session = StateObject(wrappedValue: session ?? SavyCardTitleSession())
    }

    var body: some View {
        Group {
            if session.isEditing {
                label
            } else if enablesHoverClickToEdit {
                label
                    .overlay {
                        if session.isPressRevealing {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(SavyTheme.darkSand, lineWidth: 1.5)
                                .allowsHitTesting(false)
                        }
                    }
                    .scaleEffect(session.isPressRevealing ? 1.02 : 1)
                    .animation(.snappy, value: session.isPressRevealing)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        if session.isPressRevealing {
                            withAnimation(.snappy) { session.dismissReveal() }
                        } else {
                            action()
                        }
                    }
                    .modifier(SavyCardTitleHold(card: cardTitle, session: session, revealsOnPress: true))
            } else {
                Button(action: action) { label }
                    .buttonStyle(.plain)
                    .modifier(SavyCardTitleHold(card: cardTitle, session: session))
            }
        }
        .environment(\.savyCardTitleClickToEdit, enablesHoverClickToEdit)
        .savyCardTitleContext(session)
    }
}

extension View {
    func savyCardTitleContext(_ session: SavyCardTitleSession) -> some View {
        modifier(SavyCardTitleContext(session: session))
    }
    func savyCardTitleHold(_ card: SavyCardTitle, session: SavyCardTitleSession) -> some View {
        modifier(SavyCardTitleHold(card: card, session: session))
    }
    func savyHoverEditableBody(
        isEnabled: Bool = true,
        isExternallyHovered: Bool = false,
        usesExternalHover: Bool = false,
        pillAlignment: Alignment = .topTrailing,
        onEdit: (() -> Void)? = nil
    ) -> some View {
        modifier(SavyHoverEditableBodyModifier(
            isEnabled: isEnabled,
            isExternallyHovered: isExternallyHovered,
            usesExternalHover: usesExternalHover,
            pillAlignment: pillAlignment,
            onEdit: onEdit
        ))
    }
}
