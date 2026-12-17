import SwiftUI
import Combine
import PhotosUI
import UIKit
import MessageUI

/// The entry form. One shared Action-style capture flow for Reminder, Action, and Event entries:
/// the top selector changes where the saved item lands, while the field order stays identical.
struct ReminderFormView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    /// Mac only: knows whether this form has left the screen. See `closeOnTheMac()`.
    @State private var closeWatch = SavyFormCloseWatch()
    @Environment(\.scenePhase) private var scenePhase

    let existing: Reminder?
    let existingTags: [String]
    let connectionMode: Bool
    private let initialEntry: Reminder
    private let recoveryID: String
    var onSaveAttempt: ((Reminder) -> Bool)?
    var onSave: (Reminder) -> Void

    @State private var r: Reminder
    @State private var showsSchedule = false
    @State private var invitationEntry: Reminder?
    @State private var isSaving = false
    @State private var saveErrorMessage = "Your writing is still here. Please try saving again."
    @State private var tagDraft = ""
    @State private var photoItem: PhotosPickerItem?
    @State private var pickedImage: UIImage?
    @State private var recoveryImageData: Data?
    @State private var committed = false
    @State private var cancelled = false
    @State private var showSaved = false
    @State private var saveFailed = false
    // One cursor for the whole form. The keyboard row moves it; the boxes report it.
    @FocusState private var focusedField: EntryField?
    // The Decide boxes are UIKit text views, which SwiftUI's focus cannot move. This holds
    // which Decide box has the cursor; the keyboard row reads both through `activeField`.
    @State private var decideFocus: Int?
    @State private var visualFocus: Int?
    @ObservedObject private var aiJobs = SendToAIJobs.shared
    @State private var aiProviders = SendToAI.selectedProviders
    @State private var showsAIHistory = false
    @State private var subtasks: [Subtask]
    // Editable questions and answers are shared by Post themes and the fixed Connection theme.
    @State private var postDraft: PostEntryDraft

    private let listChoices = ["Learning", "Leverage", "Delegation", "Inspiration", "Risk", "Health"]

    init(initialKind: ReminderKind = .reminder, connectionMode: Bool = false, existing: Reminder?, existingTags: [String] = [], recoveryDraft: EntryRecoveryDraft? = nil, onSaveAttempt: ((Reminder) -> Bool)? = nil, onSave: @escaping (Reminder) -> Void) {
        self.existing = existing
        self.existingTags = existingTags
        self.connectionMode = connectionMode
        self.onSaveAttempt = onSaveAttempt
        self.onSave = onSave
        recoveryID = recoveryDraft?.id ?? EntryRecoveryDraft.reminderKey(existing: existing, kind: initialKind, connectionMode: connectionMode)
        var base = existing ?? Reminder()
        if existing == nil {
            base.kind = initialKind
            if initialKind == .event { base.dueDate = Date() }
        }
        self.initialEntry = base
        let recovered = recoveryDraft ?? EntryDraftStore.shared.draft(for: recoveryID)
        if case .reminder(let writing) = recovered?.contents {
            _r = State(initialValue: writing.entry)
            _subtasks = State(initialValue: writing.subtasks)
            _postDraft = State(initialValue: writing.questions)
            _tagDraft = State(initialValue: writing.tagDraft)
            _recoveryImageData = State(initialValue: writing.imageData)
            _pickedImage = State(initialValue: writing.imageData.flatMap(UIImage.init(data:)) ?? LocalImageStore.load(writing.entry.imageLocalPath))
            return
        }
        _r = State(initialValue: base)
        _subtasks = State(initialValue: base.subtasks)
        _postDraft = State(initialValue: PostEntryDraft(entry: base, fixedTheme: connectionMode ? ConnectionEntry.theme : nil))
        _pickedImage = State(initialValue: LocalImageStore.load(base.imageLocalPath))
    }

    var body: some View {
        NavigationStack {
            Form {
                if !connectionMode {
                    Section {
                        Picker(EntryFormCopy.destinationPickerTitle, selection: $r.kind) {
                            ForEach(ReminderKind.allCases) { Text($0.segmentLabel).tag($0) }
                        }
                        .pickerStyle(.segmented)
                    }
                    .listRowBackground(Brand.card)
                }

                unifiedEntrySections
            }
            #if !targetEnvironment(macCatalyst)
            .font(.system(size: 17, weight: .regular))
            .dynamicTypeSize(.large)
            .environment(\.legibilityWeight, .regular)
            #endif
            .scrollContentBackground(.hidden)
            .background(SavyTheme.contentBackground.ignoresSafeArea())
            .foregroundStyle(SavyTheme.ink)
            .accessibilityIdentifier(connectionMode ? "connectionEntryForm" : "sharedEntryForm")
            .tint(Brand.crimson)
            // The keyboard row sits on top of the keyboard while any box has the cursor.
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: 0) {
                    EntryShareBar(content: shareContent, isEnabled: !isSaving,
                                  bottomPadding: RootHomeLayout.bottomNavigationBottomPadding)
                    if Self.showsKeyboardRow, activeField != nil { keyboardRow }
                }
            }
            // Header mirrors the Title as you type — the type name until the first character, then
            // the live title at full size. Compact icon buttons leave it more room.
            .savyPageTitle(r.title.trimmingCharacters(in: .whitespaces).isEmpty ? entryLabel : r.title,
                           color: SavyTheme.sheetHeaderTitle)
            .sheet(isPresented: $showsAIHistory) {
                AIHistoryView(entry: $r, form: shareContent.entireForm)
                    .preferredColorScheme(colorScheme)
                    .environment(\.colorScheme, colorScheme)
            }
            // Replies finish outside this view; take them whenever they land, including after relaunch.
            .onAppear { takeFinishedReplies() }
            .onReceive(aiJobs.$finished.receive(on: DispatchQueue.main)) { _ in takeFinishedReplies() }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { cancel() } label: {
                        Image(systemName: "xmark.circle").font(.system(size: 22))
                    }
                    .tint(SavyTheme.ink)
                    .accessibilityLabel("Cancel")
                    .disabled(isSaving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button { commit() } label: {
                        SaveDiskIcon(size: 24)
                    }
                    .accessibilityLabel("Save")
                    .disabled(isSaving)
                }
            }
            .toolbarBackground(SavyTheme.contentBackground, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .onChange(of: photoItem) { _, item in loadPhoto(item) }
            .onChange(of: recoveryContents) { _, _ in saveRecoveryDraft(force: true) }
            .onChange(of: scenePhase) { _, phase in
                if phase != .active { saveRecoveryDraft() }
            }
            // Auto-save: if the form is swiped away (not via Cancel) and has content, keep it.
            .onDisappear { closeWatch.gone = true; saveRecoveryDraft(); autosaveIfNeeded() }
            .alert("Couldn't save \(entryLabel)", isPresented: $saveFailed) {
                Button("OK", role: .cancel) { }
            } message: {
                Text(saveErrorMessage)
            }
        }
        .sheet(isPresented: $showsSchedule) {
            ReminderScheduleView(entry: r, onSave: {
                r = $0
                r.scheduleSyncVersion = 1
            }, onRemove: {
                r.schedule = nil
                r.scheduleSyncVersion = 1
                r.dueDate = nil
                r.dueTime = nil
                r.endTime = nil
                r.deferDate = nil
                r.repeatRule = .none
            })
            .preferredColorScheme(colorScheme)
            .environment(\.colorScheme, colorScheme)
        }
        .sheet(item: $invitationEntry, onDismiss: { dismiss() }) { entry in
            ScheduleInvitationComposer(reminder: entry, organizerEmail: entry.schedule?.organizerEmail ?? "") { _, error in
                if let error { NotificationScheduler.status.errorMessage = error.localizedDescription }
                invitationEntry = nil
            }
            .preferredColorScheme(colorScheme)
            .environment(\.colorScheme, colorScheme)
        }
        .overlay { if showSaved { savedToast } }
        // Keep Connection writing onscreen until Save succeeds or the user chooses Cancel.
        .interactiveDismissDisabled(isSaving || (!committed && (initialEntry.schedule != nil || (hasContent && (connectionMode || r.schedule != nil)))))
        .savyMacFormSheet()
        #if targetEnvironment(macCatalyst)
        .overlayPreferenceValue(MacMenuAnchorKey.self) { menus in
            GeometryReader { geometry in
                if let menu = menus.last {
                    let anchor = geometry[menu.anchor]
                    let height = min(menu.size.height, geometry.size.height - 24)
                    let x = max(12, min(anchor.maxX - menu.size.width,
                                        geometry.size.width - menu.size.width - 12))
                    let below = anchor.maxY + 8
                    let above = anchor.minY - height - 8
                    let y = max(12, min(below + height <= geometry.size.height - 12 ? below : above,
                                        geometry.size.height - height - 12))
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture { menu.dismiss() }
                        .accessibilityHidden(true)
                    menu.content
                        .frame(width: menu.size.width, height: height)
                        .shadow(color: .black.opacity(0.16), radius: 16, y: 6)
                        .position(x: x + menu.size.width / 2, y: y + height / 2)
                }
            }
        }
        #endif
    }

    /// Brief confirmation shown when the Save button is tapped (not on swipe-to-save).
    private var savedToast: some View {
        ZStack {
            Color.black.opacity(0.12).ignoresSafeArea()
            VStack(spacing: 12) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 46)).foregroundStyle(Brand.crimson)
                Text(connectionMode ? "Saved" : "Harnessed!").font(Brand.serif(30)).foregroundStyle(SavyTheme.ink)
            }
            .padding(.horizontal, 40).padding(.vertical, 30)
            .background(SavyTheme.cardSurface, in: RoundedRectangle(cornerRadius: 22))
            .shadow(color: .black.opacity(0.2), radius: 28, y: 12)
        }
        .transition(.opacity)
    }

    // MARK: - Shared entry flow

    private var entryLabel: String { connectionMode ? "Connection" : r.kind.label }
    private var hasDecideQuestions: Bool { true }
    private var fixedDecideTheme: PostTheme? { connectionMode ? ConnectionEntry.theme : nil }

    private var shareContent: EntryShareContent {
        var entry = r
        entry.visualTemplates = visualDraft
        postDraft.apply(to: &entry)
        entry.subtasks = subtasks
        entry.tags = EntryShareContent.tags(r.tags, pending: tagDraft)
        var scheduleMetadata: [String]?
        if let schedule = entry.schedule {
            let zone = TimeZone(identifier: schedule.timeZoneIdentifier) ?? .current
            scheduleMetadata = [
                "Starts: \(EntryShareContent.dateText(schedule.startDate, includesTime: !schedule.isAllDay, timeZone: zone))",
                "Ends: \(EntryShareContent.dateText(schedule.endDate, includesTime: !schedule.isAllDay, timeZone: zone))",
                "All-day: \(schedule.isAllDay ? "Yes" : "No")",
                "Time zone: \(schedule.timeZoneIdentifier)",
                "Alert: \(schedule.alert.label)",
                "Calendar: \(CalendarScheduleBridge.shared.calendarLabel(id: schedule.calendarIdentifier))",
            ]
            if schedule.travelTimeMinutes > 0 {
                scheduleMetadata?.append("Travel time: \(schedule.travelTimeMinutes) minutes")
            }
            if let invitees = schedule.invitees, !invitees.isEmpty {
                scheduleMetadata?.append("Invitees: \(invitees.joined(separator: ", "))")
            }
            if let organizer = schedule.organizerEmail, !organizer.isEmpty {
                scheduleMetadata?.append("Organizer: \(organizer)")
            }
        }
        var additionalMetadata: [String] = []
        if let number = entry.postNumber { additionalMetadata.append("Social number: \(number)") }
        if entry.marksClearSignOfSuccess == true { additionalMetadata.append("Clear Signs of Success: Yes") }
        if entry.marksCompounding == true { additionalMetadata.append("Compounding: Yes") }
        return EntryShareContent(entry: entry, sourceApp: "SAVY", entryLabel: entryLabel,
                                 whenIAm: entry.whenIAm ?? "", scheduleMetadata: scheduleMetadata,
                                 additionalMetadata: additionalMetadata,
                                 isDraft: existing == nil || entry != existing)
    }

    @ViewBuilder private var unifiedEntrySections: some View {
        // A Watch recording leads, so the written words below can be checked against it.
        if WatchRecordingFiles.url(for: r.id) != nil {
            Section {
                WatchRecordingRow(entryID: r.id)
            }
            .listRowBackground(Brand.card)
        }

        // Every entry leads with its theme and Decide questions, followed by shared fields.
        if hasDecideQuestions {
            postThemeSection
            postDecideSection
        }

        visualTemplatesSection

        Section {
            delegateField(EntryFormCopy.wantPrompt, text: delegateTitleBinding,
                          identifier: "Title", field: .title, symbol: "target")
            delegateField(EntryFormCopy.whenPrompt, text: whenIAmBinding,
                          identifier: "WhenIAm", field: .whenIAm, symbol: "lightbulb")
            delegateField(EntryFormCopy.donePrompt, text: $r.outcome,
                          identifier: "DoneLooksLike", field: .doneLooksLike, symbol: "checkmark.circle")
        } header: { sectionHeader(EntryFormCopy.delegateHeader) }
        .listRowBackground(Brand.card)

        answerSection

        stepsSection

        organizationSection

        Section {
            priorityGroup
            energyGroup
        } header: { sectionHeader(EntryFormCopy.chooseHeader) }
        .listRowBackground(Brand.card)

        Section {
            Button { showsSchedule = true } label: {
                HStack(spacing: 12) {
                    Label {
                        Text("Date")
                    } icon: {
                        Image(systemName: "calendar")
                            .foregroundStyle(SavyTheme.ink)
                    }
                    .foregroundStyle(SavyTheme.ink)
                    Spacer()
                    Text(r.whenLabel ?? "Choose a date")
                        .foregroundStyle(Brand.crimson)
                        .multilineTextAlignment(.trailing)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Brand.crimson)
                }
            }
            .accessibilityIdentifier("openSchedule")
            if r.schedule?.invitees?.isEmpty == false {
                Button { commit(sendInvitations: true) } label: {
                    Label {
                        Text("Save & Send Invitations")
                    } icon: {
                        Image(systemName: "envelope")
                            .foregroundStyle(Brand.crimson)
                    }
                    .foregroundStyle(Brand.crimson)
                }
                .disabled(isSaving)
                .accessibilityIdentifier("sendScheduleInvitations")
            }
        } header: { sectionHeader(EntryFormCopy.scheduleHeader) }
        .listRowBackground(Brand.card)

        Section {
            imageRow
        } header: { sectionHeader("Details") }
        .listRowBackground(Brand.card)
    }

    // MARK: - Post: Theme + Decide

    private var selectedPostTheme: PostTheme {
        postDraft.theme
    }

    private var postThemeSection: some View {
        Section {
            if connectionMode {
                Label {
                    Text(selectedPostTheme.name)
                } icon: {
                    Image(systemName: selectedPostTheme.questions.first?.symbol ?? "lightbulb")
                        .foregroundStyle(Brand.crimson)
                }
                .foregroundStyle(Brand.crimson)
                .accessibilityIdentifier("connectionTheme")
            } else {
                #if targetEnvironment(macCatalyst)
                MacFormMenu(
                    title: EntryFormCopy.themeTitle,
                    selection: Binding(
                        get: { postDraft.themeID },
                        set: { postDraft.selectTheme($0) }
                    ),
                    options: PostThemeCatalog.themes.map {
                        MacFormChoice(id: $0.id, title: $0.name,
                                      symbol: $0.questions.first?.symbol ?? "list.bullet")
                    },
                    identifier: "PostTheme"
                )
                #else
                Picker(selection: Binding(get: { postDraft.themeID }, set: { postDraft.selectTheme($0) })) {
                    ForEach(PostThemeCatalog.themes) { theme in
                        Label {
                            Text(theme.name)
                        } icon: {
                            Image(uiImage: formPickerIcon(theme.questions.first?.symbol ?? "list.bullet"))
                        }
                        .tag(theme.id)
                    }
                } label: {
                    Label {
                        Text(EntryFormCopy.themeTitle)
                    } icon: {
                        Image(systemName: "list.bullet")
                            .foregroundStyle(SavyTheme.ink)
                    }
                    .foregroundStyle(SavyTheme.ink)
                }
                .pickerStyle(.menu)
                .tint(Brand.crimson)
                .accessibilityIdentifier("PostTheme")
                #endif
            }
        }
        .listRowBackground(Brand.card)
    }

    private func formPickerIcon(_ symbol: String) -> UIImage {
        let configuration = UIImage.SymbolConfiguration(pointSize: 16, weight: .regular)
        // Native menus otherwise retint symbols; preserve the exact form icon color.
        let resolvedColor = UIColor(SavyTheme.ink).resolvedColor(
            with: UITraitCollection(userInterfaceStyle: colorScheme == .dark ? .dark : .light)
        )
        return (UIImage(systemName: symbol, withConfiguration: configuration) ?? UIImage())
            .withTintColor(resolvedColor, renderingMode: .alwaysOriginal)
    }

    #if targetEnvironment(macCatalyst)
    private struct MacFormChoice: Identifiable {
        let id: String
        let title: String
        let symbol: String?
    }

    private struct MacMenuAnchor {
        let anchor: Anchor<CGRect>
        let size: CGSize
        let content: AnyView
        let dismiss: () -> Void
    }

    private struct MacMenuAnchorKey: PreferenceKey {
        static var defaultValue: [MacMenuAnchor] { [] }
        static func reduce(value: inout [MacMenuAnchor], nextValue: () -> [MacMenuAnchor]) {
            value.append(contentsOf: nextValue())
        }
    }

    // Keep the panel inside the form's coordinate and typography environment.
    // Native desktop menus/popovers replace the phone's layout and scaling.
    private struct MacFormMenu: View {
        let title: String
        @Binding var selection: String
        let options: [MacFormChoice]
        let identifier: String
        var leadingSymbol = "list.bullet"
        var showsSelectedSymbol = true
        var isAction = false
        @State private var showsChoices = false
        @State private var keyboardChoice: String?

        private var menuPointSize: CGFloat { UIFont.preferredFont(forTextStyle: .body).pointSize }
        // Match the phone menu's proportions using the Mac's existing body metric.
        private var menuScale: CGFloat { menuPointSize / 17 }

        private var selected: MacFormChoice? {
            options.first { $0.id == selection }
        }

        private var panelWidth: CGFloat {
            let font = UIFont.systemFont(ofSize: menuPointSize, weight: .semibold)
            let longest = options.map {
                ($0.title as NSString).size(withAttributes: [.font: font]).width
            }.max() ?? 0
            return min(320 * menuScale, max(224 * menuScale, ceil(longest) + 104 * menuScale))
        }

        var body: some View {
            Button {
                keyboardChoice = nil
                showsChoices.toggle()
            } label: {
                HStack {
                    Label {
                        Text(title)
                            .foregroundStyle(isAction ? Brand.crimson : SavyTheme.ink)
                    } icon: {
                        Image(systemName: leadingSymbol)
                            .foregroundStyle(isAction ? Brand.crimson : SavyTheme.ink)
                    }
                    Spacer(minLength: 12)
                    HStack(spacing: 4) {
                        if !isAction {
                            if showsSelectedSymbol {
                                Image(systemName: selected?.symbol ?? "list.bullet")
                                    .font(.system(size: 16, weight: .regular))
                                    .foregroundStyle(Brand.crimson)
                            }
                            Text(selected?.title ?? "")
                        }
                        Image(systemName: "chevron.up.chevron.down")
                            .imageScale(.small)
                    }
                    .foregroundStyle(Brand.crimson)
                    .anchorPreference(key: MacMenuAnchorKey.self, value: .bounds) { anchor in
                        showsChoices ? [MacMenuAnchor(
                            anchor: anchor,
                            size: CGSize(width: panelWidth, height: min(CGFloat(options.count) * 38 + 16, 540) * menuScale),
                            content: AnyView(choicePanel),
                            dismiss: { showsChoices = false }
                        )] : []
                    }
                }
                .font(.body)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(title)
            .accessibilityValue(isAction ? "" : selected?.title ?? "")
            .accessibilityIdentifier(identifier)
        }

        private var choicePanel: some View {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(options) { option in
                            Button {
                                selection = option.id
                                showsChoices = false
                            } label: {
                                HStack(spacing: 10 * menuScale) {
                                    if !isAction {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 13 * menuScale, weight: .semibold))
                                            .opacity(selection == option.id ? 1 : 0)
                                            .frame(width: 14 * menuScale)
                                            .accessibilityHidden(true)
                                    }
                                    if let symbol = option.symbol {
                                        Image(systemName: symbol)
                                            .font(.system(size: menuPointSize, weight: .regular))
                                            .foregroundStyle(SavyTheme.ink)
                                            .frame(width: 22 * menuScale)
                                            .accessibilityHidden(true)
                                    }
                                    Text(option.title)
                                        .font(.system(size: menuPointSize, weight: .semibold))
                                        .fixedSize(horizontal: false, vertical: true)
                                    Spacer(minLength: 0)
                                }
                                .foregroundStyle(SavyTheme.ink)
                                .frame(maxWidth: .infinity, minHeight: 38 * menuScale, alignment: .leading)
                                .padding(.horizontal, 16 * menuScale)
                                .background(keyboardChoice == option.id ? Brand.crimson.opacity(0.09) : .clear)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(option.title)
                            .accessibilityAddTraits(!isAction && selection == option.id ? .isSelected : [])
                            .accessibilityIdentifier("\(identifier)Choice-\(option.id)")
                            .id(option.id)
                        }
                    }
                    .padding(.vertical, 8 * menuScale)
                }
                .onAppear {
                    if !isAction { proxy.scrollTo(selection, anchor: .center) }
                }
                .onChange(of: keyboardChoice) { _, id in
                    if let id { proxy.scrollTo(id, anchor: .center) }
                }
            }
            .frame(width: panelWidth)
            .background {
                MacMenuPresentation(
                    move: { moveKeyboardChoice($0) },
                    select: {
                        if isAction {
                            if let id = keyboardChoice ?? options.first?.id,
                               !id.isEmpty, options.contains(where: { $0.id == id }) {
                                selection = id
                            }
                        } else {
                            selection = keyboardChoice ?? selection
                        }
                        showsChoices = false
                    },
                    dismiss: { showsChoices = false }
                )
                .allowsHitTesting(false)
            }
            .background { Brand.card.opacity(0.65).background(SavyTheme.cardSurface) }
            .clipShape(RoundedRectangle(cornerRadius: 32 * menuScale))
            .overlay {
                RoundedRectangle(cornerRadius: 32 * menuScale)
                    .strokeBorder(SavyTheme.surfaceBorder, lineWidth: 0.5)
                    .allowsHitTesting(false)
            }
            .accessibilityIdentifier("\(identifier)Choices")
        }

        private func moveKeyboardChoice(_ offset: Int) {
            guard !options.isEmpty else { return }
            if isAction, keyboardChoice == nil {
                keyboardChoice = offset < 0 ? options.last?.id : options.first?.id
                return
            }
            let index = options.firstIndex { $0.id == (keyboardChoice ?? selection) } ?? 0
            keyboardChoice = options[min(max(index + offset, 0), options.count - 1)].id
        }
    }

    /// Keep arrow/Return/Escape keys inside the open choices instead of the entry editor.
    private struct MacMenuPresentation: UIViewControllerRepresentable {
        let move: (Int) -> Void
        let select: () -> Void
        let dismiss: () -> Void

        func makeUIViewController(context: Context) -> Controller { Controller() }

        func updateUIViewController(_ controller: Controller, context: Context) {
            controller.move = move
            controller.select = select
            controller.dismissMenu = dismiss
        }

        final class Controller: UIViewController {
            var move: (Int) -> Void = { _ in }
            var select: () -> Void = {}
            var dismissMenu: () -> Void = {}

            override func loadView() {
                view = UIView()
                view.backgroundColor = .clear
                view.isUserInteractionEnabled = false
            }

            override var canBecomeFirstResponder: Bool { true }

            override func viewDidAppear(_ animated: Bool) {
                super.viewDidAppear(animated)
                becomeFirstResponder()
            }

            override var keyCommands: [UIKeyCommand]? {
                let commands = [
                    UIKeyCommand(input: UIKeyCommand.inputUpArrow, modifierFlags: [], action: #selector(up)),
                    UIKeyCommand(input: UIKeyCommand.inputDownArrow, modifierFlags: [], action: #selector(down)),
                    UIKeyCommand(input: "\r", modifierFlags: [], action: #selector(choose)),
                    UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(close))
                ]
                commands.forEach { $0.wantsPriorityOverSystemBehavior = true }
                return commands
            }

            @objc private func up() { move(-1) }
            @objc private func down() { move(1) }
            @objc private func choose() { select() }
            @objc private func close() { dismissMenu() }
        }
    }
    #endif

    private var postDecideSection: some View {
        Section {
            ForEach(postDraft.answers.indices, id: \.self) { index in
                let question = selectedPostTheme.questions.indices.contains(index) ? selectedPostTheme.questions[index] : nil
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: question?.symbol ?? "text.bubble")
                        .font(Self.decideIconFont)
                        .foregroundStyle(Brand.crimson)
                        .frame(width: 24)
                    PredictiveWritingField(
                        text: postAnswerBinding(index),
                        isFocused: decideFocus == index,
                        label: question?.prompt ?? "Decide",
                        identifier: "DecideAnswer\(index)",
                        movesCursorPastQuestion: true,
                        onFocusChange: { editing in
                            if editing {
                                decideFocus = index
                            } else if decideFocus == index {
                                decideFocus = nil
                            }
                        }
                    )
                    .id("\(postDraft.themeID)-\(index)")
                    .alignmentGuide(.firstTextBaseline) { _ in
                        PredictiveWritingField.writingFont.ascender
                    }
                }
                .padding(.top, Self.decideQuestionTopPadding)
            }
        } header: { sectionHeader(EntryFormCopy.decideHeader) }
        .listRowBackground(Brand.card)
    }

    // Preserve the Mac form treatment approved on October 23.
    #if targetEnvironment(macCatalyst)
    private static let decideQuestionTopPadding: CGFloat = 8
    private static let decideIconFont: Font = .body
    private static let questionFont: Font = .body
    #else
    private static let decideQuestionTopPadding: CGFloat = 0
    private static let decideIconFont: Font = .system(size: 16)
    private static let questionFont: Font = .system(size: 17, weight: .regular)
    #endif

    /// The field contains both question and answer; its question is editable saved content.
    private func postAnswerBinding(_ index: Int) -> Binding<String> {
        let themeID = postDraft.themeID
        return Binding(
            get: { postDraft.answers.indices.contains(index) ? postDraft.answers[index] : "" },
            set: {
                guard postDraft.themeID == themeID else { return }
                postDraft.setAnswer($0, at: index)
            }
        )
    }

    // MARK: - Visual templates

    private var visualDraft: VisualTemplateDraft { r.visualTemplates ?? VisualTemplateDraft() }
    private var visualFormatChoices: [VisualTemplate] {
        let selected = visualDraft.format
        let formats = VisualTemplateCatalog.formats
        return formats.contains { $0.id == selected.id } ? formats : [selected] + formats
    }
    private let visualSymbols = SendToAI.visualSymbols

    private var visualTemplatesSection: some View {
        Section {
            #if targetEnvironment(macCatalyst)
            MacFormMenu(
                title: "Visual",
                selection: Binding(
                    get: { visualDraft.selectedFormatID },
                    set: { formatID in
                        moveCursor(to: nil)
                        var draft = visualDraft
                        draft.selectFormat(formatID)
                        r.visualTemplates = draft
                    }
                ),
                options: visualFormatChoices.map {
                    MacFormChoice(id: $0.id, title: $0.name, symbol: $0.symbol)
                },
                identifier: "VisualFormat"
            )
            #else
            Picker(selection: Binding(
                get: { visualDraft.selectedFormatID },
                set: { formatID in
                    moveCursor(to: nil)
                    var draft = visualDraft
                    draft.selectFormat(formatID)
                    r.visualTemplates = draft
                }
            )) {
                ForEach(visualFormatChoices) { format in
                    Label {
                        Text(format.name)
                    } icon: {
                        Image(uiImage: formPickerIcon(format.symbol))
                    }
                    .tag(format.id)
                }
            } label: {
                Label {
                    Text("Visual")
                } icon: {
                    Image(systemName: "list.bullet")
                        .foregroundStyle(SavyTheme.ink)
                }
                .foregroundStyle(SavyTheme.ink)
            }
            .pickerStyle(.menu)
            .tint(Brand.crimson)
            .accessibilityIdentifier("VisualFormat")
            .accessibilityValue(visualDraft.format.name)
            #endif
            ForEach(0..<4, id: \.self) { index in
                let prompt = visualDraft.questions[index]
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: visualSymbols[index])
                        .font(Self.decideIconFont)
                        .foregroundStyle(Brand.crimson)
                        .frame(width: 24, height: PredictiveWritingField.writingFont.lineHeight)
                        .onTapGesture { moveCursor(to: .visual(index)) }
                    VStack(alignment: .leading, spacing: 0) {
                        Text(prompt.isEmpty ? "?" : prompt)
                            .font(Self.questionFont)
                            .foregroundStyle(SavyTheme.ink)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                            .onTapGesture { moveCursor(to: .visual(index)) }
                            .accessibilityIdentifier("VisualQuestion\(index)")
                        PredictiveWritingField(
                            text: visualAnswerBinding(index),
                            isFocused: visualFocus == index,
                            label: prompt.isEmpty ? "Answer \(index + 1)" : prompt,
                            identifier: "VisualAnswer\(index)",
                            minimumLines: 2,
                            onFocusChange: { editing in
                                if editing {
                                    decideFocus = nil
                                    visualFocus = index
                                } else if visualFocus == index {
                                    visualFocus = nil
                                }
                            }
                        )
                        .id("visual-\(visualDraft.selectedFormatID)-\(index)")
                    }
                }
                .contentShape(Rectangle())
                .simultaneousGesture(TapGesture().onEnded {
                    if visualFocus != index { moveCursor(to: .visual(index)) }
                })
                .padding(.top, Self.decideQuestionTopPadding)
            }
            sendToAIRow
        }
        .listRowBackground(Brand.card)
    }

    // MARK: - Send to AI

    /// Adam, 2026-11-07: "I am forced to start every fucking conversation from a blank page."
    /// The filled-in form is the message. Claude, ChatGPT or both; the reply comes back into the
    /// Answer box below Delegate, in the form's own shape.
    private var isSendingToAI: Bool { aiJobs.isSending(r.id) }
    private var sendToAIError: String? { aiJobs.failures[r.id] }

    private var sendToAIRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            AIProviderChooser(selection: $aiProviders)
                .onChange(of: aiProviders) { _, chosen in SendToAI.selectedProviders = chosen }
            Button {
                moveCursor(to: nil)
                sendToAI()
            } label: {
                HStack(spacing: 10) {
                    if isSendingToAI {
                        ProgressView().tint(Brand.crimson).frame(width: 24)
                    } else {
                        Image(systemName: "paperplane.fill")
                            .font(Self.decideIconFont)
                            .foregroundStyle(Brand.crimson)
                            .frame(width: 24)
                    }
                    Text(isSendingToAI ? "Asking…" : "Send to AI")
                        .font(Self.questionFont)
                        .foregroundStyle(Brand.crimson)
                    Spacer()
                }
            }
            .buttonStyle(.plain)
            .disabled(isSendingToAI || isSaving || aiProviders.isEmpty)
            .accessibilityIdentifier("SendToAI")
            if sendToAIError != nil, aiJobs.hasPending(r.id), !isSendingToAI {
                Button { aiJobs.retry(r.id) } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "arrow.clockwise")
                            .font(Self.decideIconFont)
                            .foregroundStyle(Brand.crimson)
                            .frame(width: 24)
                        Text("Try again")
                            .font(Self.questionFont)
                            .foregroundStyle(Brand.crimson)
                        Spacer()
                    }
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("SendToAIRetry")
            }
        }
        .padding(.top, Self.decideQuestionTopPadding)
    }

    private func sendToAI() {
        let questions = SendToAI.questions(for: {
            var entry = r
            entry.visualTemplates = visualDraft
            postDraft.apply(to: &entry)
            return entry
        }())
        let message = SendToAI.message(form: shareContent.entireForm, chain: [], followUp: [])
        aiJobs.send(entryID: r.id, providers: aiProviders, parentID: nil,
                    questions: questions, followUp: [], message: message)
    }

    private func takeFinishedReplies() {
        let replies = aiJobs.take(for: r.id)
        guard !replies.isEmpty else { return }
        r.aiExchanges = (r.aiExchanges ?? []) + replies
    }

    private func answerBinding(_ index: Int) -> Binding<String> {
        Binding(
            get: { r.aiAnswers?[index] ?? "" },
            set: { text in
                guard var exchanges = r.aiExchanges, var last = exchanges.popLast(),
                      last.answers.indices.contains(index) else { return }
                last.answers[index] = text
                r.aiExchanges = exchanges + [last]
            }
        )
    }

    /// Adam, 2026-11-07: "Form follows function". The latest reply has the form's own shape: each
    /// question again with its icon, the answer under it. Questions are the ones frozen on the reply.
    @ViewBuilder private var answerSection: some View {
        if let latest = r.aiExchanges?.last {
            Section {
                if let sendToAIError {
                    Text(sendToAIError).font(Self.questionFont).foregroundStyle(Brand.crimson)
                        .fixedSize(horizontal: false, vertical: true)
                }
                let questions = latest.questions.isEmpty ? SendToAI.questions(for: r) : latest.questions
                ForEach(Array(latest.answers.indices), id: \.self) { (index: Int) in
                    let question = questions.indices.contains(index) ? questions[index] : AIQuestion(prompt: "Answer", symbol: "sparkles")
                    delegateField(question.prompt, text: answerBinding(index),
                                  identifier: "Answer\(index)", field: .answer(index), symbol: question.symbol)
                }
                Button { showsAIHistory = true } label: {
                    HStack(spacing: 12) {
                        Label {
                            Text("History")
                        } icon: {
                            Image(systemName: "clock")
                                .foregroundStyle(SavyTheme.ink)
                        }
                        .foregroundStyle(SavyTheme.ink)
                        Spacer()
                        Text(Self.exchangeCount(r.aiExchanges?.count ?? 0))
                            .foregroundStyle(Brand.crimson)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Brand.crimson)
                    }
                }
                .accessibilityIdentifier("AIHistory")
            } header: { sectionHeader("Answer · \(latest.provider)") }
            .listRowBackground(Brand.card)
        } else if let sendToAIError {
            Section {
                Text(sendToAIError).font(Self.questionFont).foregroundStyle(Brand.crimson)
                    .fixedSize(horizontal: false, vertical: true)
            } header: { sectionHeader("Answer") }
            .listRowBackground(Brand.card)
        }
    }

    private static func exchangeCount(_ count: Int) -> String {
        count == 1 ? "1 exchange" : "\(count) exchanges"
    }

    private func visualAnswerBinding(_ index: Int) -> Binding<String> {
        let formatID = visualDraft.selectedFormatID
        return Binding(
            get: { visualDraft.answers[index] },
            set: { text in
                guard visualDraft.selectedFormatID == formatID else { return }
                var draft = visualDraft
                draft.setAnswer(text, at: index)
                r.visualTemplates = draft
            }
        )
    }

    // MARK: - Keyboard row

    /// Adam, 2026-09-26: "why can't it replace the word prediction I never fucking use?" It can't.
    /// With autocorrection off in this form, iOS 27 still kept its suggestion bar above the keys,
    /// empty. Turning prediction off won no space and cost autocorrect and gray completion, so
    /// prediction stays on and the row sits on top of Apple's bar. The Mac has no keyboard to ride.
    #if targetEnvironment(macCatalyst)
    private static let showsKeyboardRow = false
    #else
    private static let showsKeyboardRow = true
    #endif

    /// Every box the cursor can sit in, in the order the keyboard row walks them.
    private enum EntryField: Hashable {
        case decide(Int)
        case visual(Int)
        case title
        case whenIAm
        case doneLooksLike
        case answer(Int)
        case step(UUID)
        case tag
    }

    /// The row that rides on top of the keyboard — Adam, 2026-09-26: "a row of buttons that
    /// could be used for quickly navigating different sections with a form without leaving the
    /// keyboard area". Up and down step box to box, the Decide icons jump straight to their
    /// question, Done drops the keyboard and the row with it. Seven buttons on a four-question
    /// theme, eight on The 5 Ws; Reminder, Action and Calendar get the three-button row.
    ///
    /// The row is the form's own bar, not Apple's keyboard toolbar: Apple's toolbar pushed
    /// Done out of sight when The 5 Ws put eight buttons in it. Fixed 38-point buttons keep all
    /// eight on the narrowest iPhone, and the bar is 40 points tall.
    private var keyboardRow: some View {
        HStack(spacing: 0) {
            keyboardRowButton("chevron.up", label: "Previous box", id: "KeyboardRowUp") { moveFocus(by: -1) }
            keyboardRowButton("chevron.down", label: "Next box", id: "KeyboardRowDown") { moveFocus(by: 1) }

            Spacer(minLength: 4)
            if hasDecideQuestions {
                // The same icons that sit beside each question in the form, so no reading is needed.
                ForEach(postDraft.answers.indices, id: \.self) { index in
                    let question = selectedPostTheme.questions.indices.contains(index) ? selectedPostTheme.questions[index] : nil
                    keyboardRowButton(question?.symbol ?? "text.bubble",
                                      label: question?.prompt ?? "Decide \(index + 1)",
                                      id: "KeyboardRowDecide\(index)") { moveCursor(to: .decide(index)) }
                }
                Spacer(minLength: 4)
            }

            Button { moveCursor(to: nil) } label: {
                Text("Done")
                    .font(.system(size: 17, weight: .semibold))
                    .padding(.horizontal, 10)
                    .frame(height: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Brand.crimson)
            .accessibilityIdentifier("KeyboardRowDone")
        }
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity)
        .frame(height: 40)
        .background(SavyTheme.cardSurface)
        .overlay(alignment: .top) { Divider() }
    }

    private func keyboardRowButton(_ symbol: String, label: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .medium))
                .frame(width: 38, height: 40)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(Brand.crimson)
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }

    /// The boxes in form order: Decide, Visual templates, Delegate, Steps, then the tag box.
    private var fieldOrder: [EntryField] {
        var order: [EntryField] = []
        if hasDecideQuestions {
            order += postDraft.answers.indices.map { EntryField.decide($0) }
        }
        order += (0..<4).map { EntryField.visual($0) }
        order += [.title, .whenIAm, .doneLooksLike]
        order += (r.aiAnswers ?? []).indices.map { EntryField.answer($0) }
        order += subtasks.map { EntryField.step($0.id) }
        order.append(.tag)
        return order
    }

    /// One box up or down. At either end the row does nothing.
    private func moveFocus(by step: Int) {
        let order = fieldOrder
        guard let current = activeField, let index = order.firstIndex(of: current) else {
            moveCursor(to: order.first)
            return
        }
        let next = index + step
        guard order.indices.contains(next) else { return }
        moveCursor(to: order[next])
    }

    /// The box that has the cursor, whether it is a SwiftUI box or a UIKit Decide box.
    private var activeField: EntryField? {
        if let index = visualFocus { return .visual(index) }
        if let index = decideFocus { return .decide(index) }
        return focusedField
    }

    /// Puts the cursor in one box, or nowhere. Decide boxes are UIKit, the rest are SwiftUI.
    private func moveCursor(to field: EntryField?) {
        switch field {
        case .decide(let index)?:
            // The UIKit box takes the cursor itself; clearing SwiftUI's focus here as well
            // would dismiss the keyboard out from under it.
            visualFocus = nil
            decideFocus = index
        case .visual(let index)?:
            decideFocus = nil
            visualFocus = index
        case let other?:
            visualFocus = nil
            decideFocus = nil
            focusedField = other
        case nil:
            visualFocus = nil
            decideFocus = nil
            focusedField = nil
        }
    }

    // MARK: - Reusable field groups

    /// Delegate keeps its question visible while the answer grows directly underneath.
    private func delegateField(_ prompt: String, text: Binding<String>, identifier: String,
                               field: EntryField, symbol: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol)
                .font(Self.decideIconFont)
                .foregroundStyle(Brand.crimson)
                .frame(width: 24, height: PredictiveWritingField.writingFont.lineHeight)
                .onTapGesture { moveCursor(to: field) }
            VStack(alignment: .leading, spacing: 0) {
                Text(prompt)
                    .font(Self.questionFont)
                    .foregroundStyle(SavyTheme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture { moveCursor(to: field) }
                    .accessibilityIdentifier("DelegateQuestion\(identifier)")
                TextField("", text: text, axis: .vertical)
                    .lineLimit(1...)
                    .textFieldStyle(.plain)
                    .foregroundStyle(SavyTheme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(minHeight: PredictiveWritingField.writingFont.lineHeight * 2,
                           alignment: .topLeading)
                    .focused($focusedField, equals: field)
                    .accessibilityLabel(prompt)
                    .accessibilityIdentifier(identifier)
            }
        }
        .contentShape(Rectangle())
        .simultaneousGesture(TapGesture().onEnded {
            if activeField != field { moveCursor(to: field) }
        })
        .padding(.top, Self.decideQuestionTopPadding)
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(SavyTheme.secondaryText)
    }

    private var delegateTitleBinding: Binding<String> {
        Binding(
            get: { r.title },
            set: { r.editDelegateTitle($0) }
        )
    }

    private var whenIAmBinding: Binding<String> {
        Binding(
            get: { r.whenIAm ?? "" },
            set: { r.whenIAm = $0 }
        )
    }

    private var imageRow: some View {
        let hasPickedImage = pickedImage != nil

        return HStack {
            Label {
                Text("Image")
            } icon: {
                Image(systemName: "photo")
                    .foregroundStyle(SavyTheme.ink)
            }
            .foregroundStyle(SavyTheme.ink)
            Spacer()
            if let img = pickedImage {
                Image(uiImage: img).resizable().scaledToFill()
                    .frame(width: 40, height: 40).clipShape(RoundedRectangle(cornerRadius: 8))
            }
            PhotosPicker(selection: $photoItem, matching: .images) {
                Text(hasPickedImage ? "Change" : "Add").foregroundStyle(Brand.crimson)
            }
        }
    }

    /// A single clean dropdown row for a CaseIterable enum selector.
    private func enumMenu<T: CaseIterable & Identifiable & Hashable>(
        _ title: String, icon: String, selection: Binding<T>, label: @escaping (T) -> String
    ) -> some View where T.AllCases: RandomAccessCollection {
        #if targetEnvironment(macCatalyst)
        MacFormMenu(
            title: title,
            selection: Binding(
                get: { String(describing: selection.wrappedValue.id) },
                set: { id in
                    if let value = T.allCases.first(where: { String(describing: $0.id) == id }) {
                        selection.wrappedValue = value
                    }
                }
            ),
            options: T.allCases.map {
                MacFormChoice(id: String(describing: $0.id), title: label($0), symbol: nil)
            },
            identifier: title,
            leadingSymbol: icon,
            showsSelectedSymbol: false
        )
        #else
        Picker(selection: selection) {
            ForEach(T.allCases) { Text(label($0)).tag($0) }
        } label: {
            Label {
                Text(title)
            } icon: {
                Image(systemName: icon)
                    .foregroundStyle(SavyTheme.ink)
            }
            .foregroundStyle(SavyTheme.ink)
        }
        .pickerStyle(.menu)
        .tint(Brand.crimson)
        #endif
    }

    private var priorityGroup: some View {
        enumMenu("Priority", icon: "exclamationmark.3", selection: $r.priority) { $0.label }
    }
    private var energyGroup: some View {
        enumMenu("Energy", icon: "bolt", selection: $r.energy) { $0.label }
    }
    /// One organizing area: Pattern first, then Lift and Tags at the same hierarchy level.
    private var organizationSection: some View {
        Section {
            enumMenu(EntryFormCopy.patternTitle, icon: "list.number", selection: $r.context) { $0.label }
            listGroup
            tagsEditor
        } header: { sectionHeader(EntryFormCopy.patternHeader) }
        .listRowBackground(Brand.card)
    }

    #if targetEnvironment(macCatalyst)
    private var macLiftChoices: [MacFormChoice] {
        var choices = [MacFormChoice(id: "", title: "None", symbol: nil)]
        choices += listChoices.map { MacFormChoice(id: $0, title: $0, symbol: nil) }
        if !r.listName.isEmpty, !listChoices.contains(r.listName) {
            choices.append(MacFormChoice(id: r.listName, title: r.listName, symbol: nil))
        }
        return choices
    }
    #endif

    private var listGroup: some View {
        #if targetEnvironment(macCatalyst)
        MacFormMenu(
            title: "Lift",
            selection: $r.listName,
            options: macLiftChoices,
            identifier: "Lift",
            leadingSymbol: "sparkles",
            showsSelectedSymbol: false
        )
        #else
        Picker(selection: $r.listName) {
            Text("None").tag("")
            ForEach(listChoices, id: \.self) { Text($0).tag($0) }
        } label: {
            Label {
                Text("Lift")
            } icon: {
                Image(systemName: "sparkles")
                    .foregroundStyle(SavyTheme.ink)
            }
            .foregroundStyle(SavyTheme.ink)
        }
        .pickerStyle(.menu)
        .tint(Brand.crimson)
        #endif
    }

    private var tagsEditor: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label {
                Text("Tags")
            } icon: {
                Image(systemName: "tag")
                    .foregroundStyle(SavyTheme.ink)
            }
            .foregroundStyle(SavyTheme.ink)
            HStack {
                TextField("Add a tag", text: $tagDraft)
                    .focused($focusedField, equals: .tag)
                    .onSubmit(addTag)
                    .onChange(of: tagDraft) { _, value in if value.contains(",") { addTag() } }
                Button("Add", action: addTag)
                    .foregroundStyle(Brand.crimson)
                    .disabled(tagDraft.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if !suggestedTags.isEmpty {
                #if targetEnvironment(macCatalyst)
                MacFormMenu(
                    title: "Add a recent tag",
                    selection: Binding(
                        get: { "" },
                        set: { tag in
                            if !tag.isEmpty, suggestedTags.contains(tag) { addExistingTag(tag) }
                        }
                    ),
                    options: suggestedTags.map { MacFormChoice(id: $0, title: $0, symbol: nil) },
                    identifier: "Add a recent tag",
                    leadingSymbol: "clock.arrow.circlepath",
                    showsSelectedSymbol: false,
                    isAction: true
                )
                #else
                Menu {
                    ForEach(suggestedTags, id: \.self) { tag in
                        Button(tag) { addExistingTag(tag) }
                    }
                } label: {
                    HStack {
                        Label {
                            Text("Add a recent tag")
                        } icon: {
                            Image(systemName: "clock.arrow.circlepath")
                                .foregroundStyle(Brand.crimson)
                        }
                        .foregroundStyle(Brand.crimson)
                        Spacer()
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 12))
                            .foregroundStyle(Brand.crimson)
                    }
                }
                .tint(Brand.crimson)
                #endif
            }
            if !r.tags.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(r.tags, id: \.self) { tag in
                            HStack(spacing: 4) {
                                Text(tag).font(.system(size: 15, weight: .semibold)).foregroundStyle(SavyTheme.ink)
                                Button { r.tags.removeAll { $0 == tag } } label: {
                                    Image(systemName: "xmark.circle.fill")
                                }.foregroundStyle(SavyTheme.secondaryText)
                            }
                            .padding(.vertical, 5).padding(.horizontal, 10)
                            .background(SavyTheme.adaptive(dark: 0x1E3756, light: 0xEBEBEB)).clipShape(Capsule())
                        }
                    }
                }
            }
        }
    }

    private var stepsSection: some View {
        Section {
            ForEach($subtasks) { $sub in
                HStack {
                    Image(systemName: "circle").foregroundStyle(SavyTheme.secondaryText)
                    TextField("Step", text: $sub.title)
                        .focused($focusedField, equals: .step(sub.id))
                    Button { subtasks.removeAll { $0.id == sub.id } } label: {
                        Image(systemName: "minus.circle.fill")
                    }
                    .foregroundStyle(SavyTheme.secondaryText)
                    .accessibilityIdentifier("removeStep")
                }
            }

            Button(action: addSubtask) {
                Text(EntryFormCopy.addStepTitle).foregroundStyle(Brand.crimson)
            }
        } header: {
            sectionHeader(EntryFormCopy.stepsTitle)
        }
        .listRowBackground(Brand.card)
    }

    // MARK: - Actions

    private func addSubtask() {
        let subtask = Subtask()
        subtasks.append(subtask)
        DispatchQueue.main.async { moveCursor(to: .step(subtask.id)) }
    }

    private func addTag() {
        let t = tagDraft
            .replacingOccurrences(of: ",", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "#", with: "")
        if !t.isEmpty && !r.tags.contains(t) { r.tags.append(t) }
        tagDraft = ""
    }

    /// Previously-used tags not already on this item (most-used first, supplied by the caller).
    private var suggestedTags: [String] { existingTags.filter { !r.tags.contains($0) } }

    private func addExistingTag(_ tag: String) {
        if !r.tags.contains(tag) { r.tags.append(tag) }
    }

    private func loadPhoto(_ item: PhotosPickerItem?) {
        guard let item else { return }
        Task {
            if let data = try? await item.loadTransferable(type: Data.self), let img = UIImage(data: data) {
                recoveryImageData = data
                pickedImage = img
            }
        }
    }

    private func commit(sendInvitations: Bool = false) {
        guard !isSaving else { return }
        if sendInvitations, let message = ScheduleInvitation.validationMessage(for: r, organizerEmail: r.schedule?.organizerEmail ?? "") {
            saveErrorMessage = message
            saveFailed = true
            return
        }
        if sendInvitations, !MFMailComposeViewController.canSendMail() {
            saveErrorMessage = "Add an email account in Apple Mail to send invitations. You can still save this entry."
            saveFailed = true
            return
        }
        isSaving = true
        Task { @MainActor in
            defer { isSaving = false }
            guard await persist() else { saveFailed = true; return }
            committed = true
            finishCommit(sendInvitations: sendInvitations)
        }
    }

    private func finishCommit(sendInvitations: Bool) {
        // Adam's list #7: every saved entry rides home to the Harness
        // Delegation queue through the shared iCloud pocket -- his
        // three sentences (want / when I am / done), verbatim. No new
        // menu options; the toast says where it went: "Harnessed!"
        if !connectionMode {
            HarnessDelegationWriter.write(
                want: r.title,
                think: r.whenIAm ?? "",
                done: r.outcome,
                postContext: r.postThemeID != nil
                    ? "Theme: \(r.postThemeName ?? "Theme")\n\nDecide\n\n" + r.postQuestionAndAnswers.joined(separator: "\n\n")
                    : nil
            )
            HarnessedRegistry.mark(r)
        }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        if sendInvitations {
            invitationEntry = r
            return
        }
        withAnimation(.spring(response: 0.3)) { showSaved = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.75) { dismiss(); closeOnTheMac() }
    }

    /// Save when the sheet is dismissed by swiping (not Cancel) and the user actually entered something.
    private func autosaveIfNeeded() {
        guard !committed, !cancelled, !isSaving, hasContent else { return }
        isSaving = true
        Task { @MainActor in
            defer { isSaving = false }
            if await persist() { committed = true } else { saveFailed = true }
        }
    }

    private var recoveryContents: EntryRecoveryDraft.Contents {
        .reminder(.init(original: existing, entry: r, questions: postDraft, subtasks: subtasks,
                        tagDraft: tagDraft, imageData: recoveryImageData, connectionMode: connectionMode))
    }

    private func saveRecoveryDraft(force: Bool = false) {
        guard !committed, !cancelled else { return }
        guard force || hasContent || EntryDraftStore.shared.draft(for: recoveryID) != nil else { return }
        if !EntryDraftStore.shared.save(id: recoveryID, contents: recoveryContents) {
            saveErrorMessage = "Your latest changes could not be saved to this device. Keep this form open and try Save again."
            saveFailed = true
        }
    }

    private func cancel() {
        guard EntryDraftStore.shared.remove(recoveryID) else { saveFailed = true; return }
        cancelled = true
        dismiss()
        closeOnTheMac()
    }

    /// Adam, 2026-11-10: "I can't press the X in the top left side to close the pop-up window".
    /// The X was taking the click all along. On macOS 27, `dismiss()` marks the form closed but
    /// the form can stay on screen until something else redraws the page under it. Saving
    /// redraws it, which is why Save closed the form and the X did not. If the form is still
    /// up a moment after it was told to close, take it down directly. The phone is unchanged.
    private func closeOnTheMac() {
        #if targetEnvironment(macCatalyst)
        let watch = closeWatch
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            guard !watch.gone else { return }
            SavyMacSheetCloser.closeTopSheetIfStuck()
        }
        #endif
    }

    private var hasContent: Bool {
        if connectionMode, r != initialEntry || !tagDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return true
        }
        if !r.title.trimmingCharacters(in: .whitespaces).isEmpty { return true }
        if !r.notes.isEmpty || !r.outcome.isEmpty || !(r.whenIAm ?? "").isEmpty || !r.url.isEmpty { return true }
        if hasDecideQuestions, postDraft.hasUserContent { return true }
        if visualDraft.hasUserContent { return true }
        if !r.locationName.isEmpty || !r.waitingOn.isEmpty { return true }
        if !r.tags.isEmpty { return true }
        if subtasks.contains(where: { !$0.title.trimmingCharacters(in: .whitespaces).isEmpty }) { return true }
        if r.dueDate != nil || r.deferDate != nil || r.schedule != nil || pickedImage != nil { return true }
        return false
    }

    @discardableResult private func persist() async -> Bool {
        addTag()
        if let pickedImage {
            r.imageLocalPath = LocalImageStore.save(pickedImage)
        }
        if let schedule = r.schedule {
            if let validation = schedule.validationMessage {
                saveErrorMessage = validation
                return false
            }
            r.dueDate = schedule.startDate
            r.dueTime = schedule.isAllDay ? nil : schedule.startDate
            r.endTime = schedule.isAllDay ? nil : schedule.endDate
        }
        r.visualTemplates = visualDraft
        r.subtasks = subtasks.filter { !$0.title.trimmingCharacters(in: .whitespaces).isEmpty }
        if hasDecideQuestions {
            postDraft.apply(to: &r)
        } else {
            r.postThemeID = nil
            r.postThemeName = nil
            r.postAnswers = nil
            r.postAnswersContainQuestions = nil
        }
        r.resolveDelegateTitle(entryLabel: entryLabel, decideTheme: fixedDecideTheme)
        r.updatedAt = Date()
        if r.schedule?.calendarIdentifier != nil {
            do {
                let eventID = try await CalendarScheduleBridge.shared.saveEvent(for: r)
                r.schedule?.calendarEventIdentifier = eventID
            } catch {
                saveErrorMessage = error.localizedDescription
                return false
            }
        } else if initialEntry.schedule?.calendarIdentifier != nil {
            do {
                try await CalendarScheduleBridge.shared.disableAlertsForLinkedEvent(initialEntry)
            } catch {
                saveErrorMessage = error.localizedDescription
                return false
            }
        }
        if let onSaveAttempt, !onSaveAttempt(r) { return false }
        onSave(r)
        guard EntryDraftStore.shared.remove(recoveryID) else { return false }
        CalendarScheduleBridge.shared.discardPendingSync(for: r.id)
        return true
    }
}

/// UIKit owns the live writing session, including the keyboard's gray inline completion.
/// SwiftUI stores the writing and does not replace the text while a completion is pending.
private struct PredictiveWritingField: UIViewRepresentable {
    @Binding var text: String
    let isFocused: Bool
    let label: String
    let identifier: String
    var minimumLines: CGFloat = 3
    var movesCursorPastQuestion = false
    let onFocusChange: (Bool) -> Void

    static var writingFont: UIFont {
        #if targetEnvironment(macCatalyst)
        UIFont.preferredFont(forTextStyle: .body)
        #else
        UIFont.systemFont(ofSize: 17, weight: .regular)
        #endif
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.delegate = context.coordinator
        view.backgroundColor = .clear
        view.textColor = UIColor(SavyTheme.ink)
        view.tintColor = UIColor(Brand.crimson)
        view.font = Self.writingFont
        #if targetEnvironment(macCatalyst)
        view.adjustsFontForContentSizeCategory = true
        #else
        view.adjustsFontForContentSizeCategory = false
        #endif
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.isScrollEnabled = false
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.keyboardType = .default
        view.autocapitalizationType = .sentences
        view.autocorrectionType = .yes
        view.spellCheckingType = .yes
        view.inlinePredictionType = .yes
        view.text = text
        view.accessibilityLabel = label
        view.accessibilityIdentifier = identifier
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        context.coordinator.parent = self
        view.textColor = UIColor(SavyTheme.ink)
        view.tintColor = UIColor(Brand.crimson)
        view.accessibilityLabel = label
        view.accessibilityIdentifier = identifier
        // Marked text is the gray continuation. Replacing storage or moving the
        // cursor here drops it. Space accepts it through the system keyboard.
        // Focus still follows the keyboard row while a continuation is showing.
        if view.markedTextRange == nil, view.text != text {
            let selection = view.selectedRange
            view.text = text
            let length = (text as NSString).length
            let location = min(selection.location, length)
            view.selectedRange = NSRange(location: location, length: min(selection.length, length - location))
        }
        if isFocused, !view.isFirstResponder {
            view.becomeFirstResponder()
        } else if !isFocused, view.isFirstResponder {
            view.resignFirstResponder()
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width > 0 else { return nil }
        let fitted = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        let minimum = (uiView.font ?? Self.writingFont).lineHeight * minimumLines
        return CGSize(width: width, height: ceil(max(minimum, fitted.height)))
    }

    static func dismantleUIView(_ view: UITextView, coordinator: Coordinator) {
        view.delegate = nil
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: PredictiveWritingField
        init(parent: PredictiveWritingField) { self.parent = parent }

        func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            true
        }

        func textViewDidChange(_ textView: UITextView) {
            let committed = Self.committedText(in: textView)
            if parent.text != committed { parent.text = committed }
        }

        /// Everything typed, without the gray continuation. Saving while a continuation is
        /// showing keeps every typed word and never saves the gray suggestion.
        static func committedText(in textView: UITextView) -> String {
            guard let marked = textView.markedTextRange else { return textView.text }
            let start = textView.offset(from: textView.beginningOfDocument, to: marked.start)
            let end = textView.offset(from: textView.beginningOfDocument, to: marked.end)
            let storage = textView.text as NSString
            guard start >= 0, end >= start, end <= storage.length else { return textView.text }
            return storage.replacingCharacters(in: NSRange(location: start, length: end - start), with: "")
        }

        func textViewDidBeginEditing(_ textView: UITextView) {
            if !parent.isFocused { parent.onFocusChange(true) }
            #if targetEnvironment(macCatalyst)
            // Mac finalizes click selection after this callback. Only Decide embeds a question.
            if parent.movesCursorPastQuestion {
                DispatchQueue.main.async { Self.moveCursorPastQuestion(in: textView) }
            }
            #endif
        }

        #if targetEnvironment(macCatalyst)
        static func moveCursorPastQuestion(in textView: UITextView) {
            guard textView.isFirstResponder, textView.markedTextRange == nil else { return }
            let storage = textView.text as NSString
            let lineBreak = storage.range(of: "\n").location
            let questionEnd = lineBreak == NSNotFound ? storage.length : lineBreak
            let selection = textView.selectedRange
            guard selection.length == 0, selection.location <= questionEnd else { return }
            textView.selectedRange = NSRange(location: storage.length, length: 0)
        }
        #endif

        func textViewDidEndEditing(_ textView: UITextView) {
            let committed = Self.committedText(in: textView)
            if parent.text != committed { parent.text = committed }
            if parent.isFocused { parent.onFocusChange(false) }
        }
    }
}

private enum EntryFormCopy {
    static let destinationPickerTitle = "Destination"
    static let delegateHeader = "Delegate"
    static let patternHeader = "Pattern"
    static let chooseHeader = "Choose"
    static let scheduleHeader = "Schedule"
    static let wantPrompt = "What do I want?"
    static let whenPrompt = "When I am...I like to"
    static let donePrompt = "Done looks like..."
    static let stepsTitle = "Steps"
    static let addStepTitle = "Add Step"
    static let patternTitle = "Pattern"
    static let themeHeader = "Theme"
    static let themeTitle = "Theme"
    static let decideHeader = "Decide"
}

// MARK: - Save (floppy disk) icon

/// A classic floppy-disk "save" glyph drawn as line art — iOS has no built-in floppy symbol.
/// Body with a beveled top-right corner, a shutter window up top, and a label at the bottom.
struct FloppyDisk: Shape {
    func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height)
        let ox = rect.midX - s / 2, oy = rect.midY - s / 2
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: ox + x / 24 * s, y: oy + y / 24 * s) }
        var p = Path()
        // Body outline (rounded corners, beveled top-right)
        p.move(to: pt(3, 2))
        p.addLine(to: pt(16, 2))
        p.addLine(to: pt(22, 8))
        p.addLine(to: pt(22, 21))
        p.addQuadCurve(to: pt(21, 22), control: pt(22, 22))
        p.addLine(to: pt(3, 22))
        p.addQuadCurve(to: pt(2, 21), control: pt(2, 22))
        p.addLine(to: pt(2, 3))
        p.addQuadCurve(to: pt(3, 2), control: pt(2, 2))
        p.closeSubpath()
        // Shutter window (open at the top edge)
        p.move(to: pt(8, 2))
        p.addLine(to: pt(8, 9))
        p.addLine(to: pt(15, 9))
        p.addLine(to: pt(15, 2))
        // Label (rounded top, open at the bottom edge)
        p.move(to: pt(6, 22))
        p.addLine(to: pt(6, 15))
        p.addQuadCurve(to: pt(7, 14), control: pt(6, 14))
        p.addLine(to: pt(17, 14))
        p.addQuadCurve(to: pt(18, 15), control: pt(18, 14))
        p.addLine(to: pt(18, 22))
        return p
    }
}

struct SaveDiskIcon: View {
    var size: CGFloat = 24
    var body: some View {
        FloppyDisk()
            .stroke(SavyTheme.ink, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}


/// Tells a Mac form's close step whether the form already left the screen.
final class SavyFormCloseWatch {
    var gone = false
}

#if targetEnvironment(macCatalyst)
enum SavyMacSheetCloser {
    /// Takes down the front-most sheet, and only that one, and only if it is sitting still.
    /// A sheet that is already on its way out is left alone: closing it twice can leave the
    /// next form on screen with nothing behind it.
    @MainActor
    static func closeTopSheetIfStuck() {
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for window in windowScene.windows {
                guard let root = window.rootViewController, var top = root.presentedViewController else { continue }
                while let next = top.presentedViewController { top = next }
                guard !top.isBeingDismissed, !top.isBeingPresented, top.transitionCoordinator == nil else { return }
                top.dismiss(animated: true)
                return
            }
        }
    }
}
#endif
