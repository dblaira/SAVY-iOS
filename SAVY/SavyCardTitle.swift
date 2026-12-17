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

private struct SavyCardTitleSessionKey: EnvironmentKey {
    static let defaultValue: SavyCardTitleSession? = nil
}
private struct SavyCardTitleEditingKey: EnvironmentKey {
    static let defaultValue = false
}
private struct SavyCardHoverKey: EnvironmentKey {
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
/// only when hovering the card (Mac) or pressing the card (iOS) does the edit cue appear.
struct SavyCardTitleText: View {
    let card: SavyCardTitle
    var fallback: String? = nil
    var accessibilityIdentifier: String? = nil
    @ObservedObject private var titles = SavyCardTitleStore.shared
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.savyCardTitleSession) private var session
    @Environment(\.isEditingSavyCardTitle) private var isEditing
    @Environment(\.isHoveringSavyCard) private var isHoveringCard
    @Environment(\.isPressRevealingSavyCardTitle) private var isPressRevealing
    @Environment(\.savyCardTitleClickToEdit) private var clickToEdit
    @Environment(\.savyCardTitleCuePosition) private var cuePosition
    @Environment(\.isCompactSavyCardTitle) private var isCompact

    private var showsRevealChrome: Bool {
        guard !isEditing, session != nil, clickToEdit else { return false }
        return isHoveringCard || isPressRevealing
    }

    private var acceptsDirectClick: Bool {
        guard !isEditing, session != nil, clickToEdit else { return false }
        #if targetEnvironment(macCatalyst)
        return true
        #else
        return isHoveringCard || isPressRevealing
        #endif
    }

    private var cueBackground: Color {
        colorScheme == .dark ? SavyTheme.deepNavy : .white
    }

    private var cueForeground: Color {
        colorScheme == .dark ? SavyTheme.darkSand : SavyTheme.deepNavy
    }

    private var cueBorder: Color {
        colorScheme == .dark ? SavyTheme.darkSand.opacity(0.65) : SavyTheme.deepNavy.opacity(0.22)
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
                                ? (colorScheme == .dark ? SavyTheme.darkSand.opacity(0.12) : Color.primary.opacity(0.08))
                                : .clear)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .strokeBorder(showsRevealChrome
                                ? (colorScheme == .dark ? SavyTheme.darkSand.opacity(0.38) : Color.primary.opacity(0.32))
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
        Button {
            session.begin(card)
        } label: {
            Text(isPressRevealing ? "Edit Title" : "Edit")
                .font(.system(size: isPressRevealing ? 11 : 10.5, weight: .semibold))
                .foregroundStyle(cueForeground)
                .padding(.horizontal, isPressRevealing ? 9 : 6)
                .padding(.vertical, isPressRevealing ? 3 : 2)
                .background(cueBackground, in: RoundedRectangle(cornerRadius: isPressRevealing ? 999 : 4, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: isPressRevealing ? 999 : 4, style: .continuous)
                        .strokeBorder(cueBorder, lineWidth: 1)
                )
                .shadow(color: .black.opacity(0.28), radius: 4, y: 2)
        }
        .buttonStyle(.plain)
        .padding(.trailing, 3)
        .padding(.bottom, cuePosition == .bottomTrailing ? 2 : 0)
        .accessibilityLabel("Edit Title")
        .accessibilityIdentifier("editCardTitleCue")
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
    var enablesHoverClickToEdit: Bool = false
    @ViewBuilder var destination: Destination
    @ViewBuilder var label: Label
    @StateObject private var session = SavyCardTitleSession()
    @State private var isHovering = false

    var body: some View {
        Group {
            if session.isEditing { label }
            else {
                NavigationLink { destination } label: { label }
                    .buttonStyle(.plain)
                    .modifier(SavyCardTitleHold(card: cardTitle, session: session, revealsOnPress: enablesHoverClickToEdit))
            }
        }
        .onHover { hovered in
            guard enablesHoverClickToEdit else { return }
            isHovering = hovered
        }
        .environment(\.isHoveringSavyCard, enablesHoverClickToEdit && isHovering)
        .environment(\.savyCardTitleClickToEdit, enablesHoverClickToEdit)
        .savyCardTitleContext(session)
    }
}

struct SavyEditableCardButton<Label: View>: View {
    let cardTitle: SavyCardTitle
    var enablesHoverClickToEdit: Bool = false
    var action: () -> Void
    @ViewBuilder var label: Label
    @StateObject private var session: SavyCardTitleSession
    @State private var isHovering = false

    init(cardTitle: SavyCardTitle, session: SavyCardTitleSession? = nil,
         enablesHoverClickToEdit: Bool = false,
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
        .onHover { hovered in
            guard enablesHoverClickToEdit else { return }
            isHovering = hovered
        }
        .environment(\.isHoveringSavyCard, enablesHoverClickToEdit && isHovering)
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
}
