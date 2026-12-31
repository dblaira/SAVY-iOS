import Combine
import SwiftUI

enum RootHomeLayout {
    static let leverageGridColumnCount = 2
    static let leverageGridColumns = Array(
        repeating: GridItem(.flexible(), spacing: 17),
        count: leverageGridColumnCount
    )
    static let horizontalPadding: CGFloat = 24
    static let heroTopPadding: CGFloat = 0
    static let heroHeight: CGFloat = 204
    static let heroContentTopPadding: CGFloat = 34
    static let heroDividerHeight: CGFloat = 1
    static let heroWordmarkFontSize: CGFloat = 64
    static let carouselHorizontalPadding: CGFloat = 2
    static let carouselTopPadding: CGFloat = 24
    static let carouselBottomPadding: CGFloat = 24
    static let carouselCardWidth: CGFloat = 282
    /// Fits the type label, a two-line title and up to three rows of readable 24-point detail pills.
    static let carouselCardHeight: CGFloat = 201
    static let carouselCardTitleFontSize: CGFloat = 24
    static let latestSectionBandHeight: CGFloat = 80
    static let pinnedEntryRowHeight: CGFloat = 96
    static let pinnedEntryTrailingInset: CGFloat = 17
    static let pinnedEntryFontSize: CGFloat = 24
    static let homeBandCardSpacing: CGFloat = 10
    static let homeBandTopPadding: CGFloat = 14
    /// Leave the summit visible between the carousel and the destination cards.
    static let homeLandscapeRevealHeight: CGFloat = 80
    static let homeBandBottomPadding: CGFloat = 16
    static let homeBandHorizontalPadding: CGFloat = 16
    static let homeBandCardCornerRadius: CGFloat = 8
    static let bottomNavigationHeight: CGFloat = 128
    /// Navy band painted above the tan bar (FAB overflow zone); does not add layout height.
    static let bottomNavNavyRiserHeight: CGFloat = 44
    static let bottomNavigationTopPadding: CGFloat = 8
    static let bottomNavigationBottomPadding: CGFloat = 28
    static let bottomNavigationIconSize: CGFloat = 25
    static let bottomNavigationIconWeight: Font.Weight = .regular
    static let bottomNavigationLabelSize: CGFloat = 15
    static let bottomNavigationIconLabelSpacing: CGFloat = 7
    static let bottomNavigationHorizontalPadding: CGFloat = 0
    static let floatingCaptureSize: CGFloat = 64
    static let floatingCaptureSymbolOuterSize: CGFloat = 30
    static let floatingCaptureSymbolInnerSize: CGFloat = 25
    static var floatingCaptureBackground: Color { SavyTheme.crimson }
    /// FAB center sits on the top edge of the bottom navigation bar.
    static var floatingCaptureCenterAboveBottom: CGFloat {
        bottomNavigationHeight
    }
    static var radialMenuBottomPadding: CGFloat {
        floatingCaptureCenterAboveBottom + (floatingCaptureSize / 2) + 10
    }
    static let radialMenuButtonSize: CGFloat = 56
    static let radialMenuIconSize: CGFloat = 20
    static let radialMenuLabelSize: CGFloat = 12
    static let accountMenuSymbolName = "line.3.horizontal"
    static let accountMenuButtonSize: CGFloat = 42
    static let accountMenuTopPadding: CGFloat = 88

    /// Nudges the menu down to the optical center of the SAVY wordmark cap height.
    static var accountMenuHeroWordmarkOffset: CGFloat {
        ((heroWordmarkFontSize - accountMenuButtonSize) * 0.42) + 5
    }
}

struct RootView: View {
    @AppStorage("appearance") private var appearance = "light"
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var notificationStatus = NotificationScheduler.status
    let session: AuthSession?
    let onSignOut: (() -> Void)?
    @StateObject private var navigationState: SavyNavigationState
    @StateObject private var leverageStore = LeverageDataStore()
    @StateObject private var metadataStore = MetadataEntryStore.live()
    @StateObject private var reminderStore: ReminderStore
    @StateObject private var postStore: SocialPostStore
    @StateObject private var postCardOrder = PostCardOrderStore()
    @StateObject private var connectionStore: ConnectionStore
    @StateObject private var connectionCardOrder = PostCardOrderStore(key: PostCardOrderStore.connectionsDefaultsKey)
    @StateObject private var storyStore: StoryStore
    @StateObject private var documentSync: CloudKitDocumentSync
    @State private var isPersonalAuthorityReviewPresented = false
    @State private var isPostsPresented = false
    @State private var opensPostsAfterComposer = false
    @State private var recoveringDraft: EntryRecoveryDraft?
    @ObservedObject private var cardTitleEditing = SavyCardTitleEditingState.shared
    private let syncsWithCloud: Bool

    private var preferredScheme: ColorScheme {
        appearance == "dark" ? .dark : .light
    }

    private var showsBottomNavigation: Bool {
        #if targetEnvironment(macCatalyst)
        true
        #else
        !cardTitleEditing.isEditing
        #endif
    }

    init(
        session: AuthSession? = nil,
        onSignOut: (() -> Void)? = nil,
        initialSection: SavyNavigationSection = .now
    ) {
        self.session = session
        self.onSignOut = onSignOut
        let navigationState = SavyNavigationState()
        navigationState.activeSection = initialSection
        _navigationState = StateObject(wrappedValue: navigationState)
        let isUITest = SavyRuntime.isTesting
        syncsWithCloud = !isUITest
        _recoveringDraft = State(initialValue: EntryDraftStore.shared.latest)
        let loadedPostStore: SocialPostStore
        let loadedStoryStore: StoryStore
        let loadedReminderStore: ReminderStore
        let loadedConnectionStore = ConnectionStore(fileURL: isUITest ? ConnectionStore.isolatedFileURL : nil)
        let numberLedgerURL: URL
        if isUITest {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("SAVYUITests", isDirectory: true)
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            if ProcessInfo.processInfo.arguments.contains("SAVY_UI_TEST_RESET_REMINDERS") {
                for name in ["posts.json", "stories.json", "captures.json", "outbox.json", "post-numbers.json"] {
                    try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
                }
            }
            loadedPostStore = try! SocialPostStore(fileURL: directory.appendingPathComponent("posts.json"))
            loadedStoryStore = try! StoryStore(fileURL: directory.appendingPathComponent("stories.json"))
            loadedReminderStore = ReminderStore(
                repo: LocalReminderRepository(),
                cacheURL: directory.appendingPathComponent("reminders.json"),
                technicalCaptureStore: try! TechnicalCaptureStore(fileURL: directory.appendingPathComponent("captures.json")),
                candidateOutbox: try! CowboyCandidateOutbox(fileURL: directory.appendingPathComponent("outbox.json")),
                candidateClient: IsolatedUITestCandidateClient()
            )
            if let count = Int(ProcessInfo.processInfo.environment["SAVY_UI_TEST_SEED_POST_COUNT"] ?? "") {
                loadedReminderStore.seedPostsForUITesting(count: count)
            }
            numberLedgerURL = directory.appendingPathComponent("post-numbers.json")
        } else {
            loadedPostStore = SocialPostStore.live()
            loadedStoryStore = StoryStore.live()
            loadedReminderStore = ReminderStore(repo: LocalReminderRepository())
            numberLedgerURL = PostNumberAllocator.defaultFileURL
        }
        // Both formats participate in the initial chronological sequence. A damaged ledger
        // is left intact rather than replaced with a sequence that could reuse references.
        let numberAllocator = try? PostNumberAllocator(fileURL: numberLedgerURL)
        if let allocator = numberAllocator {
            allocator.seed(reminders: loadedReminderStore.reminders, socialPosts: loadedPostStore.posts)
            loadedReminderStore.configurePostNumbering(allocator)
            loadedPostStore.configurePostNumbering(allocator)
        }

        var adapters: [any SavySyncAdapter] = []
        if syncsWithCloud {
            adapters = [
                RemindersSyncAdapter(store: loadedReminderStore),
                ConnectionsSyncAdapter(store: loadedConnectionStore),
                SocialPostsSyncAdapter(store: loadedPostStore),
                StoriesSyncAdapter(store: loadedStoryStore),
                CardPreferencesSyncAdapter(defaults: SavyCardPreferences.defaults),
                CardTitlesSyncAdapter(store: SavyCardTitleStore.shared),
                PersonalAuthoritySyncAdapter(),
            ]
            if let numberAllocator { adapters.append(PostNumbersSyncAdapter(allocator: numberAllocator)) }
        }
        let holdsLocalRecords = syncsWithCloud && SavyDocumentSync.holdsLocalRecords(
            connectionStore: loadedConnectionStore,
            postStore: loadedPostStore,
            storyStore: loadedStoryStore,
            cardDefaults: SavyCardPreferences.defaults
        )
        let cloudSync = CloudKitDocumentSync(
            adapters: adapters,
            legacyDevice: holdsLocalRecords || !loadedReminderStore.reminders.isEmpty,
            enabled: syncsWithCloud,
            accountCheckOnly: ProcessInfo.processInfo.arguments.contains("SAVY_CLOUDKIT_ACCOUNT_CHECK_ONLY")
        )
        let imageCache = LocalImageStore.cache
        cloudSync.prepareOutgoingRecord = { record, portable in
            try SavyCloudKitAssets.attach(to: record, portable: portable, cache: imageCache)
        }
        cloudSync.prepareIncomingRecord = { record, portable in
            try SavyCloudKitAssets.retain(from: record, portable: portable, cache: imageCache)
        }
        _documentSync = StateObject(wrappedValue: cloudSync)
        _postStore = StateObject(wrappedValue: loadedPostStore)
        _storyStore = StateObject(wrappedValue: loadedStoryStore)
        _connectionStore = StateObject(wrappedValue: loadedConnectionStore)
        _reminderStore = StateObject(wrappedValue: loadedReminderStore)
    }

    /// Pull what Adam changed on his other devices.
    private func refreshFromCloud() async {
        guard syncsWithCloud else { return }
        await documentSync.syncNow()
        await CalendarScheduleBridge.shared.retryPendingSync()
        await importWatchCaptures()
    }

    /// Turns Apple Watch captures waiting in iCloud into entries. It runs only after iCloud
    /// sync has confirmed this device belongs to the signed-in owner, so another Apple
    /// account's captures never land in this device's entries.
    private func importWatchCaptures() async {
        guard syncsWithCloud else { return }
        guard ["synced", "pending", "fetching"].contains(documentSync.status) else {
            WatchCaptureTrail.fail("import.skip", once: true,
                                   "waiting for SAVY's own iCloud sync (status \(documentSync.status))")
            return
        }
        // The owner the app's own sync verified, under the account epoch it was verified in.
        // The pass stops holding the moment the iCloud account changes, before the status does.
        let sync = documentSync
        guard let pass = sync.ownerPass() else {
            WatchCaptureTrail.fail("import.skip", once: true, "waiting for SAVY's own iCloud sync to verify the owner")
            return
        }
        await WatchCaptureImporter.shared.importPending(into: reminderStore, expectedOwner: pass.ownerRecordName) {
            sync.holds(pass) && ["synced", "pending", "fetching"].contains(sync.status)
        }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                (navigationState.activeSection == .now ? SavyTheme.deepNavy : SavyTheme.pageBackground)
                    .ignoresSafeArea()

                Group {
                    switch navigationState.activeSection {
                    case .now:
                        EditorialHomeView(
                            leverageStore: leverageStore,
                            reminderStore: reminderStore,
                            postStore: postStore,
                            postCardOrder: postCardOrder,
                            storyStore: storyStore,
                            connectionStore: connectionStore,
                            connectionCardOrder: connectionCardOrder,
                            onSignOut: onSignOut,
                            onOpenPersonalAuthorityReview: {
                                isPersonalAuthorityReviewPresented = true
                            }
                        )
                    case .reminders:
                        SavyReminderKindTabScreen(kind: .reminder)
                            .environmentObject(reminderStore)
                    case .actions:
                        SavyReminderKindTabScreen(kind: .action)
                            .environmentObject(reminderStore)
                    case .calendar:
                        SavyCalendarTabScreen()
                            .environmentObject(reminderStore)
                    }
                }
                .padding(.bottom, showsBottomNavigation ? RootHomeLayout.bottomNavigationHeight : 0)

                if navigationState.isRadialMenuPresented {
                    Color.black.opacity(0.45)
                        .ignoresSafeArea()
                        .onTapGesture {
                            SavyHapticFeedback.menuClose()
                            withAnimation(SavyFabMenuMotion.close) {
                                navigationState.dismissRadialMenu()
                            }
                        }
                        .transition(.opacity)
                }

                if showsBottomNavigation {
                    VStack(spacing: 0) {
                        Spacer()

                        SavyBottomNavigationBar(
                            navigationState: navigationState,
                            onSelectCaptureKind: { kind in
                                navigationState.openComposer(for: kind)
                            }
                        )
                    }
                    .ignoresSafeArea(edges: .bottom)
                }

                if navigationState.activeSection != .now {
                    accountMenuButton
                }
            }
            .animation(SavyFabMenuMotion.open, value: navigationState.isRadialMenuPresented)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .navigationBar)
            .sheet(item: $navigationState.activeComposerKind, onDismiss: {
                // Push the Posts screen only once the composer is gone, so the push is not
                // swallowed by the sheet's own dismissal.
                if opensPostsAfterComposer {
                    opensPostsAfterComposer = false
                    isPostsPresented = true
                }
            }) { kind in
                reminderEntrySheet(for: kind)
                    .preferredColorScheme(preferredScheme)
                    .environment(\.colorScheme, preferredScheme)
            }
            .fullScreenCover(isPresented: $isPersonalAuthorityReviewPresented) {
                PersonalAuthorityReviewView()
            }
            .navigationDestination(isPresented: $isPostsPresented) {
                // Posts live on the Social Media Posts page.
                LeverageSectionView(
                    section: leverageStore.section(id: "news-channel") ?? LeverageContent.newsChannel,
                    postStore: postStore,
                    storyStore: storyStore,
                    reminderStore: reminderStore,
                    postCardOrder: postCardOrder
                )
            }
            .task {
                await reminderStore.bootstrap()
            }
            .task {
                guard syncsWithCloud else { return }
                await documentSync.start()
                await importWatchCaptures()
            }
            .task(id: scenePhase) {
                // While SAVY is in front (the Mac window can stay open for days), keep pulling.
                guard syncsWithCloud, scenePhase == .active else { return }
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(60))
                    guard !Task.isCancelled else { break }
                    await refreshFromCloud()
                }
            }
            .onChange(of: scenePhase) { previous, phase in
                guard phase == .active, previous != .active else { return }
                Task { await refreshFromCloud() }
            }
            #if DEBUG
            .task {
                guard SavyScreenCapture.isRequested else { return }
                await SavyScreenCapture.run(navigation: navigationState) { isPostsPresented = $0 }
            }
            #endif
        }
        .savySolidTopScrollEdge()
        .preferredColorScheme(preferredScheme)
        .environment(\.colorScheme, preferredScheme)
        .environment(\.scheduleOrganizerEmail, session?.user.displayEmail ?? "")
        .sheet(item: $recoveringDraft) { draft in
            recoveredEntrySheet(draft)
                .preferredColorScheme(preferredScheme)
                .environment(\.colorScheme, preferredScheme)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                reminderStore.reminders.forEach(NotificationScheduler.schedule)
                connectionStore.entries.filter { $0.metadata.schedule != nil }
                    .forEach { NotificationScheduler.schedule($0.metadata) }
            }
        }
        .alert("Reminder alerts", isPresented: Binding(
            get: { notificationStatus.errorMessage != nil },
            set: { if !$0 { notificationStatus.errorMessage = nil } }
        )) {
            Button("OK") { notificationStatus.errorMessage = nil }
        } message: {
            Text(notificationStatus.errorMessage ?? "")
        }
    }

    /// Routes the radial "+" menu to the shared Re_Call-style entry form, backed by the
    /// shared `reminderStore`. The output tabs stay separate; entry stays identical.
    @ViewBuilder
    private func reminderEntrySheet(for kind: MetadataEntryKind) -> some View {
        switch kind {
        case .reminder:
            ReminderFormView(initialKind: .reminder, existing: nil, existingTags: reminderStore.recentTags, onSaveAttempt: { reminderStore.save($0) }) { _ in
                navigationState.activeSection = .reminders
            }
        case .action:
            ReminderFormView(initialKind: .action, existing: nil, existingTags: reminderStore.recentTags, onSaveAttempt: { reminderStore.save($0) }) { _ in
                navigationState.activeSection = .actions
            }
        case .post:
            // Adam approved the Post mockup on the Reminder form path (2026-09-13: "That looks
            // good. Let's build that.") — Post is the fourth face of the same entry form.
            // Nothing posts on its own; saved entries land on the Social Media Posts page.
            ReminderFormView(initialKind: .post, existing: nil, existingTags: reminderStore.recentTags, onSaveAttempt: { reminderStore.save($0) }) { _ in
                opensPostsAfterComposer = true
            }
        case .calendar:
            ReminderFormView(initialKind: .event, existing: nil, existingTags: reminderStore.recentTags, onSaveAttempt: { reminderStore.save($0) }) { _ in
                navigationState.activeSection = .calendar
            }
        }
    }

    @ViewBuilder
    private func recoveredEntrySheet(_ draft: EntryRecoveryDraft) -> some View {
        switch draft.contents {
        case .reminder(let writing):
            ReminderFormView(initialKind: writing.entry.kind, connectionMode: writing.connectionMode,
                             existing: writing.original,
                             existingTags: writing.connectionMode ? connectionStore.recentTags : reminderStore.recentTags,
                             recoveryDraft: draft,
                             onSaveAttempt: { writing.connectionMode ? connectionStore.save($0) : reminderStore.save($0) },
                             onSave: { _ in })
        case .post(let writing):
            SocialPostFormView(existing: writing.original, recentAreas: postStore.recentAreas,
                               recoveryDraft: draft, onSave: { postStore.save($0) })
        case .story(let writing):
            StoryFormView(existing: writing.original, recoveryDraft: draft, onSave: { storyStore.save($0) })
        }
    }

    @ViewBuilder
    private var accountMenuButton: some View {
        VStack {
            HStack(spacing: 8) {
                Spacer()
                SavyAppearanceToggleButton(style: .onDarkHero)
                SavyAccountMenuButton(
                    onSignOut: onSignOut,
                    onOpenPersonalAuthorityReview: {
                        isPersonalAuthorityReviewPresented = true
                    },
                    appearance: .onDarkHero
                )
            }
            .padding(.horizontal, 16)
            Spacer()
        }
        .safeAreaPadding(.top, 10)
        .zIndex(20)
    }
}

private struct IsolatedUITestCandidateClient: CowboyCandidateSubmitting {
    func submit(_ payload: CowboyCandidateIntakePayload) async throws -> CowboyCandidateReceipt {
        throw URLError(.notConnectedToInternet)
    }
}

struct EditorialHomeView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @ObservedObject var leverageStore: LeverageDataStore
    @ObservedObject var reminderStore: ReminderStore
    @ObservedObject var postStore: SocialPostStore
    @ObservedObject var postCardOrder: PostCardOrderStore
    @ObservedObject var storyStore: StoryStore
    @ObservedObject var connectionStore: ConnectionStore
    @ObservedObject var connectionCardOrder: PostCardOrderStore
    let onSignOut: (() -> Void)?
    let onOpenPersonalAuthorityReview: () -> Void
    @State private var editingReminder: Reminder?
    @State private var editingConnectionEntry: ConnectionEntry?
    @State private var editingSocialPost: SocialPost?
    @State private var selectedPreviewLeverage: HomePreviewLeverageDestination?
    @StateObject private var sectionPinStore = HomeSectionPinStore()
    @State private var armedHomeCardID: String?
    @State private var selectedHomeCard: HomeLeverageCard?

    private var feedRows: [HomeFeedRow] {
        HomeFeedRow.rows(
            reminderStore: reminderStore,
            leverageStore: leverageStore,
            limit: 4
        )
    }
    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    header(topInset: proxy.safeAreaInsets.top)

                    VStack(alignment: .leading, spacing: 0) {
                        homeCarousel

                        Color.clear
                            .frame(height: RootHomeLayout.homeLandscapeRevealHeight)
                            .accessibilityHidden(true)

                        homeContentSections

                        if onSignOut != nil {
                            contentSourceBand
                                .background(SavyTheme.cardSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .padding(.horizontal, RootHomeLayout.horizontalPadding)
                                .padding(.top, 24)
                        }
                    }
                    .padding(.bottom, 40)
                    .frame(
                        maxWidth: .infinity,
                        minHeight: max(0, proxy.size.height + proxy.safeAreaInsets.top - RootHomeLayout.heroHeight),
                        alignment: .top
                    )
                    .background {
                        GeometryReader { landscape in
                            ZStack {
                                Image("HomeMountainLandscape")
                                    .resizable()
                                    .scaledToFill()
                                    .saturation(colorScheme == .dark ? 0.75 : 1.0)
                                    .frame(
                                        width: landscape.size.width,
                                        height: proxy.size.height + proxy.safeAreaInsets.top
                                    )
                                    .clipped()
                                if colorScheme == .dark {
                                    LinearGradient(
                                        stops: [
                                            .init(color: SavyTheme.deepNavy.opacity(0.62), location: 0),
                                            .init(color: SavyTheme.deepNavy.opacity(0.42), location: 0.45),
                                            .init(color: SavyTheme.deepNavy.opacity(0.74), location: 1),
                                        ],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    )
                                    .frame(
                                        width: landscape.size.width,
                                        height: proxy.size.height + proxy.safeAreaInsets.top
                                    )
                                }
                            }
                            // Keep the crop independent of saved card count. Once the
                            // header scrolls away, the landscape stays behind the cards.
                            .offset(y: max(0, -landscape.frame(in: .named("homeLandscapeScroll")).minY))
                        }
                        .clipped()
                        .savyFillsWidth()
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                    }
                }
            }
            .coordinateSpace(name: "homeLandscapeScroll")
            .accessibilityIdentifier("editorialHomeScroll")
            .savyHeaderOverscrollCapture("home")
            .onScrollPhaseChange { _, phase in
                if phase == .interacting, armedHomeCardID != nil {
                    withAnimation(.snappy) { armedHomeCardID = nil }
                }
            }
            .ignoresSafeArea(edges: .top)
            .refreshable {
                await leverageStore.refresh()
            }
            .task(id: "gateway-sync") {
                await leverageStore.refresh()
            }
        }
        .background(SavyTheme.deepNavy.ignoresSafeArea())
        .navigationDestination(item: $selectedHomeCard) { card in
            if let section = leverageStore.section(id: card.sectionID) {
                if section.id == "beliefs" {
                    ConnectionView(section: section, store: connectionStore, cardOrder: connectionCardOrder)
                } else if section.id == "news-channel" {
                    LeverageSectionView(section: section, postStore: postStore, storyStore: storyStore, reminderStore: reminderStore, postCardOrder: postCardOrder)
                } else {
                    LeverageSectionView(section: section)
                }
            }
        }
        .navigationDestination(item: $selectedPreviewLeverage) { destination in
            LeverageDetailView(section: destination.section, item: destination.item)
        }
        .sheet(item: $editingReminder) { reminder in
            ReminderFormView(existing: reminder, existingTags: reminderStore.recentTags, onSaveAttempt: { reminderStore.save($0) }) { _ in }
                .preferredColorScheme(colorScheme)
                .environment(\.colorScheme, colorScheme)
        }
        .sheet(item: $editingConnectionEntry) { entry in
            ReminderFormView(
                connectionMode: true,
                existing: entry.metadata,
                existingTags: connectionStore.recentTags,
                onSaveAttempt: { connectionStore.save($0) },
                onSave: { _ in }
            )
            .preferredColorScheme(colorScheme)
            .environment(\.colorScheme, colorScheme)
        }
        .sheet(item: $editingSocialPost) { post in
            SocialPostFormView(existing: post, recentAreas: postStore.recentAreas) { updated in
                postStore.save(updated)
            }
            .preferredColorScheme(colorScheme)
            .environment(\.colorScheme, colorScheme)
        }
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: SavyScreenCapture.openHomeSection)) { note in
            guard let sectionID = note.object as? String else { return }
            selectedHomeCard = HomeLeverageCard.referenceCards.first { $0.sectionID == sectionID }
        }
        #endif
    }

    private var contentSourceBand: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Circle()
                    .fill(leverageStore.isLiveContent
                        ? SavyTheme.adaptive(dark: 0xC2A887, light: 0x29B859)
                        : SavyTheme.adaptive(dark: 0xA82438, light: 0xDB731F))
                    .frame(width: 8, height: 8)

                Text(leverageStore.status)
                    .font(SavyTheme.readingLabel(13))
                    .foregroundStyle(leverageStore.isLiveContent ? SavyTheme.canvasHeading : SavyTheme.accent)

                if leverageStore.isLoading {
                    ProgressView()
                        .controlSize(.small)
                        .tint(SavyTheme.accent)
                }

                Spacer()
            }

            Text(leverageStore.statusDetail)
                .font(SavyTheme.readingBody(13))
                .foregroundStyle(SavyTheme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)

            Text("Capture: \(reminderStore.syncStatusLabel)")
                .font(SavyTheme.readingBody(13))
                .foregroundStyle(SavyTheme.secondaryText)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(leverageStore.isLiveContent
                    ? SavyTheme.adaptive(dark: 0x132740, light: 0x29B859, darkAlpha: 1, lightAlpha: 0.12)
                    : SavyTheme.adaptive(dark: 0x6E191B, light: 0xDB731F, darkAlpha: 0.35, lightAlpha: 0.14))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(SavyTheme.surfaceBorder, lineWidth: 1)
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(leverageStore.status). \(leverageStore.statusDetail)")
    }

    private func header(topInset: CGFloat) -> some View {
        HStack(alignment: .top, spacing: 0) {
            Text("SAVY")
                .font(SavyTypography.displaySerif(RootHomeLayout.heroWordmarkFontSize, weight: .bold))
                .foregroundStyle(SavyTheme.heroTitle)
                .lineLimit(1)
                .minimumScaleFactor(0.85)

            Spacer(minLength: 0)

            HStack(spacing: 8) {
                SavyAppearanceToggleButton(style: .onDarkHero)
                SavyAccountMenuButton(
                    onSignOut: onSignOut,
                    onOpenPersonalAuthorityReview: onOpenPersonalAuthorityReview
                )
            }
            .padding(.top, RootHomeLayout.accountMenuHeroWordmarkOffset)
        }
        .padding(.horizontal, RootHomeLayout.horizontalPadding)
        .padding(.top, topInset + RootHomeLayout.heroContentTopPadding)
        .frame(
            maxWidth: .infinity,
            minHeight: RootHomeLayout.heroHeight,
            maxHeight: RootHomeLayout.heroHeight,
            alignment: .topLeading
        )
        .background(SavyTheme.deepNavy)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(SavyTheme.crimson)
                .frame(height: RootHomeLayout.heroDividerHeight)
                .savyFillsWidth()
        }
    }

    private var homeCarousel: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 16) {
                ForEach(Array(feedRows.enumerated()), id: \.element.id) { index, entry in
                    switch entry.source {
                    case let .reminder(reminder):
                        let isLeadPinned = index == 0 && reminder.pinned
                        let cardBg = isLeadPinned ? SavyTheme.adaptive(dark: 0x820E28, light: 0xB00124) : Brand.card
                        let cardFg: Color = isLeadPinned ? SavyTheme.onCrimson : SavyTheme.canvasHeading
                        SavyEditableCardButton(cardTitle: .reminder(reminder, title: entry.title), enablesHoverClickToEdit: true, action: {
                            editingReminder = reminder
                        }) {
                            HomeFeedRowView(
                                entry: entry,
                                isPinned: reminder.pinned,
                                isLeadPinned: isLeadPinned
                            )
                        }
                        .buttonStyle(.plain)
                        .overlay(alignment: .topTrailing) {
                            SavyPinButton(
                                pinned: reminder.pinned,
                                cardBackground: cardBg,
                                unpinnedOutline: cardFg.opacity(0.72),
                                pinnedOutline: cardFg,
                                heading: entry.title,
                                accessibilityID: "homeCarouselPin-\(entry.id)",
                                action: {
                                    withAnimation(.snappy) { reminderStore.togglePin(reminder) }
                                }
                            )
                            .padding(.top, 6)
                            .padding(.trailing, 6)
                        }
                        .accessibilityIdentifier("greatestLeverageReminder")

                    case let .leverage(section, item):
                        let isPinned = section.id == "beliefs" && connectionStore.sourcePinned(
                            id: item.id,
                            defaultValue: section.items.prefix(2).contains { $0.id == item.id }
                        )
                        let isLeadPinned = index == 0 && isPinned
                        let cardBg = isLeadPinned ? SavyTheme.adaptive(dark: 0x820E28, light: 0xB00124) : Brand.card
                        let cardFg: Color = isLeadPinned ? SavyTheme.onCrimson : SavyTheme.canvasHeading
                        SavyEditableCardButton(cardTitle: .source(item), enablesHoverClickToEdit: true, action: {
                            selectedPreviewLeverage = HomePreviewLeverageDestination(section: section, item: item)
                        }) {
                            HomeFeedRowView(
                                entry: entry,
                                isPinned: isPinned,
                                isLeadPinned: isLeadPinned
                            )
                        }
                        .buttonStyle(.plain)
                        .overlay(alignment: .topTrailing) {
                            if section.id == "beliefs" {
                                SavyPinButton(
                                    pinned: isPinned,
                                    cardBackground: cardBg,
                                    unpinnedOutline: cardFg.opacity(0.72),
                                    pinnedOutline: cardFg,
                                    heading: item.title,
                                    accessibilityID: "homeCarouselPin-\(entry.id)",
                                    action: {
                                        let next = !isPinned
                                        withAnimation(.snappy) {
                                            _ = connectionStore.setSourcePinned(id: item.id, isPinned: next)
                                        }
                                    }
                                )
                                .padding(.top, 6)
                                .padding(.trailing, 6)
                            }
                        }
                        .accessibilityIdentifier("greatestLeverageEntry")

                    }
                }
            }
            .padding(.horizontal, RootHomeLayout.carouselHorizontalPadding)
            .padding(.top, RootHomeLayout.carouselTopPadding)
            .padding(.bottom, RootHomeLayout.carouselBottomPadding)
        }
        .accessibilityIdentifier("greatestLeverageCarousel")
    }

    private var usesWideSplitHomeRows: Bool {
        #if targetEnvironment(macCatalyst)
        return true
        #else
        return horizontalSizeClass == .regular
        #endif
    }

    private var homeContentSections: some View {
        let posts = SavedPost.displayed(store: postStore, reminderStore: reminderStore, cardOrder: postCardOrder)
        return VStack(alignment: .leading, spacing: 14) {
            ForEach(Array(sectionPinStore.orderedCards().enumerated()), id: \.element.id) { index, card in
                let isPinned = sectionPinStore.isPinned(card.sectionID)
                let colors = Self.homeBandCardColors(for: index, isPinned: isPinned)
                let section = leverageStore.section(id: card.sectionID)
                HomeSectionSplitRow(
                    card: card,
                    section: section,
                    posts: posts,
                    connectionStore: connectionStore,
                    connectionCardOrder: connectionCardOrder,
                    isPinned: isPinned,
                    isReordering: armedHomeCardID == card.sectionID,
                    usesWideLayout: usesWideSplitHomeRows,
                    colors: colors,
                    armedHomeCardID: $armedHomeCardID,
                    onTogglePin: {
                        withAnimation(.snappy) { sectionPinStore.toggle(card.sectionID) }
                    },
                    onOpenSection: { selectedHomeCard = card },
                    onMoveUp: { withAnimation(.snappy) { sectionPinStore.move(card.sectionID, direction: .up) } },
                    onMoveDown: { withAnimation(.snappy) { sectionPinStore.move(card.sectionID, direction: .down) } },
                    onOpenConnectionEntry: { editingConnectionEntry = $0 },
                    onOpenLeverageItem: { section, item in
                        selectedPreviewLeverage = HomePreviewLeverageDestination(section: section, item: item)
                    },
                    onOpenPost: { saved in
                        switch saved {
                        case .entry(let reminder): editingReminder = reminder
                        case .legacy(let post): editingSocialPost = post
                        }
                    }
                )
                .zIndex(armedHomeCardID == card.sectionID ? 1 : 0)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("homeContentSection-\(card.sectionID)")
                .accessibilityValue(isPinned ? "Pinned" : "Unpinned")
            }
        }
        .padding(.top, RootHomeLayout.homeBandTopPadding)
        .padding(.bottom, RootHomeLayout.homeBandBottomPadding)
        .padding(.horizontal, RootHomeLayout.homeBandHorizontalPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private static func homeBandCardColors(for index: Int, isPinned: Bool) -> HomeSectionRowPalette {
        if index == 0 {
            return HomeSectionRowPalette(
                bg: SavyTheme.adaptive(dark: 0x820E28, light: 0xB00124),
                fg: SavyTheme.onCrimson,
                accent: SavyTheme.onCrimson,
                pillBackground: SavyTheme.adaptive(dark: 0x670A1F, light: 0x8E011C),
                pillText: SavyTheme.adaptive(dark: 0xC2A887, light: 0xF0D9DC, darkAlpha: 0.92, lightAlpha: 1),
                divider: SavyTheme.onCrimson.opacity(0.22),
                nestedBg: SavyTheme.adaptive(dark: 0x5E081C, light: 0x7A0119),
                nestedBorder: SavyTheme.adaptive(dark: 0xA12642, light: 0xFFFFFF, darkAlpha: 0.75, lightAlpha: 0.14),
                nestedFg: SavyTheme.onCrimson,
                pinIconColor: SavyTheme.onCrimson.opacity(0.88),
                isDarkSurface: true,
                adaptsNestedToDark: true
            )
        }
        if isPinned {
            return HomeSectionRowPalette(
                bg: SavyTheme.adaptive(dark: 0x132740, light: 0xFFFFFF),
                fg: SavyTheme.adaptive(dark: 0xC2A887, light: 0x08172D),
                accent: SavyTheme.accent,
                pillBackground: SavyTheme.adaptive(dark: 0x1E3756, light: 0xEBEBEB),
                pillText: SavyTheme.adaptive(dark: 0xC2A887, light: 0x6E6E6E, darkAlpha: 0.80, lightAlpha: 1),
                divider: SavyTheme.adaptive(dark: 0x2C4363, light: 0x08172D, darkAlpha: 1, lightAlpha: 0.12),
                nestedBg: SavyTheme.adaptive(dark: 0x1D3554, light: 0xDFDBD3),
                nestedBorder: SavyTheme.adaptive(dark: 0x2C4363, light: 0xFFFFFF, darkAlpha: 1, lightAlpha: 0.16),
                nestedFg: SavyTheme.adaptive(dark: 0xC2A887, light: 0x08172D),
                pinIconColor: SavyTheme.adaptive(dark: 0xA82438, light: 0xB00124),
                isDarkSurface: false,
                adaptsNestedToDark: true
            )
        }
        return HomeSectionRowPalette(
            bg: SavyTheme.adaptive(dark: 0x171715, light: 0xCCB394),
            fg: SavyTheme.adaptive(dark: 0xC2A887, light: 0x08172D),
            accent: SavyTheme.adaptive(dark: 0xA82438, light: 0xE60E44),
            pillBackground: SavyTheme.adaptive(dark: 0x24211D, light: 0xB89F7F),
            pillText: SavyTheme.adaptive(dark: 0x9A876E, light: 0x3D3731),
            divider: SavyTheme.adaptive(dark: 0x7D6B56, light: 0x08172D, darkAlpha: 0.35, lightAlpha: 0.16),
            nestedBg: SavyTheme.adaptive(dark: 0x0E1624, light: 0xA98F6E),
            nestedBorder: SavyTheme.adaptive(dark: 0x7D6B56, light: 0xFFFFFF, darkAlpha: 0.35, lightAlpha: 0.14),
            nestedFg: SavyTheme.adaptive(dark: 0xC2A887, light: 0x08172D),
            pinIconColor: SavyTheme.adaptive(dark: 0x9A876E, light: 0x08172D, darkAlpha: 0.85, lightAlpha: 0.6),
            isDarkSurface: false,
            adaptsNestedToDark: true
        )
    }

}

struct HomeFeedRow: Identifiable {
    enum Source {
        case reminder(Reminder)
        case leverage(section: LeverageSection, item: LeverageItem)
    }

    let id: String
    let title: String
    let source: Source

    @MainActor
    static func rows(
        reminderStore: ReminderStore,
        leverageStore: LeverageDataStore,
        limit: Int = 4
    ) -> [HomeFeedRow] {
        var rows: [HomeFeedRow] = []

        // Adam, 2026-11-10: "B." The choice offered was to keep four cards with the newest pin
        // first. A pinned entry with no place in the order yet was pinned after the last
        // ordering, so it leads, newest first.
        let pinned = reminderStore.pinnedFeed
        let newestPins = pinned.filter { $0.upNextOrder == nil }.sorted { $0.createdAt > $1.createdAt }
        let orderedPins = newestPins + pinned.filter { $0.upNextOrder != nil }
        for reminder in orderedPins.prefix(limit) {
            rows.append(
                HomeFeedRow(
                    id: reminder.id.uuidString,
                    // Adam, 2026-10-15: the Theme entry reads first on the main page cards,
                    // never the delegation entry or the question itself.
                    title: reminder.firstThemeAnswer ?? (reminder.title.isEmpty ? reminder.kind.label : reminder.title),
                    source: .reminder(reminder)
                )
            )
        }

        if rows.count < limit {
            for item in leverageStore.greatestLeverageItems(limit: limit - rows.count) {
                guard let section = leverageStore.sections.first(where: { section in
                    section.items.contains(where: { $0.id == item.id })
                }) else { continue }
                rows.append(
                    HomeFeedRow(
                        id: item.id,
                        title: item.title,
                        source: .leverage(section: section, item: item)
                    )
                )
            }
        }

        return rows
    }
}

private struct HomeFeedRowView: View {
    @Environment(\.isEditingSavyCardTitle) private var isEditingTitle
    let entry: HomeFeedRow
    let isPinned: Bool
    var isLeadPinned: Bool = false

    private var cardBg: Color {
        isLeadPinned ? SavyTheme.adaptive(dark: 0x820E28, light: 0xB00124) : Brand.card
    }
    private var cardFg: Color { isLeadPinned ? SavyTheme.onCrimson : SavyTheme.canvasHeading }
    private var cardAccent: Color { isLeadPinned ? SavyTheme.onCrimson : SavyTheme.accent }
    private var cardBorder: Color {
        isLeadPinned
            ? SavyTheme.adaptive(dark: 0xA12642, light: 0xFFFFFF, darkAlpha: 1, lightAlpha: 0.08)
            : SavyTheme.adaptive(dark: 0x2C4363, light: 0xFFFFFF, darkAlpha: 1, lightAlpha: 0.08)
    }
    private var pillStyle: SavyCarouselPillStyle { isLeadPinned ? .darkRed : .cream }

    var body: some View {
        Group {
            switch entry.source {
            case let .reminder(reminder):
                SavyReminderBandCard(
                    reminder: reminder,
                    bg: cardBg,
                    fg: cardFg,
                    accent: cardAccent,
                    border: cardBorder,
                    title: entry.title,
                    detail: isPinned ? .full : .minimal,
                    showsSchedule: false,
                    showsCompleteMetadata: false,
                    previewHeight: isPinned ? RootHomeLayout.carouselCardHeight : nil,
                    carouselDetails: SavyCarouselDetail.values(for: reminder),
                    carouselPillStyle: pillStyle,
                    showsPinIcon: isLeadPinned
                )
            case let .leverage(_, item):
                SavyBandCard(
                    bg: cardBg,
                    fg: cardFg,
                    accent: cardAccent,
                    title: item.title,
                    signalText: "",
                    secondaryText: "",
                    detail: isPinned ? .full : .minimal,
                    isCompact: !isPinned,
                    border: cardBorder,
                    expandsContent: isPinned,
                    previewHeight: isPinned ? RootHomeLayout.carouselCardHeight : nil,
                    carouselDetails: [],
                    carouselPillStyle: pillStyle,
                    showsPinIcon: isLeadPinned,
                    cardTitle: .source(item)
                )
            }
        }
        .frame(width: RootHomeLayout.carouselCardWidth, alignment: .topLeading)
        .accessibilityElement(children: isEditingTitle ? .contain : .combine)
        .accessibilityIdentifier("homeCarouselCard-\(entry.id)")
    }
}

struct HomePinnedEntry: Identifiable {
    let id: String
    let title: String
    let alignment: Alignment

    static let referenceRows: [HomePinnedEntry] = [
        HomePinnedEntry(id: "top-pinned-entry", title: "Top Pinned entry", alignment: .leading),
        HomePinnedEntry(id: "second-top-pinned-entry", title: "2nd top Pinned entry", alignment: .center)
    ]
}

private struct HomePinnedEntryRow: View {
    let entry: HomePinnedEntry

    var body: some View {
        Text(entry.title)
            .font(.system(
                size: RootHomeLayout.pinnedEntryFontSize,
                weight: .regular,
                design: .serif
            ))
            .foregroundStyle(SavyTheme.ink)
            .lineLimit(1)
            .minimumScaleFactor(0.74)
            .frame(
                maxWidth: .infinity,
                minHeight: RootHomeLayout.pinnedEntryRowHeight,
                alignment: entry.alignment
            )
            .padding(.leading, entry.alignment == .leading ? 11 : 0)
            .background(SavyTheme.pinnedEntry)
            .overlay(alignment: .top) {
                Rectangle()
                    .fill(SavyTheme.adaptive(dark: 0x2C4363, light: 0xFFFFFF, darkAlpha: 0.65, lightAlpha: 0.72))
                    .frame(height: 1)
            }
            .padding(.trailing, RootHomeLayout.pinnedEntryTrailingInset)
    }
}

struct HomeLeverageCard: Identifiable, Hashable {
    let id: String
    let sectionID: String
    let eyebrow: String
    let title: String

    static let referenceCards: [HomeLeverageCard] = [
        HomeLeverageCard(id: "beliefs", sectionID: "beliefs", eyebrow: "CONNECTION", title: "Connection"),
        HomeLeverageCard(id: "ontology", sectionID: "ontology", eyebrow: "ONTOLOGY", title: "Adam's Ontology"),
        HomeLeverageCard(id: "essays", sectionID: "field-essays", eyebrow: "FIELD ESSAYS", title: "Field Essays"),
        HomeLeverageCard(id: "news", sectionID: "news-channel", eyebrow: LeverageContent.newsChannel.eyebrow, title: LeverageContent.newsChannel.title)
    ]
}

/// Home destinations pin independently and retain their order within each pin group.
@MainActor
final class HomeSectionPinStore: ObservableObject {
    /// The original single-pin key remains readable for existing installations.
    static let defaultsKey = "savy.homePinnedSectionID"
    static let pinnedIDsDefaultsKey = "savy.homePinnedSectionIDs"
    static let orderDefaultsKey = "savy.homeSectionOrder"
    static let defaultPinnedSectionID = "news-channel"

    @Published private(set) var pinnedSectionIDs: Set<String>
    @Published private(set) var sectionOrder: [String]
    private let defaults: UserDefaults
    private var syncObserver: AnyCancellable?

    init(defaults: UserDefaults? = nil) {
        let defaults = defaults ?? SavyCardPreferences.defaults
        self.defaults = defaults
        sectionOrder = defaults.stringArray(forKey: Self.orderDefaultsKey) ?? []
        if let saved = defaults.stringArray(forKey: Self.pinnedIDsDefaultsKey) {
            pinnedSectionIDs = Set(saved)
        } else {
            let previous = defaults.string(forKey: Self.defaultsKey)
            if let previous, HomeLeverageCard.referenceCards.contains(where: { $0.sectionID == previous }) {
                pinnedSectionIDs = [previous]
            } else {
                pinnedSectionIDs = previous == nil ? [Self.defaultPinnedSectionID] : []
            }
            defaults.set(pinnedSectionIDs.sorted(), forKey: Self.pinnedIDsDefaultsKey)
        }
        syncObserver = NotificationCenter.default.publisher(for: SavyCardPreferences.didApplySync)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated { self?.reloadFromDefaults() }
            }
    }

    private func reloadFromDefaults() {
        let order = defaults.stringArray(forKey: Self.orderDefaultsKey) ?? []
        if order != sectionOrder { sectionOrder = order }
        if let saved = defaults.stringArray(forKey: Self.pinnedIDsDefaultsKey), Set(saved) != pinnedSectionIDs {
            pinnedSectionIDs = Set(saved)
        }
    }

    func isPinned(_ sectionID: String) -> Bool {
        pinnedSectionIDs.contains(sectionID)
    }

    func pin(_ sectionID: String) {
        guard pinnedSectionIDs.insert(sectionID).inserted else { return }
        defaults.set(pinnedSectionIDs.sorted(), forKey: Self.pinnedIDsDefaultsKey)
        moveToFrontOfPinGroup(sectionID)
    }

    func unpin(_ sectionID: String) {
        guard pinnedSectionIDs.remove(sectionID) != nil else { return }
        defaults.set(pinnedSectionIDs.sorted(), forKey: Self.pinnedIDsDefaultsKey)
        moveToFrontOfPinGroup(sectionID)
    }

    func toggle(_ sectionID: String) {
        if isPinned(sectionID) {
            unpin(sectionID)
        } else {
            pin(sectionID)
        }
    }

    func orderedCards() -> [HomeLeverageCard] {
        let reference = HomeLeverageCard.referenceCards
        var seen = Set<String>()
        let cards = (sectionOrder + reference.map(\.sectionID))
            .filter { seen.insert($0).inserted }
            .compactMap { id in reference.first { $0.sectionID == id } }
        return cards.filter { isPinned($0.sectionID) } + cards.filter { !isPinned($0.sectionID) }
    }

    private func moveToFrontOfPinGroup(_ sectionID: String) {
        var order = orderedCards().map(\.sectionID)
        guard order.contains(sectionID) else { return }
        order.removeAll { $0 == sectionID }
        let insertion = isPinned(sectionID) ? 0 : order.prefix { isPinned($0) }.count
        order.insert(sectionID, at: insertion)
        let visibleIDs = Set(order)
        sectionOrder = order + sectionOrder.filter { !visibleIDs.contains($0) }
        defaults.set(sectionOrder, forKey: Self.orderDefaultsKey)
    }

    /// Move one visible position without crossing the pinned/unpinned boundary.
    func move(_ sectionID: String, direction: ReminderStore.UpNextMoveDirection) {
        var cards = orderedCards()
        guard let index = cards.firstIndex(where: { $0.sectionID == sectionID }) else { return }
        let target = direction == .up ? index - 1 : index + 1
        guard cards.indices.contains(target),
              isPinned(cards[target].sectionID) == isPinned(sectionID) else { return }
        cards.swapAt(index, target)
        sectionOrder = cards.map(\.sectionID)
        defaults.set(sectionOrder, forKey: Self.orderDefaultsKey)
    }
}

private struct HomePreviewLeverageDestination: Identifiable, Hashable {
    let section: LeverageSection
    let item: LeverageItem
    var id: String { "\(section.id)::\(item.id)" }

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

private struct HomeSectionRowPalette {
    let bg: Color
    let fg: Color
    let accent: Color
    let pillBackground: Color
    let pillText: Color
    let divider: Color
    let nestedBg: Color
    let nestedBorder: Color
    let nestedFg: Color
    let pinIconColor: Color
    let isDarkSurface: Bool
    let adaptsNestedToDark: Bool
}

private enum HomeConnectionItem: Identifiable {
    case entry(ConnectionEntry)
    case source(LeverageItem)

    var id: String {
        switch self {
        case .entry(let entry): "entry-\(entry.id.uuidString)"
        case .source(let item): "source-\(item.id)"
        }
    }

    var title: String {
        switch self {
        case .entry(let entry): entry.preview.title
        case .source(let item): item.title
        }
    }

    var detail: String? {
        switch self {
        case .entry(let entry): entry.preview.detail
        case .source(let item): item.summary.isEmpty ? nil : item.summary
        }
    }

    var badgeText: String {
        switch self {
        case .entry(let entry): entry.metadata.pinned ? "Pinned" : "Connection"
        case .source(let item): item.kicker.isEmpty ? "Connection" : item.kicker
        }
    }

    var cardTitle: SavyCardTitle {
        switch self {
        case .entry(let entry): .connection(entry)
        case .source(let item): .source(item)
        }
    }
}

private struct HomeSectionSplitRow: View {
    let card: HomeLeverageCard
    let section: LeverageSection?
    let posts: [SavedPost]
    @ObservedObject var connectionStore: ConnectionStore
    @ObservedObject var connectionCardOrder: PostCardOrderStore
    let isPinned: Bool
    let isReordering: Bool
    let usesWideLayout: Bool
    let colors: HomeSectionRowPalette
    @Binding var armedHomeCardID: String?
    let onTogglePin: () -> Void
    let onOpenSection: () -> Void
    let onMoveUp: () -> Void
    let onMoveDown: () -> Void
    let onOpenConnectionEntry: (ConnectionEntry) -> Void
    let onOpenLeverageItem: (LeverageSection, LeverageItem) -> Void
    let onOpenPost: (SavedPost) -> Void

    private var visibleSectionItems: [LeverageItem] {
        let items = section?.items ?? []
        return card.sectionID == "beliefs"
            ? items.filter { !connectionStore.hiddenSourceIDs.contains($0.id) }
            : items
    }

    private var orderedConnections: [HomeConnectionItem] {
        guard card.sectionID == "beliefs" else { return [] }
        let items = visibleSectionItems
        let defaults: [HomeConnectionItem] =
            connectionStore.entries.map(HomeConnectionItem.entry)
            + items.map(HomeConnectionItem.source)
        let pinnedIDs = Set(defaults.filter { item in
            switch item {
            case .entry(let entry): return entry.metadata.pinned
            case .source(let source):
                return connectionStore.sourcePinned(
                    id: source.id,
                    defaultValue: items.prefix(2).contains { $0.id == source.id }
                )
            }
        }.map(\.id))
        let byID = Dictionary(uniqueKeysWithValues: defaults.map { ($0.id, $0) })
        return connectionCardOrder
            .orderedIDs(defaultOrder: defaults.map(\.id), pinnedIDs: pinnedIDs)
            .compactMap { byID[$0] }
    }

    private var countText: String {
        switch card.sectionID {
        case "news-channel":
            return "\(posts.count) / 50 saved posts"
        case "beliefs":
            return "\(orderedConnections.count) items"
        case "ontology":
            return "Live graph"
        case "field-essays":
            let count = visibleSectionItems.count
            return count == 1 ? "1 essay" : "\(count) essays"
        default:
            return "\(visibleSectionItems.count) items"
        }
    }

    private var openCue: String {
        switch card.sectionID {
        case "ontology": return "Explore"
        case "field-essays": return "Read"
        default: return "All"
        }
    }

    private var featuredEyebrow: String? {
        switch card.sectionID {
        case "beliefs":
            return orderedConnections.isEmpty ? nil : "TOP PINNED"
        case "news-channel":
            guard let first = posts.first else { return nil }
            if let num = first.postNumber { return "TOP PINNED · #\(num)" }
            return "TOP PINNED"
        default:
            return nil
        }
    }

    private var featuredCardTitle: SavyCardTitle? {
        switch card.sectionID {
        case "beliefs":
            return orderedConnections.first?.cardTitle
        case "news-channel":
            guard let first = posts.first else { return nil }
            switch first {
            case .entry(let reminder): return .reminder(reminder, title: first.preview.title)
            case .legacy(let post): return .post(post)
            }
        case "ontology":
            return visibleSectionItems.first.map { .source($0) }
        case "field-essays":
            return nil
        default:
            return visibleSectionItems.first.map { .source($0) }
        }
    }

    private var featuredTitle: String? {
        switch card.sectionID {
        case "beliefs":
            return orderedConnections.first?.title
        case "news-channel":
            return posts.first?.preview.title
        case "ontology":
            return visibleSectionItems.first?.title ?? "13 categories · 4,873 extractions"
        case "field-essays":
            return nil
        default:
            return visibleSectionItems.first?.title
        }
    }

    private var featuredDetail: String? {
        switch card.sectionID {
        case "beliefs":
            return orderedConnections.first?.detail ?? section?.summary
        case "news-channel":
            return posts.first?.preview.detail
        case "ontology":
            let highlights = visibleSectionItems.dropFirst().prefix(3).map(\.title)
            return highlights.isEmpty ? section?.summary : highlights.joined(separator: ". ") + "."
        case "field-essays":
            return section?.summary
        default:
            return section?.summary
        }
    }

    var body: some View {
        Group {
            if usesWideLayout {
                HStack(alignment: .top, spacing: 0) {
                    anchorColumn
                        .frame(width: 268, alignment: .topLeading)

                    previewArea
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 13)
                        .background(SavyTheme.deepNavy)
                }
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    anchorColumn
                    if showsCompactPreview {
                        previewArea
                            .padding(.horizontal, 12)
                            .padding(.vertical, 12)
                            .background(SavyTheme.deepNavy)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SavyTheme.deepNavy)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(SavyTheme.adaptive(dark: 0x2C4363, light: 0xFFFFFF, darkAlpha: 0.85, lightAlpha: 0.12), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.28), radius: 10, y: 4)
    }

    private var showsCompactPreview: Bool {
        if card.sectionID == "ontology" { return true }
        return isPinned
    }

    private var anchorColumn: some View {
        SavyUpNextCardRow(
            reminderId: card.sectionID,
            armedId: $armedHomeCardID,
            actions: [
                SavySwipeAction(title: isPinned ? "Unpin" : "Pin", icon: "pin", bg: Brand.tileBlue) {
                    onTogglePin()
                },
            ],
            onTap: onOpenSection,
            onMoveUp: onMoveUp,
            onMoveDown: onMoveDown,
            gestureAccessibilityIdentifier: "homeReorder-\(card.sectionID)",
            cardTitle: featuredCardTitle,
            enablesHoverClickToEdit: featuredCardTitle != nil,
            pinControl: SavyPinConfig(
                pinned: isPinned,
                cardBackground: colors.bg,
                unpinnedOutline: colors.fg.opacity(0.72),
                pinnedOutline: colors.fg,
                heading: card.title,
                accessibilityID: "homeSectionPin-\(card.sectionID)",
                action: onTogglePin
            )
        ) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: 8) {
                    Text(card.title)
                        .accessibilityIdentifier("homeCardTitle-\(card.sectionID)")
                        .font(SavyTypography.displaySerif(25, weight: .regular))
                        .foregroundStyle(colors.fg)
                        .tint(colors.fg)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)

                    Spacer(minLength: 4)
                }
                .padding(.trailing, 28)

                Rectangle()
                    .fill(colors.accent)
                    .frame(width: 32, height: 2)
                    .padding(.top, 6)

                if let eyebrow = featuredEyebrow, (usesWideLayout || isPinned) {
                    Text(eyebrow)
                        .font(.system(size: 10, weight: .bold))
                        .tracking(0.8)
                        .foregroundStyle(colors.fg.opacity(0.72))
                        .padding(.top, 10)
                }

                if let featuredTitle, !featuredTitle.isEmpty, (usesWideLayout || isPinned) {
                    Group {
                        if let featuredCardTitle {
                            SavyCardTitleText(
                                card: featuredCardTitle,
                                fallback: featuredTitle,
                                accessibilityIdentifier: "homeFeaturedTitle-\(card.sectionID)"
                            )
                            .environment(\.savyCardTitleCuePosition, .aboveTrailing)
                        } else {
                            Text(featuredTitle)
                        }
                    }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(colors.fg)
                    .tint(colors.fg)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, featuredEyebrow == nil ? 10 : 3)
                }

                if let featuredDetail, !featuredDetail.isEmpty, (usesWideLayout || isPinned) {
                    Text(featuredDetail)
                        .font(.system(size: 12, weight: .regular))
                        .foregroundStyle(colors.fg.opacity(0.80))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 4)
                }

                if usesWideLayout {
                    Spacer(minLength: 12)
                }

                HStack(spacing: 8) {
                    Text(countText)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(colors.pillText)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(colors.pillBackground, in: Capsule())
                        .accessibilityIdentifier("homeCardDetail-count")

                    Spacer(minLength: 4)

                    HStack(spacing: 2) {
                        Text(openCue)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(colors.fg.opacity(0.66))
                }
                .padding(.top, usesWideLayout ? 8 : 10)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, minHeight: usesWideLayout ? 182 : (isReordering ? 94 : nil), alignment: .topLeading)
            .background(colors.bg)
        }
    }

    @ViewBuilder
    private var previewArea: some View {
        switch card.sectionID {
        case "beliefs":
            connectionPreviewStrip
        case "news-channel":
            socialPreviewStrip
        case "ontology":
            ontologyPreviewArea
        case "field-essays":
            fieldEssaysPreviewStrip
        default:
            EmptyView()
        }
    }

    private var connectionPreviewStrip: some View {
        let remaining = Array(orderedConnections.dropFirst())
        let displayItems = remaining.isEmpty ? orderedConnections : remaining
        let panes: [HomeWindowPaneItem] = displayItems.prefix(18).map { item in
            HomeWindowPaneItem(
                id: item.id,
                cardTitle: item.cardTitle,
                fallbackTitle: item.title,
                subtitle: item.detail,
                accessibilityID: "homePreview-connection-\(item.id)"
            ) {
                switch item {
                case .entry(let entry):
                    onOpenConnectionEntry(entry)
                case .source(let leverageItem):
                    if let section { onOpenLeverageItem(section, leverageItem) }
                }
            }
        }
        return HomeWindowPaneFrame(
            panes: panes,
            colors: colors,
            columns: usesWideLayout ? 3 : 2,
            usesWideLayout: usesWideLayout
        )
    }

    private var socialPreviewStrip: some View {
        let remaining = Array(posts.dropFirst())
        let displayPosts = remaining.isEmpty ? posts : remaining
        let panes: [HomeWindowPaneItem] = displayPosts.prefix(18).map { saved in
            let cardTitle: SavyCardTitle = {
                switch saved {
                case .entry(let reminder): return .reminder(reminder, title: saved.preview.title)
                case .legacy(let post): return .post(post)
                }
            }()
            let prefix = saved.postNumber.map { "#\($0) · " } ?? ""
            let line = saved.preview.detail ?? socialFooter(for: saved)
            return HomeWindowPaneItem(
                id: saved.id,
                cardTitle: cardTitle,
                fallbackTitle: saved.preview.title,
                subtitle: prefix + line,
                accessibilityID: "homePreview-social-\(saved.id)"
            ) {
                onOpenPost(saved)
            }
        }
        return HomeWindowPaneFrame(
            panes: panes,
            colors: colors,
            columns: usesWideLayout ? 3 : 2,
            usesWideLayout: usesWideLayout
        )
    }

    @ViewBuilder
    private var ontologyPreviewArea: some View {
        let panes: [HomeWindowPaneItem] = visibleSectionItems.prefix(6).map { item in
            HomeWindowPaneItem(
                id: item.id,
                cardTitle: .source(item),
                fallbackTitle: item.title,
                subtitle: item.summary,
                accessibilityID: "homePreview-ontology-\(item.id)"
            ) {
                if let section { onOpenLeverageItem(section, item) }
            }
        }
        if usesWideLayout {
            HStack(alignment: .top, spacing: 10) {
                SavyOntologyNetworkPreview(
                    colors: colors,
                    onOpenSection: onOpenSection
                )
                .frame(width: 252, height: 156)

                HomeWindowPaneFrame(
                    panes: panes,
                    colors: colors,
                    columns: 2,
                    usesWideLayout: true
                )
            }
        } else {
            SavyOntologyNetworkPreview(
                colors: colors,
                onOpenSection: onOpenSection
            )
            .frame(height: 156)
        }
    }

    private var fieldEssaysPreviewStrip: some View {
        let panes: [HomeWindowPaneItem] = visibleSectionItems.prefix(12).map { essay in
            HomeWindowPaneItem(
                id: essay.id,
                cardTitle: .source(essay),
                fallbackTitle: essay.title,
                subtitle: essay.summary,
                accessibilityID: "homePreview-essay-\(essay.id)"
            ) {
                if let section { onOpenLeverageItem(section, essay) }
            }
        }
        return HomeWindowPaneFrame(
            panes: panes,
            colors: colors,
            columns: usesWideLayout ? 3 : 2,
            usesWideLayout: usesWideLayout
        )
    }

    private func socialFooter(for saved: SavedPost) -> String {
        switch saved {
        case .legacy(let post):
            return post.status.label
        case .entry(let reminder):
            return reminder.status == .completed ? "Posted" : "Draft"
        }
    }
}

private struct HomeWindowPaneItem: Identifiable {
    let id: String
    let cardTitle: SavyCardTitle
    let fallbackTitle: String
    let subtitle: String?
    let accessibilityID: String
    let action: () -> Void
}

/// Six-pane (3×2) or four-pane (2×2) window frame divided down the horizontal center
/// so secondary previews stay recessed and subordinate to the prominent left pinned anchor.
private struct HomeWindowPaneFrame: View {
    let panes: [HomeWindowPaneItem]
    let colors: HomeSectionRowPalette
    let columns: Int
    let usesWideLayout: Bool

    private var pageCapacity: Int { columns * 2 }

    private var pages: [[HomeWindowPaneItem]] {
        guard !panes.isEmpty else { return [[]] }
        var result: [[HomeWindowPaneItem]] = []
        var idx = 0
        while idx < panes.count {
            let end = min(idx + pageCapacity, panes.count)
            result.append(Array(panes[idx..<end]))
            idx = end
        }
        return result
    }

    private var paneHeight: CGFloat { usesWideLayout ? 74 : 64 }
    private let paneSpacing: CGFloat = 8

    var body: some View {
        GeometryReader { geo in
            let frameWidth = max(240, geo.size.width)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(Array(pages.enumerated()), id: \.offset) { _, page in
                        windowPage(page, totalWidth: frameWidth)
                    }
                }
            }
        }
        .frame(height: paneHeight * 2 + paneSpacing)
    }

    private func windowPage(_ items: [HomeWindowPaneItem], totalWidth: CGFloat) -> some View {
        let topRow = Array(items.prefix(columns))
        let bottomRow = items.count > columns ? Array(items.dropFirst(columns).prefix(columns)) : []
        return VStack(spacing: paneSpacing) {
            paneRow(topRow)
            paneRow(bottomRow)
        }
        .frame(width: totalWidth, height: paneHeight * 2 + paneSpacing)
    }

    private func paneRow(_ rowItems: [HomeWindowPaneItem]) -> some View {
        HStack(spacing: paneSpacing) {
            ForEach(0..<columns, id: \.self) { col in
                if col < rowItems.count {
                    let item = rowItems[col]
                    HomeWindowPaneCell(item: item, colors: colors, height: paneHeight)
                } else {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(SavyTheme.adaptive(dark: 0x132740, light: 0xFFFFFF, darkAlpha: 0.55, lightAlpha: 0.08))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .stroke(SavyTheme.adaptive(dark: 0x2C4363, light: 0xFFFFFF, darkAlpha: 0.45, lightAlpha: 0.06), lineWidth: 1)
                        )
                        .frame(maxWidth: .infinity, minHeight: paneHeight, maxHeight: paneHeight)
                }
            }
        }
    }
}

private struct HomeWindowPaneCell: View {
    let item: HomeWindowPaneItem
    let colors: HomeSectionRowPalette
    let height: CGFloat

    var body: some View {
        SavyEditableCardButton(cardTitle: item.cardTitle, enablesHoverClickToEdit: true, action: item.action) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .center, spacing: 4) {
                    SavyCardTitleText(
                        card: item.cardTitle,
                        fallback: item.fallbackTitle
                    )
                    .environment(\.savyCardTitleCuePosition, .trailing)
                    .environment(\.isCompactSavyCardTitle, true)
                    .font(SavyTypography.displaySerif(15.5, weight: .regular))
                    .foregroundStyle(colors.nestedFg)
                    .tint(colors.nestedFg)
                    .lineLimit(1)
                    .truncationMode(.tail)

                    Spacer(minLength: 2)

                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(colors.nestedFg.opacity(0.45))
                        .accessibilityHidden(true)
                }

                if let subtitle = item.subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 11.5, weight: .regular))
                        .foregroundStyle(colors.nestedFg.opacity(0.76))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: height, maxHeight: height, alignment: .leading)
            .background(colors.nestedBg, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(colors.nestedBorder, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .accessibilityIdentifier(item.accessibilityID)
    }
}

/// Native SwiftUI port of Adam's 13-category Ontology Network graph from todiefor.app/ontology.
/// Sits on a recessed tone matching its parent row so it stays calm and never steals focus
/// from the pinned anchor on the left.
private struct SavyOntologyNetworkPreview: View {
    struct Node: Identifiable {
        let id: String
        let label: String
        let iconName: String
        /// Normalized position (0...1) matched to the settled force-graph clusters on todiefor.app/ontology.
        let nx: CGFloat
        let ny: CGFloat
        let size: CGFloat
    }

    struct Edge: Identifiable {
        enum Kind { case positive, negative, lagged }
        let id: String
        let a: String
        let b: String
        let strength: CGFloat
        let kind: Kind
    }

    @Environment(\.colorScheme) private var colorScheme
    let colors: HomeSectionRowPalette
    let onOpenSection: () -> Void
    @State private var selectedNodeID: String?

    private var usesDarkNestedPalette: Bool {
        colors.isDarkSurface || (colors.adaptsNestedToDark && colorScheme == .dark)
    }

    private var riseTogether: Color { usesDarkNestedPalette ? Color(hex: 0x6E9A7E) : Color(hex: 0x2D5A3F) }
    private var tradeOff: Color { usesDarkNestedPalette ? Color(hex: 0xC2A887) : Color(hex: 0x6E5539) }
    private var predicts: Color { usesDarkNestedPalette ? Color(hex: 0xA83A4A) : Color(hex: 0x8C2A2A) }

    private static let nodes: [Node] = [
        Node(id: "purchase", label: "Purchase", iconName: "OntologyIcon-purchase", nx: 0.14, ny: 0.25, size: 22),
        Node(id: "learning", label: "Learning", iconName: "OntologyIcon-learning", nx: 0.12, ny: 0.68, size: 20),
        Node(id: "health", label: "Health", iconName: "OntologyIcon-health", nx: 0.34, ny: 0.24, size: 23),
        Node(id: "entertainment", label: "Entertainment", iconName: "OntologyIcon-entertainment", nx: 0.51, ny: 0.24, size: 18),
        Node(id: "exercise", label: "Exercise", iconName: "OntologyIcon-exercise", nx: 0.67, ny: 0.17, size: 25),
        Node(id: "sleep", label: "Sleep", iconName: "OntologyIcon-sleep", nx: 0.85, ny: 0.33, size: 24),
        Node(id: "nutrition", label: "Nutrition", iconName: "OntologyIcon-nutrition", nx: 0.60, ny: 0.44, size: 23),
        Node(id: "social", label: "Social", iconName: "OntologyIcon-social", nx: 0.31, ny: 0.54, size: 22),
        Node(id: "ambition", label: "Ambition", iconName: "OntologyIcon-ambition", nx: 0.48, ny: 0.63, size: 23),
        Node(id: "belief", label: "Belief", iconName: "OntologyIcon-belief", nx: 0.67, ny: 0.62, size: 21),
        Node(id: "work", label: "Work", iconName: "OntologyIcon-work", nx: 0.38, ny: 0.83, size: 22),
        Node(id: "affect", label: "Affect", iconName: "OntologyIcon-affect", nx: 0.56, ny: 0.84, size: 21),
        Node(id: "insight", label: "Insight", iconName: "OntologyIcon-insight", nx: 0.75, ny: 0.82, size: 22),
    ]

    private static let edges: [Edge] = [
        Edge(id: "affect-insight", a: "affect", b: "insight", strength: 0.941, kind: .positive),
        Edge(id: "exercise-sleep", a: "exercise", b: "sleep", strength: 0.936, kind: .positive),
        Edge(id: "belief-insight", a: "belief", b: "insight", strength: 0.918, kind: .positive),
        Edge(id: "affect-belief", a: "affect", b: "belief", strength: 0.911, kind: .positive),
        Edge(id: "ambition-belief", a: "ambition", b: "belief", strength: 0.874, kind: .positive),
        Edge(id: "affect-ambition", a: "affect", b: "ambition", strength: 0.856, kind: .positive),
        Edge(id: "ambition-insight", a: "ambition", b: "insight", strength: 0.846, kind: .positive),
        Edge(id: "exercise-nutrition", a: "exercise", b: "nutrition", strength: 0.833, kind: .positive),
        Edge(id: "ambition-work", a: "ambition", b: "work", strength: 0.830, kind: .positive),
        Edge(id: "affect-work", a: "affect", b: "work", strength: 0.795, kind: .positive),
        Edge(id: "belief-work", a: "belief", b: "work", strength: 0.794, kind: .positive),
        Edge(id: "nutrition-sleep", a: "nutrition", b: "sleep", strength: 0.763, kind: .positive),
        Edge(id: "insight-work", a: "insight", b: "work", strength: 0.758, kind: .positive),
        Edge(id: "social-work", a: "social", b: "work", strength: 0.623, kind: .positive),
        Edge(id: "ambition-social", a: "ambition", b: "social", strength: 0.584, kind: .positive),
        Edge(id: "health-nutrition", a: "health", b: "nutrition", strength: 0.579, kind: .positive),
        Edge(id: "entertainment-sleep", a: "entertainment", b: "sleep", strength: 0.536, kind: .positive),
        Edge(id: "nutrition-social", a: "nutrition", b: "social", strength: 0.523, kind: .positive),
        Edge(id: "health-social", a: "health", b: "social", strength: 0.519, kind: .positive),
        Edge(id: "affect-social", a: "affect", b: "social", strength: 0.508, kind: .positive),
        Edge(id: "ambition-nutrition", a: "ambition", b: "nutrition", strength: 0.505, kind: .positive),
    ]

    var body: some View {
        VStack(spacing: 2) {
            GeometryReader { geo in
                let w = geo.size.width
                let h = geo.size.height
                let byID = Dictionary(uniqueKeysWithValues: Self.nodes.map { ($0.id, $0) })

                ZStack {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture {
                            if selectedNodeID != nil {
                                withAnimation(.easeOut(duration: 0.16)) { selectedNodeID = nil }
                            } else {
                                onOpenSection()
                            }
                        }

                    Canvas { context, size in
                        for edge in Self.edges {
                            guard let src = byID[edge.a], let dst = byID[edge.b] else { continue }
                            var path = Path()
                            path.move(to: CGPoint(x: src.nx * size.width, y: src.ny * size.height))
                            path.addLine(to: CGPoint(x: dst.nx * size.width, y: dst.ny * size.height))

                            let isConnected = selectedNodeID == nil || edge.a == selectedNodeID || edge.b == selectedNodeID
                            let opacity = isConnected ? (0.28 + edge.strength * 0.54) : 0.08
                            let width = 0.8 + edge.strength * 1.8
                            let color: Color = {
                                switch edge.kind {
                                case .positive: return riseTogether
                                case .negative: return tradeOff
                                case .lagged: return predicts
                                }
                            }()
                            context.stroke(path, with: .color(color.opacity(opacity)), lineWidth: width)
                        }
                    }
                    .allowsHitTesting(false)

                    ForEach(Self.nodes) { node in
                        let isHighlighted = selectedNodeID == nil
                            || selectedNodeID == node.id
                            || Self.edges.contains {
                                ($0.a == selectedNodeID && $0.b == node.id)
                                    || ($0.b == selectedNodeID && $0.a == node.id)
                            }
                        Button {
                            withAnimation(.easeOut(duration: 0.16)) {
                                selectedNodeID = selectedNodeID == node.id ? nil : node.id
                            }
                        } label: {
                            VStack(spacing: 1) {
                                nodeIcon(node)
                                if selectedNodeID == node.id {
                                    Text(node.label.uppercased())
                                        .font(.system(size: 8, weight: .bold))
                                        .tracking(0.4)
                                        .foregroundStyle(colors.nestedFg)
                                        .padding(.horizontal, 4)
                                        .padding(.vertical, 1)
                                        .background(colors.bg.opacity(0.92), in: Capsule())
                                }
                            }
                            .opacity(isHighlighted ? 0.92 : 0.22)
                        }
                        .buttonStyle(.plain)
                        .position(x: node.nx * w, y: node.ny * h)
                        .accessibilityLabel(node.label)
                    }
                }
            }

            HStack(spacing: 8) {
                legendItem(color: riseTogether, label: "Rise", dotted: false)
                legendItem(color: tradeOff, label: "Trade off", dotted: false)
                legendItem(color: predicts, label: "Predicts", dotted: true)
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 5)
        }
        .padding(.top, 4)
        .background(colors.nestedBg, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .stroke(colors.nestedBorder, lineWidth: 1)
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("homeOntologyNetworkPreview")
    }

    @ViewBuilder
    private func nodeIcon(_ node: Node) -> some View {
        if usesDarkNestedPalette {
            Image(node.iconName)
                .renderingMode(.template)
                .resizable()
                .scaledToFit()
                .frame(width: node.size, height: node.size)
                .foregroundStyle(Color(hex: 0xC2A887))
        } else {
            Image(node.iconName)
                .resizable()
                .scaledToFit()
                .frame(width: node.size, height: node.size)
        }
    }

    private func legendItem(color: Color, label: String, dotted: Bool) -> some View {
        HStack(spacing: 4) {
            if dotted {
                HStack(spacing: 1.5) {
                    ForEach(0..<3, id: \.self) { _ in
                        Circle().fill(color).frame(width: 2, height: 2)
                    }
                }
            } else {
                Rectangle().fill(color).frame(width: 10, height: 2)
            }
            Text(label)
                .font(.system(size: 8.5, weight: .semibold))
                .foregroundStyle(colors.nestedFg.opacity(0.65))
        }
    }
}

private enum NewsChannelLayout {
    static let horizontalPadding: CGFloat = 24
    static let carouselCardWidth: CGFloat = 220
    static let carouselImageHeight: CGFloat = 148
    static let sectionLabelTracking: CGFloat = 1.8
}

private struct NewsChannelView: View {
    let section: LeverageSection

    private var pinnedItem: LeverageItem? {
        section.items.first
    }

    private var carouselItems: [LeverageItem] {
        guard section.items.count > 1 else { return [] }
        let endIndex = min(section.items.count, 5)
        return Array(section.items[1..<endIndex])
    }

    private var moreStories: [LeverageItem] {
        guard section.items.count > 5 else { return [] }
        return Array(section.items.dropFirst(5))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                Text(section.title)
                    .font(.system(size: 44, weight: .regular, design: .serif))
                    .lineSpacing(2)
                    .foregroundStyle(SavyTheme.ink)
                    .padding(.top, 34)

                if let pinnedItem {
                    SavyEditableCardLink(cardTitle: .source(pinnedItem)) {
                        LeverageDetailView(section: section, item: pinnedItem)
                    } label: {
                        NewsPinnedStoryCard(item: pinnedItem)
                    }
                    .buttonStyle(.plain)

                }

                if !carouselItems.isEmpty {
                    newsSectionLabel("Latest Stories")

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 14) {
                            ForEach(carouselItems) { item in
                                SavyEditableCardLink(cardTitle: .source(item)) {
                                    LeverageDetailView(section: section, item: item)
                                } label: {
                                    NewsCarouselCard(item: item)
                                }
                                .buttonStyle(.plain)

                            }
                        }
                        .padding(.horizontal, NewsChannelLayout.horizontalPadding)
                    }
                    .padding(.horizontal, -NewsChannelLayout.horizontalPadding)
                }

                if !moreStories.isEmpty {
                    newsSectionLabel("More Stories")

                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(moreStories) { item in
                            SavyEditableCardLink(cardTitle: .source(item)) {
                                LeverageDetailView(section: section, item: item)
                            } label: {
                                NewsMoreStoryRow(item: item)
                            }
                            .buttonStyle(.plain)

                        }
                    }
                }
            }
            .padding(.horizontal, NewsChannelLayout.horizontalPadding)
            .padding(.bottom, 48)
        }
        .background(SavyTheme.contentBackground.ignoresSafeArea())
    }

    private func newsSectionLabel(_ title: String) -> some View {
        Text(title.uppercased())
            .font(.system(size: 12, weight: .bold))
            .tracking(NewsChannelLayout.sectionLabelTracking)
            .foregroundStyle(SavyTheme.tertiaryText)
    }
}

private struct NewsPinnedStoryCard: View {
    let item: LeverageItem

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SavyCardTitleText(card: .source(item))
                .font(SavyTheme.beliefSerif(25))
                .foregroundStyle(SavyTheme.ink)

            if !item.summary.isEmpty {
                Text(item.summary)
                    .font(SavyTheme.readingBody(15))
                    .lineSpacing(3)
                    .foregroundStyle(SavyTheme.secondaryText)
                    .savyHoverEditableBody()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(22)
        .background(Brand.card, in: RoundedRectangle(cornerRadius: 12))
    }
}

private struct NewsCarouselCard: View {
    let item: LeverageItem

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            newsImage

            SavyCardTitleText(card: .source(item))
                .font(SavyTheme.beliefSerif(20))
                .foregroundStyle(SavyTheme.ink)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)

            if let category = item.category, !category.isEmpty {
                Text(category.uppercased())
                    .font(.system(size: 11, weight: .bold))
                    .tracking(1.4)
                    .foregroundStyle(SavyTheme.crimson)
            }

            if !item.kicker.isEmpty {
                Text(item.kicker)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(SavyTheme.tertiaryText)
            }
        }
        .frame(width: NewsChannelLayout.carouselCardWidth, alignment: .leading)
        .padding(12)
        .background(Brand.card, in: RoundedRectangle(cornerRadius: 10))
    }

    @ViewBuilder
    private var newsImage: some View {
        Group {
            if let imageName = item.imageName, !imageName.isEmpty {
                Image(imageName)
                    .resizable()
                    .scaledToFill()
            } else {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(SavyTheme.paperAccent)
                    .overlay {
                        Image(systemName: "photo")
                            .font(.system(size: 28, weight: .light))
                            .foregroundStyle(SavyTheme.tertiaryText)
                    }
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: NewsChannelLayout.carouselImageHeight)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

private struct NewsMoreStoryRow: View {
    let item: LeverageItem

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SavyCardTitleText(card: .source(item))
                .font(SavyTheme.beliefSerif(22))
                .foregroundStyle(SavyTheme.ink)
                .lineLimit(3)

            if let category = item.category, !category.isEmpty {
                Text(category.uppercased())
                    .font(.system(size: 11, weight: .bold))
                    .tracking(1.4)
                    .foregroundStyle(SavyTheme.crimson)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
        .background(Brand.card, in: RoundedRectangle(cornerRadius: 10))
    }
}

private struct LeverageSectionView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var postScrollRevision = 0
    let section: LeverageSection
    var postStore: SocialPostStore? = nil
    var storyStore: StoryStore? = nil
    var reminderStore: ReminderStore? = nil
    var postCardOrder: PostCardOrderStore? = nil

    private var isBeliefs: Bool { section.id == "beliefs" }
    private var isPosts: Bool { section.id == "news-channel" }

    var body: some View {
        GeometryReader { viewport in
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    Text(section.title)
                        .font(SavyTypography.displaySerif(44, weight: .bold))
                        .foregroundStyle(SavyTheme.heroTitle)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 24)
                        .padding(.top, 24)
                        .padding(.bottom, 28)
                        .background(SavyTheme.pageBackground)
                        .overlay(alignment: .bottom) {
                            if isPosts {
                                Rectangle().fill(SavyTheme.headerDivider).frame(height: RootHomeLayout.heroDividerHeight).savyFillsWidth()
                            }
                        }
                        .padding(.horizontal, -24)
                        .accessibilityIdentifier(isPosts ? "socialMediaPostsHeader" : "sectionPageHeader")

                    if let postStore, let reminderStore, let postCardOrder {
                        NewsChannelPostsGroup(store: postStore, reminderStore: reminderStore, cardOrder: postCardOrder, scrollRevision: postScrollRevision)
                    }

                    if let storyStore {
                        // Adam: "Add a plus button to the Stories area of the News Channel page and
                        // have that open to different form."
                        NewsChannelStoriesGroup(store: storyStore)
                    }

                    SavyCardFlow(spacing: isBeliefs ? 10 : 14) {
                        ForEach(section.items) { item in
                            SavyEditableCardLink(cardTitle: .source(item)) {
                                LeverageDetailView(section: section, item: item)
                            } label: {
                                LeverageItemRow(item: item, isBeliefs: isBeliefs)
                            }
                            .buttonStyle(.plain)

                            .accessibilityIdentifier("sourceCard-\(item.id)")
                        }
                    }
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 48)
                .savyHeaderPageContent(minHeight: viewport.size.height)
            }
            .savyHeaderOverscrollCapture(section.id)
            .onScrollPhaseChange { _, phase in
                if phase == .interacting { postScrollRevision += 1 }
            }
        }
        .background(SavyTheme.pageBackground.ignoresSafeArea())
        .toolbarBackground(SavyTheme.pageBackground, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .tint(SavyTheme.crimson)
        .navigationBarBackButtonHidden(isPosts)
        .toolbar {
            if isPosts {
                if #available(iOS 26.0, *) {
                    ToolbarItem(placement: .topBarLeading) { postsBackButton }
                        .sharedBackgroundVisibility(.hidden)
                } else {
                    ToolbarItem(placement: .topBarLeading) { postsBackButton }
                }
            }
            if #available(iOS 26.0, *) {
                ToolbarItem(placement: .topBarTrailing) { SavyAppearanceToggleButton(style: .toolbar) }
                    .sharedBackgroundVisibility(.hidden)
            } else {
                ToolbarItem(placement: .topBarTrailing) { SavyAppearanceToggleButton(style: .toolbar) }
            }
        }
        .savyMacNavigationBar()
    }

    private var postsBackButton: some View {
        Button { dismiss() } label: {
            Image(systemName: "chevron.left")
                .font(.system(size: 15, weight: .regular))
                .foregroundStyle(SavyTheme.accent)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut("[", modifiers: .command)
        .accessibilityLabel("Back")
        .accessibilityIdentifier("socialMediaPostsBack")
    }
}

private struct LeverageItemRow: View {
    let item: LeverageItem
    var isBeliefs = false

    var body: some View {
        SavyBandCard(
            bg: isBeliefs ? SavyTheme.beliefCard : SavyTheme.cardSurface,
            fg: isBeliefs ? SavyTheme.adaptive(dark: 0xC2A887, light: 0xE60E44) : SavyTheme.ink,
            accent: SavyTheme.accent,
            title: item.title,
            signalText: "",
            secondaryText: "",
            isCompact: true,
            border: SavyTheme.surfaceBorder,
            typeLabel: isBeliefs || item.kicker.isEmpty ? nil : SavyCardTypeLabel(text: item.kicker.uppercased()),
            cardTitle: .source(item)
        )
        .shadow(color: .black.opacity(isBeliefs ? 0 : 0.04), radius: 10, y: 4)
    }
}

struct LeverageDetailView: View {
    let section: LeverageSection
    let item: LeverageItem

    @State private var graphTrace: BeliefGraphTraceResult?

    private var showsGraphTrace: Bool {
        section.id == "beliefs"
    }

    private var beliefHeroText: String {
        let body = item.body.trimmingCharacters(in: .whitespacesAndNewlines)
        if !body.isEmpty {
            return body
        }
        return item.title
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if showsGraphTrace {
                    beliefDetailContent
                } else {
                    genericDetailContent
                }
            }
            .padding(.horizontal, 25)
            .padding(.top, 34)
            .padding(.bottom, 54)
        }
        .background(SavyTheme.contentBackground.ignoresSafeArea())
        .savyPageTitle(section.title)
        .toolbarBackground(SavyTheme.pageBackground, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .tint(SavyTheme.accent)
        .toolbar {
            if #available(iOS 26.0, *) {
                ToolbarItem(placement: .topBarTrailing) { SavyAppearanceToggleButton(style: .toolbar) }
                    .sharedBackgroundVisibility(.hidden)
            } else {
                ToolbarItem(placement: .topBarTrailing) { SavyAppearanceToggleButton(style: .toolbar) }
            }
        }
        .savyMacNavigationBar(title: section.title)
        .task(id: item.id) {
            guard showsGraphTrace else {
                graphTrace = nil
                return
            }
            graphTrace = await AWSGraphClient.beliefGraphTraceOrNil(entryId: item.id)
        }
    }

    @ViewBuilder
    private var beliefDetailContent: some View {
        Text(beliefHeroText)
            .font(SavyTheme.beliefSerif(30))
            .lineSpacing(8)
            .foregroundStyle(SavyTheme.canvasHeading)
            .fixedSize(horizontal: false, vertical: true)

        if let graphTrace {
            Rectangle()
                .fill(SavyTheme.accent)
                .frame(height: 2)
                .padding(.top, 32)
                .padding(.bottom, 28)

            pathwaySection(graphTrace)
        }
    }

    @ViewBuilder
    private var genericDetailContent: some View {
        VStack(alignment: .leading, spacing: 28) {
            Text(item.kicker)
                .font(.system(size: 12, weight: .bold))
                .tracking(2)
                .foregroundStyle(SavyTheme.accent)

            Text(beliefHeroText)
                .font(SavyTheme.beliefSerif(30))
                .lineSpacing(8)
                .foregroundStyle(SavyTheme.canvasHeading)
                .fixedSize(horizontal: false, vertical: true)

            legacyDetailBody
        }
    }

    @ViewBuilder
    private var legacyDetailBody: some View {
        if !item.summary.isEmpty {
            Text(item.summary)
                .font(.system(size: 19, weight: .regular, design: .serif))
                .lineSpacing(5)
                .foregroundStyle(SavyTheme.secondaryText)
        }

        if !item.body.isEmpty, item.body != item.title {
            Rectangle().fill(SavyTheme.surfaceBorder).frame(height: 1)
                .padding(.vertical, 4)

            Text(item.body)
                .font(.system(size: 18, weight: .regular, design: .serif))
                .lineSpacing(7)
                .foregroundStyle(SavyTheme.canvasHeading)
        }
    }

    @ViewBuilder
    private func pathwaySection(_ result: BeliefGraphTraceResult) -> some View {
        if let trace = result.graphTrace, !trace.triplePaths.isEmpty {
            VStack(alignment: .leading, spacing: 20) {
                Text("Pathway")
                    .font(SavyTheme.beliefSerif(42))
                    .foregroundStyle(SavyTheme.canvasHeading)

                ForEach(trace.triplePaths, id: \.axiomIri) { path in
                    pathwayCard(path)
                }
            }
        }
    }

    private func pathwayCard(_ path: BeliefGraphTraceTriplePath) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(pathwayKicker(path.relationshipType))
                .font(SavyTheme.beliefSerif(22))
                .foregroundStyle(SavyTheme.ink.opacity(0.62))

            Text(pathwayEffect(path))
                .font(SavyTheme.beliefSerif(28))
                .lineSpacing(7)
                .foregroundStyle(SavyTheme.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20)
        .background(SavyTheme.pinnedEntry, in: RoundedRectangle(cornerRadius: 10))
    }

    private func pathwayKicker(_ relationshipType: String?) -> String {
        let normalized = relationshipType?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "_", with: " ") ?? ""

        if normalized.isEmpty {
            return "Causes"
        }

        return normalized.prefix(1).uppercased() + normalized.dropFirst().lowercased()
    }

    private func pathwayEffect(_ path: BeliefGraphTraceTriplePath) -> String {
        let consequent = path.consequentLabel?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        if !consequent.isEmpty {
            return consequent
        }

        return path.antecedentLabel?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? "Unknown pathway"
    }
}

struct NativeCaptureView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var note = ""
    var onSave: (String, String) -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section("Capture") {
                    TextField("What is worth preserving?", text: $title)
                    TextField("Why does it matter?", text: $note, axis: .vertical)
                        .lineLimit(3...6)
                }
                .listRowBackground(Brand.card)

                Section("Native by default") {
                    Label {
                        Text("Photos, location, notifications, widgets, and intents come next.")
                    } icon: {
                        Image(systemName: "iphone")
                            .foregroundStyle(SavyTheme.ink)
                    }
                    .foregroundStyle(SavyTheme.ink)
                }
                .listRowBackground(Brand.card)
            }
            .foregroundStyle(SavyTheme.ink)
            .scrollContentBackground(.hidden)
            .background(SavyTheme.contentBackground.ignoresSafeArea())
            .tint(Brand.crimson)
            .navigationTitle("Capture")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        onSave(title, note)
                        dismiss()
                    }
                        .fontWeight(.semibold)
                }
            }
        }
    }
}

struct NativeCapabilityRow: View {
    let capability: NativeCapability

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Image(systemName: capability.symbol)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(SavyTheme.crimson)
                .frame(width: 34, height: 34)
                .background(SavyTheme.crimson.opacity(0.1), in: Circle())

            VStack(alignment: .leading, spacing: 3) {
                Text(capability.title)
                    .font(.system(size: 19, weight: .regular, design: .serif))
                    .lineLimit(2)
                    .minimumScaleFactor(0.86)
                    .foregroundStyle(SavyTheme.ink)

                Text(capability.description)
                    .font(.system(size: 13))
                    .lineLimit(3)
                    .foregroundStyle(SavyTheme.secondaryText)
            }

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, minHeight: 156, alignment: .topLeading)
        .padding(18)
        .background(SavyTheme.cardSurface, in: RoundedRectangle(cornerRadius: 12))
    }
}

struct NativeCapability: Identifiable {
    let id: String
    let title: String
    let description: String
    let symbol: String

    static let initial: [NativeCapability] = [
        NativeCapability(
            id: "capture",
            title: "Native Capture",
            description: "SwiftUI form, keyboard, sheet, and state.",
            symbol: "square.and.pencil"
        ),
        NativeCapability(
            id: "notifications",
            title: "Notifications",
            description: "Local notifications and actions.",
            symbol: "bell.badge"
        ),
        NativeCapability(
            id: "context",
            title: "Context",
            description: "Photos, location, widgets, intents, and device-first features.",
            symbol: "sparkles"
        )
    ]
}

enum SavyTheme {
    static func adaptive(
        dark: UInt32,
        light: UInt32,
        darkAlpha: CGFloat = 1,
        lightAlpha: CGFloat = 1
    ) -> Color {
        Color(uiColor: UIColor { trait in
            let isDark = trait.userInterfaceStyle == .dark
            let hex = isDark ? dark : light
            let alpha = isDark ? darkAlpha : lightAlpha
            return UIColor(
                red: CGFloat((hex >> 16) & 0xFF) / 255,
                green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255,
                alpha: alpha
            )
        })
    }

    // Shared navy for page headers, their overscroll backdrops, and navigation bands.
    static let pageBackground = deepNavy
    static let contentBackground = adaptive(dark: 0x08172D, light: 0xFFFFFF)
    static let cardSurface = adaptive(dark: 0x132740, light: 0xFFFFFF)
    static let headerDivider = adaptive(dark: 0xC2A887, light: 0xFFFFFF, darkAlpha: 0.35, lightAlpha: 1)
    static let deepNavy = Color(red: 8 / 255, green: 23 / 255, blue: 45 / 255)
    static let crimson = adaptive(dark: 0x820E28, light: 0xE60E44)
    static let accent = adaptive(dark: 0xA82438, light: 0xE60E44)
    static let green = adaptive(dark: 0x3D6B4F, light: 0x2AB860)
    static let paper = adaptive(dark: 0x132740, light: 0xF8F4ED)
    static let paperAccent = adaptive(dark: 0x1D3554, light: 0xEFEBE4)
    static let beliefCard = adaptive(dark: 0x132740, light: 0xF5F0E6)
    static let connectionBand = adaptive(dark: 0x132740, light: 0xEDE6D9)
    static let sectionBand = adaptive(dark: 0x132740, light: 0xF4EFE7)
    static let pinnedEntry = adaptive(dark: 0x132740, light: 0xD9D9D9)
    static let heroTitle = adaptive(dark: 0xA82438, light: 0xFFFFFF)
    static let sheetHeaderTitle = adaptive(dark: 0xA82438, light: 0x08172D)
    static let darkSand = Color(hex: 0xC2A887)
    static let onCrimson = adaptive(dark: 0xC2A887, light: 0xFFFFFF)
    static let ink = adaptive(dark: 0xC2A887, light: 0x000000)
    static let canvasHeading = adaptive(dark: 0xC2A887, light: 0x08172D)
    static let bottomNavTan = adaptive(dark: 0x9A876E, light: 0xCCB394)
    static let sandyBrown = Brand.tan
    static let secondaryText = adaptive(dark: 0xC2A887, light: 0x000000, darkAlpha: 0.78, lightAlpha: 0.62)
    static let tertiaryText = adaptive(dark: 0xC2A887, light: 0x000000, darkAlpha: 0.58, lightAlpha: 0.45)
    static let surfaceBorder = adaptive(dark: 0x2C4363, light: 0x08172D, darkAlpha: 1, lightAlpha: 0.08)

    /// Editorial serif — bold by default, matching Notorious Recall's `Brand.serif`.
    static func displaySerif(_ size: CGFloat, weight: Font.Weight = .bold) -> Font {
        SavyTypography.displaySerif(size, weight: weight)
    }

    /// Primary titles on light surfaces — semibold sans; section headers use `readingLabel`.
    static func readingTitle(_ size: CGFloat) -> Font {
        .system(size: size, weight: .semibold)
    }

    static func readingBody(_ size: CGFloat) -> Font {
        .system(size: size, weight: .semibold)
    }

    static func readingLabel(_ size: CGFloat) -> Font {
        .system(size: size, weight: .heavy)
    }

    /// Home leverage carousel cards — Times New Roman at the same optical size as reading titles.
    static func carouselCardTitle(_ size: CGFloat = RootHomeLayout.carouselCardTitleFontSize) -> Font {
        SavyTypography.timesNewRoman(size)
    }

    static func beliefSerif(_ size: CGFloat, weight: Font.Weight = .bold) -> Font {
        displaySerif(size, weight: weight)
    }
}

private extension String {
    var shortQuote: String {
        let maxLength = 78
        guard count > maxLength else { return self }
        let index = self.index(startIndex, offsetBy: maxLength)
        return "\(self[..<index])..."
    }
}

#Preview {
    RootView(
        session: AuthSession(
            accessToken: "preview",
            refreshToken: "preview",
            tokenType: "bearer",
            expiresIn: 3600,
            user: AuthUser(id: "preview-user", email: "adam@example.com")
        )
    )
}
