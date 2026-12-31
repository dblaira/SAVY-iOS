import SwiftUI
import UIKit

extension ReminderStore {
    /// Previously-used tags, most-used first — fed to the form's "recent tag" suggestions.
    var recentTags: [String] {
        let counts = Dictionary(grouping: reminders.flatMap(\.tags), by: { $0 })
            .mapValues(\.count)
        return counts.sorted { $0.value > $1.value }.map(\.key)
    }
}

/// Hosts `CalendarView` in the bottom-nav Calendar tab.
struct SavyCalendarTabScreen: View {
    @Environment(\.colorScheme) private var colorScheme
    @EnvironmentObject private var store: ReminderStore
    @State private var editing: Reminder?

    var body: some View {
        CalendarView { reminder in
            editing = reminder
        }
        .sheet(item: $editing) { reminder in
            ReminderFormView(existing: reminder, existingTags: store.recentTags, onSaveAttempt: { store.save($0) }) { _ in }
                .preferredColorScheme(colorScheme)
                .environment(\.colorScheme, colorScheme)
        }
    }
}

/// Reminder and Action tabs: Re_Call-style ranked cards without the Re_Call masonry template area.
struct SavyReminderKindTabScreen: View {
    let kind: ReminderKind

    @Environment(\.colorScheme) private var colorScheme
    @EnvironmentObject private var store: ReminderStore
    @State private var editing: Reminder?
    @State private var armedReorderId: String?
    @State private var isCompletedExpanded = false

    private var activeItems: [Reminder] {
        store.active.filter { $0.kind == kind }
    }

    private var completedItems: [Reminder] {
        store.completed.filter { $0.kind == kind }
    }

    private var hasPhotoBackground: Bool {
        kind == .reminder || kind == .action
    }

    private var title: String {
        switch kind {
        case .reminder: return "Reminders"
        case .action: return "Actions"
        case .event: return "Calendar"
        case .post: return "Posts"
        }
    }

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                pageContent(viewportHeight: proxy.size.height)
            }
            .coordinateSpace(name: "remindersLandscapeScroll")
            .savyHeaderOverscrollCapture(kind == .action ? "actions" : "reminders")
            .background(SavyTheme.pageBackground)
            .onScrollPhaseChange { _, phase in
                if phase == .interacting, armedReorderId != nil {
                    withAnimation(.snappy) { armedReorderId = nil }
                }
            }
        }
        .ignoresSafeArea(edges: .top)
        .accessibilityIdentifier(kind == .action ? "actionsHome" : "remindersHome")
        .sheet(item: $editing) { reminder in
            ReminderFormView(existing: reminder, existingTags: store.recentTags, onSaveAttempt: { store.save($0) }) { _ in }
                .preferredColorScheme(colorScheme)
                .environment(\.colorScheme, colorScheme)
        }
    }

    @ViewBuilder private func pageContent(viewportHeight: CGFloat) -> some View {
        if hasPhotoBackground {
            VStack(spacing: 0) {
                hero
                Rectangle().fill(SavyTheme.headerDivider).frame(height: RootHomeLayout.heroDividerHeight).savyFillsWidth()

                VStack(spacing: 0) {
                    activeBand
                    completedBottomSection
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .background {
                    GeometryReader { landscape in
                        if kind == .action {
                            actionsLandscape(
                                width: landscape.size.width,
                                contentTop: landscape.frame(in: .named("remindersLandscapeScroll")).minY,
                                viewportHeight: viewportHeight
                            )
                        } else {
                            ZStack {
                                Image("RemindersBeachLandscape")
                                    .resizable()
                                    .scaledToFill()
                                    .saturation(colorScheme == .dark ? 0.72 : 1.0)
                                    // Bias this 4:3 photo toward the cliff without losing the ocean.
                                    .offset(x: -max(0, viewportHeight * 4 / 3 - landscape.size.width) * 0.15)
                                    .frame(
                                        width: landscape.size.width,
                                        height: viewportHeight
                                    )
                                    .clipped()
                                if colorScheme == .dark {
                                    LinearGradient(
                                        stops: [
                                            .init(color: SavyTheme.deepNavy.opacity(0.68), location: 0),
                                            .init(color: SavyTheme.deepNavy.opacity(0.52), location: 0.48),
                                            .init(color: SavyTheme.deepNavy.opacity(0.78), location: 1),
                                        ],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    )
                                    .frame(width: landscape.size.width, height: viewportHeight)
                                }
                            }
                            // Preserve the cliff in a portrait crop, independent of card count.
                            // Like Home, keep the scene behind cards once the hero scrolls away.
                            .offset(y: max(0, -landscape.frame(in: .named("remindersLandscapeScroll")).minY))
                        }
                    }
                    .clipped()
                    .savyFillsWidth()
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
            .frame(maxWidth: .infinity, minHeight: viewportHeight, alignment: .top)
        } else {
            VStack(spacing: 0) {
                hero
                Rectangle().fill(SavyTheme.headerDivider).frame(height: RootHomeLayout.heroDividerHeight).savyFillsWidth()
                activeBand
                completedBottomSection
            }
            .savyHeaderPageContent(minHeight: viewportHeight)
        }
    }

    private func actionsLandscape(width: CGFloat, contentTop: CGFloat, viewportHeight: CGFloat) -> some View {
        let isDark = colorScheme == .dark
        let sky = isDark ? SavyTheme.deepNavy : Color(red: 0.52, green: 0.70, blue: 0.83)
        let visibleHeight = max(0, viewportHeight - max(0, contentTop))

        return ZStack(alignment: .bottom) {
            sky
            Image("ActionsCarLandscape")
                .resizable()
                .scaledToFit()
                .saturation(isDark ? 0.80 : 1.0)
                .frame(width: width, height: width * 480 / 959)
                .overlay {
                    if isDark {
                        SavyTheme.deepNavy.opacity(0.48)
                    }
                }
                .overlay(alignment: .top) {
                    if isDark {
                        LinearGradient(
                            colors: [SavyTheme.deepNavy, SavyTheme.deepNavy.opacity(0.30)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .frame(height: 64)
                    } else {
                        LinearGradient(colors: [sky, sky.opacity(0)], startPoint: .top, endPoint: .bottom)
                            .frame(height: 44)
                    }
                }
                // Keep the complete photograph above the existing navy navigation band.
                .padding(.bottom, RootHomeLayout.bottomNavNavyRiserHeight + 8)
        }
        .frame(width: width, height: visibleHeight)
        // Keep the photo in the visible viewport even when the Actions list is long.
        .offset(y: max(0, -contentTop))
    }

    private var hero: some View {
        Text(title)
            .font(SavyTypography.displaySerif(48, weight: .bold))
            .foregroundStyle(SavyTheme.heroTitle)
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            .padding(.trailing, 108)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 60)
            .padding(.bottom, 18)
            .padding(.horizontal, 16)
            .background(SavyTheme.pageBackground)
    }

    private var activeBand: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .lastTextBaseline) {
                Spacer()
                Text("\(activeItems.count)")
                    .font(.system(size: 14, weight: .heavy))
                    .foregroundStyle(
                        colorScheme == .dark
                            ? Color(hex: 0xC2A887).opacity(kind == .reminder ? 1 : 0.88)
                            : SavyTheme.deepNavy.opacity(kind == .reminder ? 1 : 0.65)
                    )
            }

            if activeItems.isEmpty {
                emptyState
            } else {
                SavyCardFlow(spacing: 10) {
                    ForEach(Array(activeItems.enumerated()), id: \.element.id) { index, reminder in
                        let palette = cardColors(for: index)
                        SavyUpNextCardRow(
                            reminderId: reminder.id.uuidString,
                            armedId: $armedReorderId,
                            actions: cardActions(reminder),
                            onTap: { editing = reminder },
                            onMoveUp: { store.moveUpNext(reminder, direction: .up) },
                            onMoveDown: { store.moveUpNext(reminder, direction: .down) },
                            gestureAccessibilityIdentifier: "reminderReorderGesture-\(reminder.id.uuidString)",
                            cardTitle: .reminder(reminder),
                            pinControl: SavyPinConfig(
                                pinned: reminder.pinned,
                                cardBackground: palette.bg,
                                unpinnedOutline: palette.fg.opacity(0.72),
                                pinnedOutline: palette.fg,
                                heading: reminder.title.isEmpty ? "Untitled" : reminder.title,
                                accessibilityID: "reminderPin-\(reminder.id.uuidString)",
                                action: { withAnimation(.snappy) { store.togglePin(reminder) } }
                            )
                        ) {
                            SavyReminderBandCard(
                                reminder: reminder,
                                bg: palette.bg,
                                fg: palette.fg,
                                accent: palette.accent,
                                border: palette.border,
                                detail: reminder.pinned ? .full : .minimal
                            )
                            .accessibilityElement(children: .contain)
                            .accessibilityIdentifier(cardIdentifier(for: index))
                        }
                        .zIndex(armedReorderId == reminder.id.uuidString ? 1 : 0)
                    }
                }
            }
        }
        .padding(.top, 14)
        .padding(.bottom, 16)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(hasPhotoBackground ? Color.clear : SavyTheme.contentBackground)
    }

    @ViewBuilder private var completedBottomSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !completedItems.isEmpty {
                Button {
                    SavyHapticFeedback.selection()
                    withAnimation(.snappy) { isCompletedExpanded.toggle() }
                } label: {
                    HStack(spacing: 8) {
                        Text("Completed")
                            .font(.system(size: 13, weight: .heavy))
                            .textCase(.uppercase)
                            .tracking(1.5)
                            .foregroundStyle(colorScheme == .dark ? Color(hex: 0xC2A887) : SavyTheme.deepNavy)
                        Text("\(completedItems.count)")
                            .font(.system(size: 12, weight: .heavy))
                            .foregroundStyle(SavyTheme.accent)
                        Image(systemName: isCompletedExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 11, weight: .heavy))
                            .foregroundStyle(SavyTheme.accent)
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isCompletedExpanded ? "Hide completed items" : "Show completed items")
                .accessibilityIdentifier(
                    kind == .action ? "completedActionsToggle" : "completedRemindersToggle"
                )

                if isCompletedExpanded {
                    ForEach(completedItems.prefix(12)) { reminder in
                        SavyCompletedReminderRow(
                            reminder: reminder,
                            onToggle: { store.uncomplete(reminder) },
                            onTap: { editing = reminder },
                            onDelete: { store.delete(reminder) }
                        )
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }

            Spacer(minLength: 0)
        }
        .padding(.top, completedItems.isEmpty ? 0 : 18)
        .padding(.horizontal, 16)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(hasPhotoBackground ? Color.clear : SavyTheme.contentBackground)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(kind == .action ? "completedActionsSection" : "completedRemindersSection")
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(kind == .action ? "No actions yet." : "Nothing yet.")
                .font(SavyTypography.displaySerif(26, weight: .bold))
                .foregroundStyle(SavyTheme.onCrimson)
            Text(kind == .action ? "Tap the bolt and choose Action." : "Tap the bolt and choose Reminder.")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(SavyTheme.onCrimson.opacity(0.65))
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Brand.nearBlack)
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private func cardActions(_ reminder: Reminder) -> [SavySwipeAction] {
        [
            SavySwipeAction(title: "Done", icon: "checkmark", bg: SavyTheme.bottomNavTan, fg: SavyTheme.deepNavy) { store.complete(reminder) },
            SavySwipeAction(title: reminder.pinned ? "Unpin" : "Pin", icon: "pin", bg: Brand.tileBlue) { store.togglePin(reminder) },
            SavySwipeAction(title: "Delete", icon: "trash", bg: Brand.darkRed) { store.delete(reminder) },
        ]
    }

    private func cardColors(for index: Int) -> (bg: Color, fg: Color, accent: Color, border: Color) {
        SavyReminderCardAppearance.colors(for: index)
    }

    private func cardIdentifier(for index: Int) -> String {
        switch (kind, index) {
        case (.reminder, 0): return "upNextCard0"
        case (.reminder, _): return "upNextCard"
        case (.action, 0): return "topActionCard"
        case (.action, _): return "actionCard"
        case (.event, _): return "eventCard"
        case (.post, _): return "postCard"
        }
    }
}

/// Hosts `CalendarView` and presents the entry form when a day's event is tapped.
struct SavyCalendarScreen: View {
    @Environment(\.colorScheme) private var colorScheme
    @EnvironmentObject private var store: ReminderStore
    @State private var editing: Reminder?

    var body: some View {
        CalendarView { reminder in
            editing = reminder
        }
        .presentationDragIndicator(.visible)
        .sheet(item: $editing) { reminder in
            ReminderFormView(existing: reminder, existingTags: store.recentTags, onSaveAttempt: { store.save($0) }) { _ in }
                .preferredColorScheme(colorScheme)
                .environment(\.colorScheme, colorScheme)
        }
    }
}

struct SavySwipeAction: Identifiable {
    let id = UUID()
    let title: String
    let icon: String
    let bg: Color
    var fg: Color = SavyTheme.onCrimson
    let run: () -> Void
}

/// The tray follows the card's presentation offset, including the closing animation.
/// A background cannot change the row's height, and a closed tray has no buttons in AX.
private struct SavySwipeActionTray: View, Animatable {
    let actions: [SavySwipeAction]
    nonisolated var revealedWidth: CGFloat
    var onSelect: (SavySwipeAction) -> Void

    nonisolated var animatableData: CGFloat {
        get { revealedWidth }
        set { revealedWidth = newValue }
    }

    var body: some View {
        Color.clear
            .overlay(alignment: .leading) {
                if revealedWidth > 0 {
                    HStack(spacing: 0) {
                        ForEach(actions) { action in
                            Button { onSelect(action) } label: {
                                Image(systemName: action.icon)
                                    .font(.system(size: 16, weight: .bold))
                                    .foregroundStyle(action.fg)
                                    .frame(width: 64)
                                    .frame(maxHeight: .infinity)
                                    .background(action.bg)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(action.title)
                            .accessibilityIdentifier("swipe\(action.title)")
                        }
                    }
                    .frame(width: CGFloat(actions.count) * 64)
                    .transition(.identity)
                }
            }
            .mask(alignment: .leading) {
                Rectangle().frame(width: max(0, revealedWidth))
            }
    }
}

/// UIKit-backed swipe/reorder row so vertical scrolling remains responsive inside SwiftUI ScrollViews.
struct SavyUpNextCardRow<Content: View>: View {
    let reminderId: String
    @Binding var armedId: String?
    let actions: [SavySwipeAction]
    var onTap: () -> Void
    var onMoveUp: () -> Void
    var onMoveDown: () -> Void
    var gestureAccessibilityIdentifier: String? = nil
    var allowsReordering: Bool = true
    var cardTitle: SavyCardTitle? = nil
    var enablesHoverClickToEdit: Bool = true
    var pinControl: SavyPinConfig? = nil
    @ViewBuilder var content: Content

    @State private var swipeOffset: CGFloat = 0
    @State private var hoverZone: SavyCardHoverZone = .none
    @StateObject private var titleSession = SavyCardTitleSession()
    private var actionsWidth: CGFloat { CGFloat(actions.count) * 64 }
    private var isArmed: Bool { armedId == reminderId }

    var body: some View {
        ZStack(alignment: .leading) {
            ZStack(alignment: .topTrailing) {
                content
                    .allowsHitTesting(titleSession.isEditing || titleSession.isPressRevealing)

                SavyUpNextGestureHost(
                    armedId: $armedId,
                    reminderId: reminderId,
                    actionsWidth: actionsWidth,
                    swipeOffset: $swipeOffset,
                    onTap: {
                        if titleSession.isPressRevealing {
                            withAnimation(.snappy) { titleSession.dismissReveal() }
                        } else {
                            onTap()
                        }
                    },
                    onMoveUp: onMoveUp,
                    onMoveDown: onMoveDown,
                    gestureAccessibilityIdentifier: gestureAccessibilityIdentifier,
                    allowsReordering: allowsReordering,
                    onRename: cardTitle == nil ? nil : {
                        if enablesHoverClickToEdit {
                            revealTitleEdit()
                        } else {
                            beginTitleEdit()
                        }
                    },
                    titleSession: enablesHoverClickToEdit && cardTitle != nil ? titleSession : nil,
                    onClickTitle: enablesHoverClickToEdit && cardTitle != nil ? { beginTitleEdit() } : nil,
                    onHoverZoneChange: enablesHoverClickToEdit && cardTitle != nil ? { hoverZone = $0 } : nil
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .allowsHitTesting(!titleSession.isEditing && !titleSession.isPressRevealing)

                if isArmed && !titleSession.isEditing {
                    reorderControls
                        .padding(8)
                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                } else if let pinControl, !titleSession.isEditing {
                    SavyPinButton(
                        pinned: pinControl.pinned,
                        cardBackground: pinControl.cardBackground,
                        unpinnedOutline: pinControl.unpinnedOutline,
                        pinnedOutline: pinControl.pinnedOutline,
                        heading: pinControl.heading,
                        accessibilityID: pinControl.accessibilityID,
                        action: pinControl.action
                    )
                    .padding(.top, 6)
                    .padding(.trailing, 6)
                }
            }
            .overlay {
                if isArmed {
                    ZStack {
                        RoundedRectangle(cornerRadius: 11)
                            .strokeBorder(SavyTheme.crimson.opacity(0.45), lineWidth: 8)
                            .padding(-4)
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(SavyTheme.crimson, lineWidth: 4)
                    }
                    .allowsHitTesting(false)
                }
            }
            .offset(x: swipeOffset)
            .zIndex(1)
            .scaleEffect(isArmed ? 1.04 : 1)
            .shadow(color: isArmed ? SavyTheme.crimson.opacity(0.55) : .clear, radius: 22, y: 0)
            .shadow(color: isArmed ? SavyTheme.crimson.opacity(0.3) : .clear, radius: 6, y: 2)
            .animation(.snappy, value: isArmed)
        }
        .fixedSize(horizontal: false, vertical: true)
        .background(alignment: .leading) {
            SavySwipeActionTray(actions: actions, revealedWidth: swipeOffset) { action in
                withAnimation(.snappy) { swipeOffset = 0 }
                action.run()
            }
        }
        .onDisappear {
            if isArmed { armedId = nil }
            hoverZone = .none
        }
        .onChange(of: titleSession.isEditing) { _, editing in
            if editing { hoverZone = .none }
        }
        .environment(\.isHoveringSavyCard, enablesHoverClickToEdit && cardTitle != nil && hoverZone == .title)
        .environment(\.isHoveringSavyCardBody, enablesHoverClickToEdit && cardTitle != nil && hoverZone == .body)
        .environment(\.isSavyCardExternallyHoverTracked, true)
        .environment(\.savyCardTitleClickToEdit, enablesHoverClickToEdit && cardTitle != nil)
        .savyCardTitleContext(titleSession)
        .accessibilityAction(named: "Change Title") { beginTitleEdit() }
        #if targetEnvironment(macCatalyst)
        .contextMenu { if !titleSession.isEditing { macContextMenu } }
        #endif
    }

    #if targetEnvironment(macCatalyst)
    /// A right click offers the same actions the swipe and long press reveal on iPhone.
    @ViewBuilder private var macContextMenu: some View {
        if cardTitle != nil {
            Button("Edit Title", systemImage: "pencil") { beginTitleEdit() }
            Divider()
        }
        ForEach(actions) { action in
            Button(action.title, systemImage: action.icon) { withAnimation(.snappy) { action.run() } }
        }
        if allowsReordering {
            Divider()
            Button("Move Up", systemImage: "chevron.up") { withAnimation(.snappy) { onMoveUp() } }
            Button("Move Down", systemImage: "chevron.down") { withAnimation(.snappy) { onMoveDown() } }
        }
    }
    #endif

    private var reorderControls: some View {
        VStack(spacing: 2) {
            reorderButton("chevron.up", action: onMoveUp)
            reorderButton("chevron.down", action: onMoveDown)
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 2)
        .background(SavyTheme.cardSurface, in: RoundedRectangle(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(SavyTheme.accent.opacity(0.55))
                .allowsHitTesting(false)
        }
    }

    private func revealTitleEdit() {
        guard let cardTitle else { return }
        armedId = nil
        withAnimation(.snappy) {
            swipeOffset = 0
            titleSession.revealEditOption(cardTitle)
        }
    }

    private func beginTitleEdit() {
        guard let cardTitle else { return }
        armedId = nil
        withAnimation(.snappy) { swipeOffset = 0 }
        titleSession.onMoveUp = allowsReordering ? onMoveUp : nil
        titleSession.onMoveDown = allowsReordering ? onMoveDown : nil
        titleSession.begin(cardTitle)
    }

    private func reorderButton(_ icon: String, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(.snappy) { action() }
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        } label: {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .heavy))
                .foregroundStyle(SavyTheme.accent)
                .frame(width: 40, height: 34)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(icon == "chevron.up" ? "Move up" : "Move down")
        .accessibilityIdentifier(icon == "chevron.up" ? "reorderUp" : "reorderDown")
    }
}

private struct SavyUpNextGestureHost: UIViewRepresentable {
    @Binding var armedId: String?
    let reminderId: String
    let actionsWidth: CGFloat
    @Binding var swipeOffset: CGFloat
    var onTap: () -> Void
    var onMoveUp: () -> Void
    var onMoveDown: () -> Void
    var gestureAccessibilityIdentifier: String? = nil
    var allowsReordering: Bool = true
    var onRename: (() -> Void)? = nil
    var titleSession: SavyCardTitleSession? = nil
    var onClickTitle: (() -> Void)? = nil
    var onHoverZoneChange: ((SavyCardHoverZone) -> Void)? = nil

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIView(context: Context) -> SavyUpNextGestureView {
        let view = SavyUpNextGestureView()
        view.coordinator = context.coordinator
        context.coordinator.view = view
        view.pan.delegate = context.coordinator
        view.longPress.delegate = context.coordinator
        view.longPress.isEnabled = allowsReordering || onRename != nil
        view.tap.delegate = context.coordinator
        view.hover.isEnabled = onHoverZoneChange != nil
        view.isAccessibilityElement = gestureAccessibilityIdentifier != nil
        view.accessibilityIdentifier = gestureAccessibilityIdentifier
        return view
    }

    func updateUIView(_ uiView: SavyUpNextGestureView, context: Context) {
        context.coordinator.parent = self
        uiView.longPress.isEnabled = allowsReordering || onRename != nil
        uiView.hover.isEnabled = onHoverZoneChange != nil
        uiView.isAccessibilityElement = gestureAccessibilityIdentifier != nil
        uiView.accessibilityIdentifier = gestureAccessibilityIdentifier
    }

    static func dismantleUIView(_ uiView: SavyUpNextGestureView, coordinator: Coordinator) {
        uiView.stopHoverTracking()
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: SavyUpNextGestureHost
        weak var view: SavyUpNextGestureView?

        init(parent: SavyUpNextGestureHost) { self.parent = parent }

        func isArmed() -> Bool { parent.armedId == parent.reminderId }

        func arm() {
            guard parent.armedId != parent.reminderId else { return }
            DispatchQueue.main.async {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.62)) {
                    self.parent.swipeOffset = 0
                    self.parent.armedId = self.parent.reminderId
                }
            }
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        }

        func disarm() {
            guard parent.armedId == parent.reminderId else { return }
            DispatchQueue.main.async {
                withAnimation(.snappy) { self.parent.armedId = nil }
            }
        }

        func setSwipeOffset(_ x: CGFloat) {
            // UIKit calls this on the main thread. Apply each sample immediately, without
            // inheriting a spring or queuing stale positions behind the release animation.
            var transaction = Transaction(animation: nil)
            transaction.disablesAnimations = true
            withTransaction(transaction) { parent.swipeOffset = x }
        }

        func settleSwipe(open: Bool) {
            withAnimation(.snappy) {
                parent.swipeOffset = open ? parent.actionsWidth : 0
            }
        }

        func move(up: Bool) {
            withAnimation(.snappy) {
                if up { parent.onMoveUp() }
                else { parent.onMoveDown() }
            }
        }

        func tap(at windowPoint: CGPoint?, in window: UIWindow?) {
            DispatchQueue.main.async {
                if self.isArmed() {
                    self.disarm()
                } else if self.parent.swipeOffset != 0 {
                    withAnimation(.snappy) { self.parent.swipeOffset = 0 }
                } else if let windowPoint, let window,
                          let session = self.parent.titleSession,
                          let onClickTitle = self.parent.onClickTitle,
                          session.containsTitlePoint(windowPoint, in: window) {
                    #if targetEnvironment(macCatalyst)
                    onClickTitle()
                    #else
                    if session.isPressRevealing {
                        onClickTitle()
                    } else {
                        self.parent.onTap()
                    }
                    #endif
                } else {
                    self.parent.onTap()
                }
            }
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let view else { return true }
            if gestureRecognizer === view.pan {
                if parent.actionsWidth == 0 || view.reorderArmed || isArmed() { return false }
                let velocity = view.pan.velocity(in: view.window)
                #if targetEnvironment(macCatalyst)
                // Trackpad pans can begin before UIKit supplies a velocity. Resolve
                // their direction from the first translation instead of rejecting them.
                if velocity == .zero { return true }
                #endif
                let isHorizontal = abs(velocity.x) > abs(velocity.y) * 1.15
                return isHorizontal && (velocity.x > 0 || parent.swipeOffset > 0)
            }
            return true
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
        ) -> Bool {
            true
        }
    }
}

private final class SavyUpNextGestureView: UIView {
    weak var coordinator: SavyUpNextGestureHost.Coordinator?

    fileprivate let pan = UIPanGestureRecognizer()
    fileprivate let longPress = UILongPressGestureRecognizer()
    fileprivate let tap = UITapGestureRecognizer()
    fileprivate let hover = UIHoverGestureRecognizer()
    fileprivate var reorderArmed = false
    private var longPressStartY: CGFloat = 0
    private var panStartOffset: CGFloat = 0
    private var hoverController: SavyHoverDelayController<SavyCardHoverZone>?
    private var scrollOffsetObservation: NSKeyValueObservation?
    private var lastScrollOffset: CGPoint?
    private var lastHoverPointInWindow: CGPoint?
    #if targetEnvironment(macCatalyst)
    private var waitingForPanDirection = false
    private var acceptsPanMovement = false
    #endif

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isUserInteractionEnabled = true

        pan.cancelsTouchesInView = false
        // A two-finger trackpad swipe reveals the actions the way a finger swipe does on iPhone.
        pan.allowedScrollTypesMask = .continuous
        pan.addTarget(self, action: #selector(handlePan))
        addGestureRecognizer(pan)

        longPress.cancelsTouchesInView = false
        longPress.minimumPressDuration = 0.35
        longPress.addTarget(self, action: #selector(handleLongPress))
        addGestureRecognizer(longPress)

        tap.cancelsTouchesInView = false
        tap.addTarget(self, action: #selector(handleTap))
        tap.require(toFail: longPress)
        tap.require(toFail: pan)
        addGestureRecognizer(tap)

        hover.addTarget(self, action: #selector(handleHover))
        addGestureRecognizer(hover)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        stopHoverTracking()
        guard window != nil else { return }
        var ancestor = superview
        while let current = ancestor {
            if let scrollView = current as? UIScrollView {
                lastScrollOffset = scrollView.contentOffset
                scrollOffsetObservation = scrollView.observe(\.contentOffset, options: [.new]) { [weak self] sv, _ in
                    Task { @MainActor [weak self, weak sv] in
                        guard let self, let sv else { return }
                        let offset = sv.contentOffset
                        if let previous = self.lastScrollOffset,
                           abs(offset.x - previous.x) <= 0.5 && abs(offset.y - previous.y) <= 0.5 {
                            return
                        }
                        self.lastScrollOffset = offset
                        self.hoverController?.handleScroll(pointerLocation: self.lastHoverPointInWindow)
                    }
                }
                break
            }
            ancestor = current.superview
        }
    }

    func stopHoverTracking() {
        scrollOffsetObservation?.invalidate()
        scrollOffsetObservation = nil
        lastScrollOffset = nil
        lastHoverPointInWindow = nil
        hoverController?.reset()
    }

    @objc private func handleHover() {
        guard let coordinator, let onHoverZoneChange = coordinator.parent.onHoverZoneChange else { return }
        let controller = hoverController ?? {
            let created = SavyHoverDelayController<SavyCardHoverZone>(emptyTarget: .none) { zone in
                onHoverZoneChange(zone)
            }
            hoverController = created
            return created
        }()
        controller.onTargetChange = onHoverZoneChange

        switch hover.state {
        case .began, .changed:
            guard let window else {
                controller.updatePointer(target: .none)
                return
            }
            let point = hover.location(in: window)
            lastHoverPointInWindow = point
            let zone: SavyCardHoverZone
            if let session = coordinator.parent.titleSession,
               session.containsTitlePoint(point, in: window) {
                zone = .title
            } else {
                zone = .body
            }
            controller.updatePointer(target: zone, location: point)
        case .ended, .cancelled, .failed:
            lastHoverPointInWindow = nil
            controller.updatePointer(target: .none)
        default:
            break
        }
    }

    @objc private func handleTap() {
        let point = window.map { tap.location(in: $0) }
        coordinator?.tap(at: point, in: window)
    }

    @objc private func handleLongPress() {
        if let rename = coordinator?.parent.onRename {
            if longPress.state == .began { rename() }
            return
        }
        switch longPress.state {
        case .began:
            reorderArmed = true
            longPressStartY = longPress.location(in: self).y
            coordinator?.arm()
        case .ended:
            let dy = longPress.location(in: self).y - longPressStartY
            if abs(dy) > 20 {
                coordinator?.move(up: dy < 0)
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                coordinator?.disarm()
            }
            reorderArmed = false
        case .cancelled, .failed:
            let wasReordering = reorderArmed
            reorderArmed = false
            if wasReordering { coordinator?.disarm() }
        default:
            break
        }
    }

    @objc private func handlePan() {
        guard let coordinator else { return }
        guard !reorderArmed, !coordinator.isArmed() else { return }
        switch pan.state {
        case .began:
            panStartOffset = coordinator.parent.swipeOffset
            #if targetEnvironment(macCatalyst)
            waitingForPanDirection = true
            acceptsPanMovement = false
            #endif
            updateSwipe()
        case .changed:
            updateSwipe()
        case .ended:
            #if targetEnvironment(macCatalyst)
            updateSwipe()
            guard acceptsPanMovement else { return }
            #endif
            let offset = panStartOffset + pan.translation(in: window).x
            coordinator.settleSwipe(open: offset > coordinator.parent.actionsWidth / 2)
        case .cancelled, .failed:
            coordinator.settleSwipe(open: panStartOffset > coordinator.parent.actionsWidth / 2)
        default:
            break
        }
    }

    private func updateSwipe() {
        guard let coordinator else { return }
        // Measure in the stationary window, not the card that this gesture translates.
        let translation = pan.translation(in: window)
        #if targetEnvironment(macCatalyst)
        if waitingForPanDirection {
            guard translation != .zero else { return }
            waitingForPanDirection = false
            acceptsPanMovement = abs(translation.x) > abs(translation.y) * 1.15
                && (translation.x > 0 || panStartOffset > 0)
        }
        guard acceptsPanMovement else { return }
        #endif
        let offset = panStartOffset + translation.x
        coordinator.setSwipeOffset(min(max(offset, 0), coordinator.parent.actionsWidth))
    }
}

enum SavyCardDetail { case minimal, medium, full }

/// Reminders and the Home carousel use the same card presentation.
enum SavyReminderCardAppearance {
    static func colors(for index: Int) -> (bg: Color, fg: Color, accent: Color, border: Color) {
        switch index {
        case 0:
            return (
                SavyTheme.adaptive(dark: 0x132740, light: 0xFFFFFF),
                SavyTheme.adaptive(dark: 0xC2A887, light: 0x08172D),
                SavyTheme.accent,
                SavyTheme.adaptive(dark: 0x2C4363, light: 0xFFFFFF, darkAlpha: 1, lightAlpha: 0.08)
            )
        case 1:
            return (
                SavyTheme.adaptive(dark: 0x820E28, light: 0xB00124),
                SavyTheme.onCrimson,
                SavyTheme.onCrimson,
                SavyTheme.adaptive(dark: 0xA12642, light: 0xFFFFFF, darkAlpha: 1, lightAlpha: 0.08)
            )
        default:
            return (
                SavyTheme.adaptive(dark: 0x171715, light: 0xCCB394),
                SavyTheme.adaptive(dark: 0xC2A887, light: 0x08172D),
                SavyTheme.adaptive(dark: 0xA82438, light: 0xE60E44),
                SavyTheme.adaptive(dark: 0x7D6B56, light: 0xFFFFFF, darkAlpha: 0.45, lightAlpha: 0.08)
            )
        }
    }
}

/// The small label above a card title that says what kind of card it is.
/// Adam, 2026-10-15: "I want the labels back in the SAVY app."
struct SavyCardTypeLabel {
    var systemImage: String? = nil
    let text: String
    var accessibilityIdentifier: String? = nil
}

/// Cards begin with their type label, then their title. Saved metadata sits below it;
/// pin markers and delegation badges do not occupy the card face.
struct SavyBandCard: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEditingSavyCardTitle) private var isEditingTitle
    @Environment(\.isHoveringSavyCardBody) private var isHoveringBody
    @Environment(\.isSavyCardExternallyHoverTracked) private var isExternallyHoverTracked
    @Environment(\.savyCardTitleClickToEdit) private var clickToEdit
    let bg: Color
    let fg: Color
    let accent: Color
    let title: String
    let signalText: String
    let secondaryText: String
    var detailLine: String? = nil
    var detail: SavyCardDetail = .minimal
    var isCompact: Bool = false
    var minimumHeight: CGFloat? = nil
    var border: Color = SavyTheme.adaptive(dark: 0x2C4363, light: 0xFFFFFF, darkAlpha: 0.85, lightAlpha: 0.08)
    var secondaryLineLimit: Int = 1
    var titleAccessibilityIdentifier: String? = nil
    var referenceText: String? = nil
    var referenceAccessibilityIdentifier: String? = nil
    var expandsContent: Bool = false
    var previewHeight: CGFloat? = nil
    var metadataColor: Color? = nil
    var metadataWeight: Font.Weight? = nil
    /// A non-nil projection replaces the ordinary metadata on Home's carousel only.
    var carouselDetails: [SavyCarouselDetail]? = nil
    var carouselPillStyle: SavyCarouselPillStyle = .cream
    var showsPinIcon: Bool = false
    /// Lower Home destinations retain their plain preview and place counts in a tonal footer.
    var homeDetails: SavyHomeCardDetails? = nil
    var typeLabel: SavyCardTypeLabel? = nil
    var cardTitle: SavyCardTitle? = nil

    var body: some View {
        Group {
            if let carouselDetails, !isCompact {
                VStack(alignment: .leading, spacing: 0) {
                    VStack(alignment: .leading, spacing: 6) {
                        typeLabelView
                        titleText
                        Rectangle().fill(accent).frame(width: 36, height: 2)
                    }
                    Spacer(minLength: 6)
                    SavyCarouselDetailPills(details: carouselDetails, style: carouselPillStyle)
                }
            } else if let homeDetails, !isCompact {
                VStack(alignment: .leading, spacing: 0) {
                    VStack(alignment: .leading, spacing: 6) {
                        titleText
                        Rectangle().fill(accent).frame(width: 36, height: 2)
                        if let note = detailLine {
                            Text(note)
                                .font(.system(size: 14, weight: metadataWeight ?? .regular))
                                .foregroundStyle(metadataColor ?? fg.opacity(0.78))
                                .lineLimit(detail == .full ? 3 : 1)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer(minLength: 6)
                    SavyHomeCardDetailPills(details: homeDetails)
                }
            } else {
                standardContent
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, isCompact ? 8 : 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(minHeight: minimumHeight, alignment: .topLeading)
        .frame(height: isEditingTitle ? nil : previewHeight, alignment: .topLeading)
        .background(bg)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(border))
        .overlay(alignment: .trailing) {
            if showsCompactBodyHoverCue {
                SavyHoverEditPill(
                    title: "Edit",
                    accessibilityLabel: "Edit entry",
                    accessibilityID: "editEntryBodyCue"
                )
                .padding(.trailing, 10)
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.12), value: showsCompactBodyHoverCue)
    }

    private var hasVisibleBodyContent: Bool {
        guard !isCompact else { return false }
        if let referenceText, !referenceText.isEmpty { return true }
        if !signalText.isEmpty || !secondaryText.isEmpty { return true }
        if (expandsContent || detail != .minimal),
           previewHeight == nil || (signalText.isEmpty && secondaryText.isEmpty),
           detailLine != nil {
            return true
        }
        return false
    }

    private var showsCompactBodyHoverCue: Bool {
        clickToEdit && !isEditingTitle && isHoveringBody && carouselDetails == nil && homeDetails == nil && !hasVisibleBodyContent
    }

    private var standardContent: some View {
        VStack(alignment: .leading, spacing: isCompact ? 4 : 6) {
            typeLabelView
            titleText

            Rectangle().fill(accent).frame(width: 36, height: 2)

            if hasVisibleBodyContent {
                VStack(alignment: .leading, spacing: 6) {
                    if let referenceText, !referenceText.isEmpty {
                        Text(referenceText)
                            .font(.system(size: 11, weight: metadataWeight ?? .heavy))
                            .tracking(1.5)
                            .foregroundStyle(metadataColor ?? fg.opacity(0.7))
                            .accessibilityIdentifier(referenceAccessibilityIdentifier ?? "cardReference")
                    }

                    if !signalText.isEmpty {
                        Text(signalText)
                            .font(.system(size: 13, weight: metadataWeight ?? .bold))
                            .foregroundStyle(metadataColor ?? fg.opacity(0.8))
                            .lineLimit(expandsContent && previewHeight == nil ? nil : 2)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if !secondaryText.isEmpty {
                        Text(secondaryText)
                            .font(.system(size: 12, weight: metadataWeight ?? .medium))
                            .foregroundStyle(metadataColor ?? fg.opacity(colorScheme == .dark ? 0.72 : 0.55))
                            .lineLimit(expandsContent && previewHeight == nil ? nil : secondaryLineLimit)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if (expandsContent || detail != .minimal),
                       previewHeight == nil || (signalText.isEmpty && secondaryText.isEmpty),
                       let note = detailLine {
                        Text(note)
                            .font(.system(size: 14, weight: metadataWeight ?? .regular))
                            .foregroundStyle(metadataColor ?? fg.opacity(0.78))
                            .lineLimit(expandsContent && previewHeight == nil ? nil : (detail == .full ? 3 : 1))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .savyHoverEditableBody(
                    isEnabled: clickToEdit,
                    isExternallyHovered: isHoveringBody,
                    usesExternalHover: isExternallyHoverTracked
                )
            }
        }
    }

    @ViewBuilder
    private var typeLabelView: some View {
        if let typeLabel {
            HStack(spacing: 6) {
                if let systemImage = typeLabel.systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 11, weight: .bold))
                }
                Text(typeLabel.text)
                    .font(.system(size: 11, weight: .heavy))
                    .tracking(1.5)
                    .lineLimit(1)
                    .accessibilityIdentifier(typeLabel.accessibilityIdentifier ?? "cardTypeLabel")
            }
            .padding(.trailing, 28)
            .foregroundStyle(fg.opacity(0.78))
        }
    }

    private var titleText: some View {
        Group {
            if let cardTitle {
                SavyCardTitleText(card: cardTitle, fallback: title,
                                  accessibilityIdentifier: titleAccessibilityIdentifier)
            } else {
                Text(title).accessibilityIdentifier(titleAccessibilityIdentifier ?? "cardTitleText")
            }
        }
        .font(SavyTypography.displaySerif(26, weight: .regular))
        .foregroundStyle(fg)
        .tint(fg)
        .lineLimit(isCompact ? 1 : (previewHeight != nil ? 2 : nil))
        .truncationMode(.tail)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.trailing, typeLabel == nil ? 28 : 0)
    }
}

struct SavyReminderBandCard: View {
    let reminder: Reminder
    let bg: Color
    let fg: Color
    let accent: Color
    var border: Color = SavyTheme.adaptive(dark: 0x2C4363, light: 0xFFFFFF, darkAlpha: 0.85, lightAlpha: 0.08)
    var title: String? = nil
    var detail: SavyCardDetail = .minimal
    var showsSchedule: Bool = true
    var showsCompleteMetadata: Bool = false
    var previewHeight: CGFloat? = nil
    var metadataColor: Color? = nil
    var metadataWeight: Font.Weight? = nil
    var carouselDetails: [SavyCarouselDetail]? = nil
    var carouselPillStyle: SavyCarouselPillStyle = .cream
    var showsPinIcon: Bool = false

    var body: some View {
        SavyBandCard(
            bg: bg,
            fg: fg,
            accent: accent,
            title: title ?? (reminder.title.isEmpty ? "Untitled" : reminder.title),
            signalText: signalText,
            secondaryText: secondaryText,
            detailLine: detailLine,
            detail: detail,
            isCompact: !reminder.pinned,
            minimumHeight: reminder.pinned && previewHeight == nil ? 186 : nil,
            border: border,
            expandsContent: showsCompleteMetadata,
            previewHeight: reminder.pinned ? previewHeight : nil,
            metadataColor: metadataColor,
            metadataWeight: metadataWeight,
            carouselDetails: carouselDetails,
            carouselPillStyle: carouselPillStyle,
            showsPinIcon: showsPinIcon,
            typeLabel: SavyCardTypeLabel(systemImage: kindIcon, text: kindLabel),
            cardTitle: .reminder(reminder, title: title)
        )
    }

    /// Adam, 2026-10-15: "post" is a poor label for social media posts; the short label is Social.
    private var kindLabel: String {
        reminder.kind == .post ? "SOCIAL" : reminder.kind.label.uppercased()
    }

    private var kindIcon: String {
        switch reminder.kind {
        case .reminder: return "bell"
        case .action: return "bolt"
        case .event: return "calendar"
        case .post: return "text.bubble"
        }
    }

    private var detailLine: String? {
        if showsCompleteMetadata {
            var parts: [String] = []
            if let when = reminder.whenIAm, !when.isEmpty { parts.append("When I am: \(when)") }
            if !reminder.outcome.isEmpty { parts.append(reminder.outcome) }
            if !reminder.notes.isEmpty { parts.append(reminder.notes) }
            if !reminder.url.isEmpty { parts.append(reminder.url) }
            if !reminder.waitingOn.isEmpty { parts.append("Waiting on / delegate to: \(reminder.waitingOn)") }
            if let theme = PostThemeCatalog.displayName(id: reminder.postThemeID, saved: reminder.postThemeName),
               !theme.isEmpty { parts.append(theme) }
            parts.append(contentsOf: reminder.postQuestionAndAnswers.filter { !$0.isEmpty })
            parts.append(contentsOf: reminder.subtasks.map { "\($0.done ? "☑" : "☐") \($0.title)" })
            if let image = reminder.imageLocalPath, !image.isEmpty { parts.append("Image attached") }
            return parts.isEmpty ? nil : parts.joined(separator: "\n\n")
        }
        if !reminder.notes.isEmpty { return reminder.notes }
        if !reminder.outcome.isEmpty { return reminder.outcome }
        return nil
    }

    private var signalText: String {
        var parts: [String] = []
        if reminder.context != .none { parts.append(reminder.context.label) }
        if showsCompleteMetadata {
            if reminder.marksClearSignOfSuccess == true, reminder.context != .clearSign {
                parts.append("Clear Signs of Success")
            }
            if reminder.marksCompounding == true, reminder.context != .compound {
                parts.append("Compounding")
            }
        } else if reminder.priority != .none {
            parts.append(reminder.priority.marks)
        }
        parts.append(contentsOf: reminder.tags.map { "#\($0)" })
        return parts.joined(separator: "   ·   ")
    }

    private var secondaryText: String {
        var parts: [String] = []
        if showsSchedule, let when = reminder.whenLabel { parts.append(when) }
        if !reminder.listName.isEmpty {
            parts.append(showsCompleteMetadata ? "Lift: \(reminder.listName)" : reminder.listName)
        }
        if !reminder.locationName.isEmpty { parts.append(reminder.locationName) }
        if showsCompleteMetadata {
            if reminder.priority != .none {
                parts.append(previewHeight == nil ? "Priority: \(reminder.priority.label)" : reminder.priority.marks)
            }
            if reminder.energy != .none {
                parts.append(previewHeight == nil ? "Energy: \(reminder.energy.label)" : "\(reminder.energy.label) energy")
            }
            if reminder.effort != .none { parts.append("Effort: \(reminder.effort.label)") }
            if reminder.repeatRule != .none {
                parts.append(previewHeight == nil ? "Repeat: \(reminder.repeatRule.label)" : reminder.repeatRule.label)
            }
            if reminder.flag { parts.append("Flagged") }
            if reminder.urgent { parts.append("Urgent") }
        }
        return parts.joined(separator: previewHeight == nil ? "   ·   " : " · ")
    }
}

struct SavyCompletedReminderRow: View {
    @ObservedObject private var titles = SavyCardTitleStore.shared
    @StateObject private var titleSession = SavyCardTitleSession()
    let reminder: Reminder
    var onToggle: () -> Void
    var onTap: () -> Void
    var onDelete: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onToggle) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 24))
                    .foregroundStyle(SavyTheme.accent)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Reopen")

            SavyEditableCardButton(cardTitle: .reminder(reminder), session: titleSession, action: onTap) {
                VStack(alignment: .leading, spacing: 3) {
                    SavyCardTitleText(card: .reminder(reminder))
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(SavyTheme.secondaryText)
                        .strikethrough()
                        .multilineTextAlignment(.leading)
                        .lineLimit(reminder.pinned ? 3 : 1)
                    if reminder.pinned, let when = reminder.whenLabel {
                        Text(when)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(SavyTheme.tertiaryText)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
        }
        .padding(12)
        .background(SavyTheme.adaptive(dark: 0x132740, light: 0xFFFFFF, darkAlpha: 0.90, lightAlpha: 0.72))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(SavyTheme.surfaceBorder, lineWidth: 1))
        .contextMenu {
            if !titleSession.isEditing {
                Button("Change Title", systemImage: "pencil") { titleSession.begin(.reminder(reminder)) }
                Button("Reopen") { onToggle() }
                Button("Delete", role: .destructive) { onDelete() }
            }
        }
        .highPriorityGesture(LongPressGesture(minimumDuration: 0.35).onEnded { _ in
            titleSession.begin(.reminder(reminder))
        }, including: titleSession.isEditing ? .none : .all)
        .accessibilityAction(named: "Change Title") { titleSession.begin(.reminder(reminder)) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("completedReminderRow")
        .accessibilityLabel(titles.title(for: .reminder(reminder)))
        .savyCardTitleContext(titleSession)
        .onAppear { titleSession.onDelete = onDelete }
    }
}

/// Cards without reordering use the same tray, tracking, and settling as Reminders.
struct SavySwipeRow<Content: View>: View {
    let actions: [SavySwipeAction]
    var gestureAccessibilityIdentifier: String?
    var onTap: () -> Void
    var cardTitle: SavyCardTitle? = nil
    @ViewBuilder var content: Content

    var body: some View {
        SavyUpNextCardRow(
            reminderId: gestureAccessibilityIdentifier ?? "swipe-row",
            armedId: .constant(nil),
            actions: actions,
            onTap: onTap,
            onMoveUp: {},
            onMoveDown: {},
            gestureAccessibilityIdentifier: gestureAccessibilityIdentifier,
            allowsReordering: false,
            cardTitle: cardTitle
        ) {
            content
        }
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}
