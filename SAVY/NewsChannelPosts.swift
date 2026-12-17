import SwiftUI

/// The shared, read-only feed projection for the Home preview and Social Media Posts page.
/// Identity, saved numbers, authored previews, and ordering come from the same records.
enum SavedPost: Identifiable {
    case entry(Reminder)
    case legacy(SocialPost)

    var id: String {
        switch self {
        case .entry(let entry): return "entry-\(entry.id.uuidString)"
        case .legacy(let post): return "legacy-\(post.id.uuidString)"
        }
    }

    var isPinned: Bool {
        switch self {
        case .entry(let entry): return entry.pinned
        case .legacy(let post): return post.pinned
        }
    }

    var postNumber: Int? {
        switch self {
        case .entry(let entry): return entry.postNumber
        case .legacy(let post): return post.postNumber
        }
    }

    var preview: NewsChannelPostPreview {
        switch self {
        case .legacy(let post):
            return NewsChannelPostPreview(text: post.trimmedText, additionalDetails: [post.connection, post.sourceLine])
        case .entry(let entry):
            let answers = entry.postAnswerTexts
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            let title = entry.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let fallback = !title.isEmpty && title != "New Post" ? title : entry.notes.trimmingCharacters(in: .whitespacesAndNewlines)
            return NewsChannelPostPreview(
                text: answers.first ?? fallback,
                additionalDetails: Array(answers.dropFirst()) + [entry.notes, entry.outcome]
            )
        }
    }

    var numberedPreviewText: String {
        postNumber.map { "#\($0) \(preview.title)" } ?? preview.title
    }

    /// Keep the page's existing pinned/status/date order until the user rearranges it.
    @MainActor
    static func defaultOrder(store: SocialPostStore, reminderStore: ReminderStore) -> [SavedPost] {
        let entries = reminderStore.active.filter { $0.kind == .post }.sorted { $0.createdAt > $1.createdAt }
        let postedEntries = reminderStore.completed.filter { $0.kind == .post }
        let groups: [[SavedPost]] = [
            (entries + postedEntries).filter(\.pinned).map(SavedPost.entry),
            store.posts.filter(\.pinned).sorted { $0.updatedAt > $1.updatedAt }.map(SavedPost.legacy),
            entries.filter { !$0.pinned }.map(SavedPost.entry),
            store.ready.filter { !$0.pinned }.map(SavedPost.legacy),
            store.drafts.filter { !$0.pinned }.map(SavedPost.legacy),
            postedEntries.filter { !$0.pinned }.map(SavedPost.entry),
            store.posted.filter { !$0.pinned }.map(SavedPost.legacy),
        ]
        var seen = Set<String>()
        return groups.flatMap { $0 }.filter { seen.insert($0.id).inserted }
    }

    @MainActor
    static func displayed(store: SocialPostStore, reminderStore: ReminderStore, cardOrder: PostCardOrderStore) -> [SavedPost] {
        let posts = defaultOrder(store: store, reminderStore: reminderStore)
        let byID = Dictionary(uniqueKeysWithValues: posts.map { ($0.id, $0) })
        return cardOrder.orderedIDs(
            defaultOrder: posts.map(\.id),
            pinnedIDs: Set(posts.filter(\.isPinned).map(\.id))
        ).compactMap { byID[$0] }
    }
}

/// Saved posts share the Reminders card layout. The inline count measures saved posts on
/// this phone against Adam's 50-post target; it does not claim anything was published.
struct NewsChannelPostsGroup: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var store: SocialPostStore
    /// Post entries saved through the bolt's Post door (the Reminder form's fourth face).
    @ObservedObject var reminderStore: ReminderStore
    @ObservedObject var cardOrder: PostCardOrderStore
    var scrollRevision = 0
    @State private var armedPostID: String?
    @State private var editing: SocialPost?
    @State private var editingEntry: Reminder?
    @State private var isComposing = false

    private var defaultPosts: [SavedPost] {
        SavedPost.defaultOrder(store: store, reminderStore: reminderStore)
    }

    private var displayedPosts: [SavedPost] {
        SavedPost.displayed(store: store, reminderStore: reminderStore, cardOrder: cardOrder)
    }

    var body: some View {
        let posts = displayedPosts
        VStack(alignment: .leading, spacing: 14) {
            header(count: posts.count)

            if posts.isEmpty {
                emptyRow
            } else {
                SavyCardFlow(spacing: 14) {
                    ForEach(Array(posts.enumerated()), id: \.element.id) { index, post in
                        postRow(post, palette: NewsChannelPostPalette(index: index))
                    }
                }
            }
        }
        .sheet(item: $editing) { post in
            SocialPostFormView(existing: post, recentAreas: store.recentAreas) { updated in
                store.save(updated)
            }
            .preferredColorScheme(colorScheme)
            .environment(\.colorScheme, colorScheme)
        }
        .sheet(item: $editingEntry) { entry in
            ReminderFormView(existing: entry, existingTags: reminderStore.recentTags, onSaveAttempt: { reminderStore.save($0) }) { _ in }
                .preferredColorScheme(colorScheme)
                .environment(\.colorScheme, colorScheme)
        }
        .sheet(isPresented: $isComposing) {
            ReminderFormView(initialKind: .post, existing: nil, existingTags: reminderStore.recentTags, onSaveAttempt: { reminderStore.save($0) }) { _ in }
                .preferredColorScheme(colorScheme)
                .environment(\.colorScheme, colorScheme)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("newsChannelPosts")
        .onChange(of: scrollRevision) {
            withAnimation(.snappy) { armedPostID = nil }
        }
        .onChange(of: defaultPosts.map(\.id), initial: true) { _, ids in
            cardOrder.reconcile(defaultOrder: ids)
            if let armedPostID, !ids.contains(armedPostID) { self.armedPostID = nil }
        }
    }

    private func header(count: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Spacer()
                Text("\(count) / 50")
                    .font(.system(size: 14, weight: .heavy))
                    .foregroundStyle(SavyTheme.canvasHeading)
                    .accessibilityIdentifier("postSavedCount")
                Button {
                    SavyHapticFeedback.primaryImpact()
                    isComposing = true
                } label: {
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: 26, weight: .bold))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(SavyTheme.onCrimson, SavyTheme.crimson)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("New post")
                .accessibilityIdentifier("newPost")
            }

        }
    }

    @ViewBuilder
    private func postRow(_ savedPost: SavedPost, palette: NewsChannelPostPalette) -> some View {
        switch savedPost {
        case .legacy(let post):
            SavyUpNextCardRow(
                reminderId: savedPost.id,
                armedId: $armedPostID,
                actions: actions(for: post),
                onTap: { editing = post },
                onMoveUp: { move(savedPost, direction: -1) },
                onMoveDown: { move(savedPost, direction: 1) },
                gestureAccessibilityIdentifier: "postRow-\(post.id.uuidString)",
                cardTitle: .post(post),
                pinControl: SavyPinConfig(
                    pinned: post.pinned,
                    cardBackground: palette.bg,
                    unpinnedOutline: palette.fg.opacity(0.72),
                    pinnedOutline: palette.fg,
                    heading: savedPost.preview.title,
                    accessibilityID: "postPin-\(savedPost.id)",
                    action: {
                        var updated = post
                        updated.pinned.toggle()
                        store.save(updated)
                        let posts = SavedPost.defaultOrder(store: store, reminderStore: reminderStore)
                        withAnimation(.snappy) {
                            cardOrder.moveToFrontOfPinGroup(
                                savedPost.id,
                                defaultOrder: posts.map(\.id),
                                pinnedIDs: Set(posts.filter(\.isPinned).map(\.id))
                            )
                        }
                    }
                )
            ) {
                NewsChannelPostRow(post: post, palette: palette)
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("postCard-\(savedPost.id)")
            .accessibilityLabel(post.postNumber.map { "#\($0)" } ?? savedPost.preview.title)
            .accessibilityValue(post.pinned ? "Pinned" : "Unpinned")
            .zIndex(armedPostID == savedPost.id ? 10 : 0)
        case .entry(let entry):
            SavyUpNextCardRow(
                reminderId: savedPost.id,
                armedId: $armedPostID,
                actions: actions(for: entry),
                onTap: { editingEntry = entry },
                onMoveUp: { move(savedPost, direction: -1) },
                onMoveDown: { move(savedPost, direction: 1) },
                gestureAccessibilityIdentifier: "postEntryRow-\(entry.id.uuidString)",
                cardTitle: .reminder(entry, title: savedPost.preview.title),
                pinControl: SavyPinConfig(
                    pinned: entry.pinned,
                    cardBackground: palette.bg,
                    unpinnedOutline: palette.fg.opacity(0.72),
                    pinnedOutline: palette.fg,
                    heading: savedPost.preview.title,
                    accessibilityID: "postPin-\(savedPost.id)",
                    action: {
                        reminderStore.togglePin(entry)
                        let posts = SavedPost.defaultOrder(store: store, reminderStore: reminderStore)
                        withAnimation(.snappy) {
                            cardOrder.moveToFrontOfPinGroup(
                                savedPost.id,
                                defaultOrder: posts.map(\.id),
                                pinnedIDs: Set(posts.filter(\.isPinned).map(\.id))
                            )
                        }
                    }
                )
            ) {
                NewsChannelPostEntryRow(entry: entry, palette: palette)
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("postCard-\(savedPost.id)")
            .accessibilityLabel(entry.postNumber.map { "#\($0)" } ?? savedPost.preview.title)
            .accessibilityValue(entry.pinned ? "Pinned" : "Unpinned")
            .zIndex(armedPostID == savedPost.id ? 10 : 0)
        }
    }

    private func move(_ post: SavedPost, direction: Int) {
        let posts = defaultPosts
        withAnimation(.snappy) {
            cardOrder.move(
                post.id,
                direction: direction,
                defaultOrder: posts.map(\.id),
                pinnedIDs: Set(posts.filter(\.isPinned).map(\.id))
            )
        }
    }

    private func actions(for entry: Reminder) -> [SavySwipeAction] {
        var list: [SavySwipeAction] = []
        if entry.status != .completed {
            list.append(SavySwipeAction(title: "Posted", icon: "checkmark", bg: SavyTheme.bottomNavTan, fg: SavyTheme.deepNavy) {
                reminderStore.complete(entry)
            })
        }
        list.append(SavySwipeAction(title: entry.pinned ? "Unpin" : "Pin", icon: "pin", bg: Brand.tileBlue) {
            // Adam, 2026-11-10: "my social media posts, whenever I add them to the SAVY app and
            // pin them, that they appear in the carousel on the homepage." Pinning here now takes
            // the first pinned spot, the same as pinning a Reminder or an Action.
            reminderStore.togglePin(entry)
            let posts = SavedPost.defaultOrder(store: store, reminderStore: reminderStore)
            withAnimation(.snappy) {
                cardOrder.moveToFrontOfPinGroup(
                    SavedPost.entry(entry).id,
                    defaultOrder: posts.map(\.id),
                    pinnedIDs: Set(posts.filter(\.isPinned).map(\.id))
                )
            }
        })
        list.append(SavySwipeAction(title: "Delete", icon: "trash", bg: Brand.darkRed) {
            reminderStore.delete(entry)
        })
        return list
    }

    private var emptyRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Nothing yet.")
                .font(SavyTheme.beliefSerif(22))
                .foregroundStyle(SavyTheme.ink)
            Text("Tap + to choose a theme and begin.")
                .font(.system(size: 15))
                .foregroundStyle(SavyTheme.secondaryText)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(22)
        .background(SavyTheme.cardSurface, in: RoundedRectangle(cornerRadius: 12))
        .shadow(color: .black.opacity(0.04), radius: 10, y: 4)
    }

    private func actions(for post: SocialPost) -> [SavySwipeAction] {
        var list: [SavySwipeAction] = []
        if post.status != .posted {
            list.append(SavySwipeAction(title: "Posted", icon: "checkmark", bg: SavyTheme.bottomNavTan, fg: SavyTheme.deepNavy) {
                store.markPosted(post)
            })
        }
        list.append(SavySwipeAction(title: post.pinned ? "Unpin" : "Pin", icon: "pin", bg: Brand.tileBlue) {
            store.togglePin(post)
            let posts = SavedPost.defaultOrder(store: store, reminderStore: reminderStore)
            withAnimation(.snappy) {
                cardOrder.moveToFrontOfPinGroup(
                    SavedPost.legacy(post).id,
                    defaultOrder: posts.map(\.id),
                    pinnedIDs: Set(posts.filter(\.isPinned).map(\.id))
                )
            }
        })
        list.append(SavySwipeAction(title: "Delete", icon: "trash", bg: Brand.darkRed) {
            store.delete(post)
        })
        return list
    }
}

/// Palette position belongs to the combined displayed list, including both kinds of post.
struct NewsChannelPostPalette {
    let bg: Color
    let fg: Color
    let accent: Color
    let border: Color
    let pin: Color

    init(index: Int) {
        switch index % 4 {
        case 0:
            bg = SavyTheme.adaptive(dark: 0x132740, light: 0xFFFFFF)
            fg = SavyTheme.adaptive(dark: 0xC2A887, light: 0x08172D)
            accent = SavyTheme.accent
            border = SavyTheme.adaptive(dark: 0x2C4363, light: 0xFFFFFF, darkAlpha: 1, lightAlpha: 0.08)
            pin = SavyTheme.accent
        case 1:
            bg = SavyTheme.adaptive(dark: 0x820E28, light: 0xB00124)
            fg = SavyTheme.onCrimson
            accent = SavyTheme.onCrimson
            border = SavyTheme.adaptive(dark: 0xA12642, light: 0xFFFFFF, darkAlpha: 1, lightAlpha: 0.08)
            pin = SavyTheme.onCrimson
        case 2:
            bg = SavyTheme.adaptive(dark: 0x171715, light: 0xCCB394)
            fg = SavyTheme.adaptive(dark: 0xC2A887, light: 0x08172D)
            accent = SavyTheme.adaptive(dark: 0xA82438, light: 0xE60E44)
            border = SavyTheme.adaptive(dark: 0x7D6B56, light: 0xFFFFFF, darkAlpha: 0.45, lightAlpha: 0.08)
            pin = SavyTheme.adaptive(dark: 0xA82438, light: 0xE60E44)
        default:
            bg = SavyTheme.adaptive(dark: 0x1D3554, light: 0x08172D)
            fg = SavyTheme.adaptive(dark: 0xC2A887, light: 0xFFFFFF)
            accent = SavyTheme.accent
            border = SavyTheme.adaptive(dark: 0x3E5C82, light: 0xCCB394, darkAlpha: 1, lightAlpha: 0.75)
            pin = SavyTheme.bottomNavTan
        }
    }
}

/// Extract only a display preview; the source post and full saved answers remain untouched.
struct NewsChannelPostPreview {
    let title: String
    let detail: String?

    init(text: String, additionalDetails: [String] = []) {
        let authoredText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var firstSentence = authoredText
        var remainder = ""
        if !authoredText.isEmpty {
            authoredText.enumerateSubstrings(
                in: authoredText.startIndex..<authoredText.endIndex,
                options: .bySentences
            ) { sentence, range, _, stop in
                firstSentence = (sentence ?? authoredText)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                remainder = String(authoredText[range.upperBound...])
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                stop = true
            }
        }
        title = firstSentence.isEmpty ? "Untitled" : firstSentence
        detail = ([remainder] + additionalDetails)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty && $0 != firstSentence && $0 != authoredText }
    }
}

/// Legacy posts retain their original editor and share the same card renderer as Reminders.
struct NewsChannelPostRow: View {
    let post: SocialPost
    let palette: NewsChannelPostPalette

    var body: some View {
        let preview = SavedPost.legacy(post).preview
        SavyBandCard(
            bg: palette.bg,
            fg: palette.fg,
            accent: palette.accent,
            title: preview.title,
            signalText: signalText,
            secondaryText: secondaryText,
            detailLine: preview.detail,
            detail: post.pinned ? .full : .minimal,
            isCompact: !post.pinned,
            minimumHeight: post.pinned ? 186 : nil,
            border: palette.border,
            secondaryLineLimit: 2,
            titleAccessibilityIdentifier: "postHeadline-\(post.id.uuidString)",
            typeLabel: SavyCardTypeLabel(
                systemImage: "text.bubble",
                text: post.postNumber.map { "SOCIAL #\($0)" } ?? "SOCIAL",
                accessibilityIdentifier: "postNumber-\(post.id.uuidString)"
            ),
            cardTitle: .post(post)
        )
    }

    private var signalText: String {
        var parts = [post.platform.label, post.move.label]
        if post.clearSign { parts.append("Clear Sign") }
        if post.pattern != .none { parts.append(post.pattern.label) }
        parts.append(contentsOf: post.areas.map { "#\($0)" })
        return parts.joined(separator: "   ·   ")
    }

    private var secondaryText: String {
        var parts = [post.status.label, post.door.label]
        if !post.sourceName.isEmpty { parts.append(post.sourceName) }
        parts.append(post.whenLabel ?? post.createdAt.formatted(date: .abbreviated, time: .omitted))
        if post.status == .posted, post.likes + post.replies + post.profileTaps > 0 {
            parts.append("\(post.replies) replies · \(post.likes) likes · \(post.profileTaps) taps")
        }
        return parts.joined(separator: "   ·   ")
    }
}

/// The first authored answer leads; its prefilled question stays in the saved entry.
struct NewsChannelPostEntryRow: View {
    let entry: Reminder
    let palette: NewsChannelPostPalette

    var body: some View {
        let preview = SavedPost.entry(entry).preview
        SavyBandCard(
            bg: palette.bg,
            fg: palette.fg,
            accent: palette.accent,
            title: preview.title,
            signalText: signalText,
            secondaryText: secondaryText,
            detailLine: preview.detail,
            detail: entry.pinned ? .full : .minimal,
            isCompact: !entry.pinned,
            minimumHeight: entry.pinned ? 186 : nil,
            border: palette.border,
            secondaryLineLimit: 2,
            titleAccessibilityIdentifier: "postEntryHeadline-\(entry.id.uuidString)",
            typeLabel: SavyCardTypeLabel(
                systemImage: "text.bubble",
                text: entry.postNumber.map { "SOCIAL #\($0)" } ?? "SOCIAL",
                accessibilityIdentifier: "postEntryNumber-\(entry.id.uuidString)"
            ),
            cardTitle: .reminder(entry, title: preview.title)
        )
    }

    private var signalText: String {
        var parts: [String] = []
        if let theme = PostThemeCatalog.displayName(id: entry.postThemeID, saved: entry.postThemeName),
           !theme.isEmpty { parts.append(theme) }
        if entry.priority != .none { parts.append(entry.priority.marks) }
        if entry.context != .none { parts.append(entry.context.label) }
        parts.append(contentsOf: entry.tags.map { "#\($0)" })
        return parts.joined(separator: "   ·   ")
    }

    private var secondaryText: String {
        var parts = ["\(entry.postAnsweredCount) answered"]
        if !entry.listName.isEmpty { parts.append(entry.listName) }
        if !entry.locationName.isEmpty { parts.append(entry.locationName) }
        parts.append(entry.whenLabel ?? entry.createdAt.formatted(date: .abbreviated, time: .omitted))
        parts.append(entry.status == .completed ? "Posted" : "Draft")
        return parts.joined(separator: "   ·   ")
    }
}
