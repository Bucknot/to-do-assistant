import SwiftUI
import AppKit
import UniformTypeIdentifiers

private func linkedAttributedString(for text: String, rules: [LinkRule]) -> (AttributedString, hasLinks: Bool) {
    LinkRuleEngine.apply(rules: rules, to: text)
}

// MARK: - Notification for panel visibility

extension Notification.Name {
    static let panelDidShow = Notification.Name("TodoAssistant.panelDidShow")
}

// MARK: - Focus model

enum FocusedItem: Equatable, Hashable {
    case task(UUID)
    case subtask(UUID, UUID)
    case subsubtask(UUID, UUID, UUID)
}

/// ScrollViewReader identity so focus/scroll targets a row, not the whole task card.
enum RowScrollID: Hashable {
    case task(UUID)
    case subtask(UUID, UUID)
    case subsubtask(UUID, UUID, UUID)
}

// MARK: - Collapsed row outline (persisted)

private enum TaskBoardCollapsePersistence {
    private static let taskIDsKey = "taskBoard.collapsedTaskIDs"
    private static let subtaskKeysKey = "taskBoard.collapsedSubtaskKeys"

    static func loadTaskIDs() -> Set<UUID> {
        guard let data = UserDefaults.standard.data(forKey: taskIDsKey),
              let strings = try? JSONDecoder().decode([String].self, from: data)
        else { return [] }
        return Set(strings.compactMap { UUID(uuidString: $0) })
    }

    static func loadSubtaskKeys() -> Set<String> {
        guard let data = UserDefaults.standard.data(forKey: subtaskKeysKey),
              let keys = try? JSONDecoder().decode([String].self, from: data)
        else { return [] }
        return Set(keys)
    }

    static func save(taskIDs: Set<UUID>, subtaskKeys: Set<String>) {
        if let data = try? JSONEncoder().encode(taskIDs.map(\.uuidString).sorted()) {
            UserDefaults.standard.set(data, forKey: taskIDsKey)
        }
        if let data = try? JSONEncoder().encode(subtaskKeys.sorted()) {
            UserDefaults.standard.set(data, forKey: subtaskKeysKey)
        }
    }
}

// MARK: - Task board (right pane)

struct TaskBoardView: View {
    @ObservedObject var storeVM: TodoStoreViewModel
    @ObservedObject private var providerSettings = ProviderSettings.shared
    @Binding var focusBoardTrigger: Bool
    @Binding var focusSearchTrigger: Bool
    @State private var newTaskText = ""
    @State private var isAddingTask = false
    @State private var collapsedTasks: Set<UUID> = TaskBoardCollapsePersistence.loadTaskIDs()
    @State private var collapsedSubtasks: Set<String> = TaskBoardCollapsePersistence.loadSubtaskKeys()
    @AppStorage("showCompleted") private var showCompleted = false
    @State private var isHoveringCompletedToggle = false
    @State private var searchText = ""
    @State private var draggedTaskID: UUID?
    @State private var autoAddSubtaskTaskID: UUID?
    @State private var scrollPositionID: RowScrollID?
    @State private var tabCreatedTaskID: UUID?
    @State private var focusedItem: FocusedItem?
    @State private var editingItem: FocusedItem?
    @State private var triggerEditItem: FocusedItem?
    @State private var triggerAddChildItem: FocusedItem?
    @State private var editDidEnd = false
    @State private var newTaskWasEverFocused = false
    @State private var keyboardAddSubSubtaskTaskID: UUID?
    @State private var keyboardAddSubSubtaskSubtaskID: UUID?
    @FocusState private var isNewTaskFocused: Bool
    @FocusState private var isBoardFocused: Bool

    private var visibleTasks: [TodoTask] {
        var result = showCompleted ? storeVM.tasks : storeVM.tasks.filter { $0.status != .completed }
        if !searchText.isEmpty {
            let query = searchText.lowercased()
            result = result.filter { task in
                task.description.lowercased().contains(query) ||
                task.subtasks.contains { sub in
                    sub.description.lowercased().contains(query) ||
                    sub.subsubtasks.contains { $0.description.lowercased().contains(query) }
                }
            }
        }
        return result
    }

    private var flatItems: [FocusedItem] {
        var items: [FocusedItem] = []
        for task in visibleTasks {
            items.append(.task(task.id))
            if !collapsedTasks.contains(task.id) {
                for sub in task.subtasks {
                    items.append(.subtask(task.id, sub.id))
                    let key = "\(task.id)-\(sub.id)"
                    if !collapsedSubtasks.contains(key) {
                        for ssub in sub.subsubtasks {
                            items.append(.subsubtask(task.id, sub.id, ssub.id))
                        }
                    }
                }
            }
        }
        return items
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().opacity(0.3)

            if visibleTasks.isEmpty && !isAddingTask {
                emptyState
            } else {
                taskList
            }
        }
        .dismissEditingOnClickOutside()
        .onReceive(NotificationCenter.default.publisher(for: .panelDidShow)) { _ in
            searchText = ""
        }
        .onChange(of: collapsedTasks) { _, _ in
            TaskBoardCollapsePersistence.save(taskIDs: collapsedTasks, subtaskKeys: collapsedSubtasks)
        }
        .onChange(of: collapsedSubtasks) { _, _ in
            TaskBoardCollapsePersistence.save(taskIDs: collapsedTasks, subtaskKeys: collapsedSubtasks)
        }
        .onChange(of: focusBoardTrigger) { _, triggered in
            guard triggered else { return }
            focusBoardTrigger = false
            guard let first = flatItems.first else { return }
            focusedItem = first
            isBoardFocused = true
        }
        .onChange(of: focusSearchTrigger) { _, triggered in
            guard triggered else { return }
            focusSearchTrigger = false
            isBoardFocused = false
            isSearchFocused = true
        }
    }

    // MARK: - Header

    @FocusState private var isSearchFocused: Bool

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "checklist")
                .foregroundStyle(.secondary)
                .font(.system(size: 15))
            Text("Tasks")
                .font(.system(size: 17, weight: .bold))

            Spacer()

            compactSearchField

            if !storeVM.tasks.isEmpty {
                taskCountBadges
            }

            Button(action: {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                    showCompleted.toggle()
                }
            }) {
                HStack(spacing: 4) {
                    if isHoveringCompletedToggle {
                        Text(showCompleted ? "Hide done" : "Show done")
                            .font(.system(size: 11))
                            .foregroundStyle(showCompleted ? .green : .secondary)
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                    Image(systemName: showCompleted ? "checkmark.circle.fill" : "checkmark.circle")
                        .font(.system(size: 17))
                        .foregroundStyle(showCompleted ? .green : .secondary)
                }
            }
            .buttonStyle(.plain)
            .onHover { hovering in
                withAnimation(.easeInOut(duration: 0.15)) {
                    isHoveringCompletedToggle = hovering
                }
            }

            Button(action: { Task { try? await storeVM.undo() } }) {
                Image(systemName: "arrow.uturn.backward")
                    .font(.system(size: 15))
                    .foregroundStyle(storeVM.canUndo ? .secondary : .tertiary)
            }
            .buttonStyle(.plain)
            .disabled(!storeVM.canUndo)
            .keyboardShortcut("z", modifiers: .command)
            .help("Undo last change (⌘Z)")

            Button(action: { Task { try? await storeVM.redo() } }) {
                Image(systemName: "arrow.uturn.forward")
                    .font(.system(size: 15))
                    .foregroundStyle(storeVM.canRedo ? .secondary : .tertiary)
            }
            .buttonStyle(.plain)
            .disabled(!storeVM.canRedo)
            .keyboardShortcut("z", modifiers: [.command, .shift])
            .help("Redo (⌘⇧Z)")

            Button(action: {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.7)) {
                    isAddingTask = true
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                    isNewTaskFocused = true
                }
            }) {
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 22))
                    .foregroundStyle(.tint)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }

    private var taskCountBadges: some View {
        let active = storeVM.tasks.filter { $0.status != .completed }.count
        let done = storeVM.tasks.filter { $0.status == .completed }.count

        return HStack(spacing: 8) {
            if active > 0 {
                Label("\(active)", systemImage: "arrow.trianglehead.clockwise")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.orange)
            }
            if done > 0 {
                Label("\(done)", systemImage: "checkmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.green)
            }
        }
    }

    private var compactSearchField: some View {
        HStack(spacing: 4) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)

            TextField("Search…", text: $searchText)
                .textFieldStyle(.plain)
                .font(.system(size: 11))
                .focused($isSearchFocused)
                .frame(width: isSearchFocused || !searchText.isEmpty ? 100 : 44)
                .help("Focus with ⌘F")

            if !searchText.isEmpty {
                Button(action: {
                    searchText = ""
                    isSearchFocused = false
                }) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .transition(.scale.combined(with: .opacity))
            }
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 4)
        .background(
            Capsule().fill(.quaternary.opacity(0.4))
        )
        .animation(.spring(response: 0.3, dampingFraction: 0.8), value: isSearchFocused)
        .animation(.spring(response: 0.3, dampingFraction: 0.8), value: searchText.isEmpty)
    }

    // MARK: - Task list

    private var taskList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 10) {
                    if isAddingTask {
                        newTaskField
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }

                    ForEach(visibleTasks) { task in
                        taskCardRow(task: task, proxy: proxy)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
            .onChange(of: scrollPositionID) { _, newID in
                if let id = newID {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                        proxy.scrollTo(id, anchor: .top)
                    }
                }
            }
            .onDrop(of: [UTType.text], delegate: FallbackDropDelegate(draggedTaskID: $draggedTaskID))
            .onChange(of: focusedItem) { _, newVal in
                guard let newVal else { return }
                // Always scroll to the parent task so it appears at the top,
                // regardless of whether a subtask or subsubtask is focused.
                let target: RowScrollID = switch newVal {
                case .task(let id): .task(id)
                case .subtask(let t, _): .task(t)
                case .subsubtask(let t, _, _): .task(t)
                }
                withAnimation(.easeInOut(duration: 0.2)) {
                    proxy.scrollTo(target, anchor: .top)
                }
            }
        }
        .focusable()
        .focusEffectDisabled()
        .focused($isBoardFocused)
        .onKeyPress(.upArrow) { moveFocus(direction: -1); return .handled }
        .onKeyPress(.leftArrow) {
            guard focusedItem != nil else { return .ignored }
            guard let win = NSApp.keyWindow, !(win.firstResponder is NSTextView) else { return .ignored }
            collapseFocused()
            return .handled
        }
        .onKeyPress(.rightArrow) {
            guard focusedItem != nil else { return .ignored }
            guard let win = NSApp.keyWindow, !(win.firstResponder is NSTextView) else { return .ignored }
            expandFocused()
            return .handled
        }
        .onKeyPress(.downArrow) {
            if NSEvent.modifierFlags.contains(.command) {
                createChild()
            } else {
                moveFocus(direction: 1)
            }
            return .handled
        }
        .onKeyPress(.return) {
            guard focusedItem != nil else { return .ignored }
            // Don't intercept when any AppKit text field (InlineEditField or AddItemTextField)
            // has first responder — those handle their own Enter key via doCommandBy.
            guard let win = NSApp.keyWindow, !(win.firstResponder is NSTextView) else { return .ignored }
            if NSEvent.modifierFlags.contains(.command) {
                guard editingItem == nil else { return .handled }
                toggleFocusedComplete()
            } else {
                isBoardFocused = false
                triggerEditItem = focusedItem
                editingItem = focusedItem
            }
            return .handled
        }
        .onKeyPress(.tab) {
            guard focusedItem != nil else { return .ignored }
            guard let win = NSApp.keyWindow, !(win.firstResponder is NSTextView) else { return .ignored }
            isBoardFocused = false
            triggerAddChildItem = focusedItem
            return .handled
        }
        .onChange(of: editDidEnd) { _, newVal in
            if newVal {
                editDidEnd = false
                editingItem = nil
                // focusedItem is intentionally preserved here so the edited entity
                // stays highlighted after exiting edit mode (whether via Enter or Esc).
                // Stale-Enter re-entry is already prevented by isBoardFocused=false
                // (set when entering keyboard edit) combined with the delay below.
                //
                // Delay board focus so that any text field opened by a Tab or "+"
                // click has time to grab first-responder before we check (Bugs 3 & 5).
                // Also ensures the committing Enter key has been fully consumed before
                // the board becomes focusable (Bug 6).
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                    guard let window = NSApp.keyWindow,
                          !(window.firstResponder is NSTextView) else { return }
                    isBoardFocused = true
                }
            }
        }
        .onKeyPress(.escape) {
            guard focusedItem != nil else { return .ignored }
            focusedItem = nil
            return .handled
        }
    }

    @ViewBuilder
    private func taskCardRow(task: TodoTask, proxy: ScrollViewProxy) -> some View {
        let isExpanded = !collapsedTasks.contains(task.id)
        let subSubtaskID: UUID? = task.id == keyboardAddSubSubtaskTaskID ? keyboardAddSubSubtaskSubtaskID : nil
        TaskCardView(
            task: task,
            isExpanded: isExpanded,
            storeVM: storeVM,
            linkRules: providerSettings.linkRules,
            autoAddSubtask: autoAddSubtaskTaskID == task.id,
            onToggleExpand: {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                    if collapsedTasks.contains(task.id) {
                        collapsedTasks.remove(task.id)
                    } else {
                        collapsedTasks.insert(task.id)
                    }
                }
            },
            onSubtaskActivated: {
                autoAddSubtaskTaskID = nil
            },
            onAllChildEditingDone: {
                tabCreatedTaskID = nil
            },
            collapsedSubtasks: $collapsedSubtasks,
            focusedItem: focusedItem,
            onFocus: { item in
                guard editingItem == nil else { return }
                focusedItem = item
            },
            keyboardAddSubSubtaskSubtaskID: subSubtaskID,
            triggerEditItem: $triggerEditItem,
            triggerAddChildItem: $triggerAddChildItem,
            editDidEnd: $editDidEnd,
            editingItem: editingItem,
            onEditStart: { item in editingItem = item }
        )
        .onChange(of: keyboardAddSubSubtaskSubtaskID) { _, newVal in
            if task.id == keyboardAddSubSubtaskTaskID, newVal != nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                    keyboardAddSubSubtaskTaskID = nil
                    keyboardAddSubSubtaskSubtaskID = nil
                }
            }
        }
        .id(RowScrollID.task(task.id))
        .opacity(draggedTaskID == task.id ? 0 : 1.0)
        .onDrag {
            draggedTaskID = task.id
            return NSItemProvider(object: task.id.uuidString as NSString)
        } preview: {
            taskDragPreview(task: task)
        }
        .onDrop(of: [UTType.text], delegate: TaskDropDelegate(
            targetTaskID: task.id,
            draggedTaskID: $draggedTaskID,
            storeVM: storeVM,
            scrollTo: { target in
                withAnimation(.spring(response: 0.3)) {
                    proxy.scrollTo(target)
                }
            }
        ))
        .transition(.asymmetric(
            insertion: .move(edge: .trailing).combined(with: .opacity),
            removal: .scale(scale: 0.85).combined(with: .opacity)
        ))
    }

    @ViewBuilder
    private func taskDragPreview(task: TodoTask) -> some View {
        HStack(spacing: 10) {
            StatusDotView(status: task.status, bounce: false)
            Text(task.description)
                .font(.system(size: 14, weight: .medium))
                .lineLimit(1)
            if !task.subtasks.isEmpty {
                let done = task.subtasks.filter { $0.status == .completed }.count
                Text("\(done)/\(task.subtasks.count)")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(.ultraThickMaterial)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(.quaternary.opacity(0.3), lineWidth: 0.5)
        )
    }

    // MARK: - Keyboard navigation

    private func moveFocus(direction: Int) {
        guard editingItem == nil else { return }
        let items = flatItems
        guard !items.isEmpty else { return }
        guard let current = focusedItem, let idx = items.firstIndex(of: current) else {
            focusedItem = direction > 0 ? items.first : items.last
            return
        }
        let next = idx + direction
        guard next >= 0, next < items.count else { return }
        focusedItem = items[next]
    }

    private func toggleFocusedComplete() {
        guard let item = focusedItem else { return }
        switch item {
        case .task(let taskID):
            if let task = storeVM.tasks.first(where: { $0.id == taskID }) {
                let newStatus: TaskStatus = task.status == .completed ? .open : .completed
                Task { try? await storeVM.setTaskStatus(taskID: taskID, status: newStatus) }
            }
        case .subtask(let taskID, let subtaskID):
            if let task = storeVM.tasks.first(where: { $0.id == taskID }),
               let sub = task.subtasks.first(where: { $0.id == subtaskID }) {
                let newStatus: TaskStatus = sub.status == .completed ? .open : .completed
                Task { try? await storeVM.setSubtaskStatus(taskID: taskID, subtaskID: subtaskID, status: newStatus) }
            }
        case .subsubtask(let taskID, let subtaskID, let subsubtaskID):
            if let task = storeVM.tasks.first(where: { $0.id == taskID }),
               let sub = task.subtasks.first(where: { $0.id == subtaskID }),
               let ssub = sub.subsubtasks.first(where: { $0.id == subsubtaskID }) {
                let newStatus: TaskStatus = ssub.status == .completed ? .open : .completed
                Task { try? await storeVM.setSubSubtaskStatus(taskID: taskID, subtaskID: subtaskID, subsubtaskID: subsubtaskID, status: newStatus) }
            }
        }
    }

    private func createChild() {
        guard editingItem == nil else { return }
        guard let item = focusedItem else { return }
        switch item {
        case .task(let taskID):
            _ = withAnimation(.spring(response: 0.3)) {
                collapsedTasks.remove(taskID)
            }
            autoAddSubtaskTaskID = taskID
        case .subtask(let taskID, let subtaskID):
            withAnimation(.spring(response: 0.3)) {
                collapsedTasks.remove(taskID)
                collapsedSubtasks.remove("\(taskID)-\(subtaskID)")
            }
            keyboardAddSubSubtaskTaskID = taskID
            keyboardAddSubSubtaskSubtaskID = subtaskID
        case .subsubtask:
            break
        }
    }

    private func collapseFocused() {
        guard editingItem == nil, let item = focusedItem else { return }
        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
            switch item {
            case .task(let taskID):
                collapsedTasks.insert(taskID)
            case .subtask(let taskID, let subtaskID):
                collapsedSubtasks.insert("\(taskID)-\(subtaskID)")
            case .subsubtask:
                break
            }
        }
    }

    private func expandFocused() {
        guard editingItem == nil, let item = focusedItem else { return }
        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
            switch item {
            case .task(let taskID):
                collapsedTasks.remove(taskID)
            case .subtask(let taskID, let subtaskID):
                collapsedSubtasks.remove("\(taskID)-\(subtaskID)")
            case .subsubtask:
                break
            }
        }
    }

    // MARK: - New task input

    private var newTaskField: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(Color.accentColor.opacity(0.2))
                    .frame(width: 30, height: 30)
                Image(systemName: "plus")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(.accentColor)
            }

            TextField("What needs to be done?", text: $newTaskText)
                .textFieldStyle(.plain)
                .font(.system(size: 14, weight: .medium))
                .focused($isNewTaskFocused)
                .onSubmit { addTask() }
                .onExitCommand { cancelAdd() }
                .onChange(of: isNewTaskFocused) { _, focused in
                    if focused {
                        // Field actually received focus — safe to call addTask on blur.
                        newTaskWasEverFocused = true
                    } else if newTaskWasEverFocused {
                        // Only dismiss/submit when the field was genuinely focused first.
                        // This prevents the field from flickering away on initial render
                        // before the async focus assignment fires (Bug 1).
                        newTaskWasEverFocused = false
                        addTask()
                    }
                }
                .onKeyPress(.tab) {
                    addTaskWithSubtasks()
                    return .handled
                }

            if !newTaskText.isEmpty {
                Text("Tab →")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(.tertiary)
                    .transition(.opacity)
            }

            Button(action: cancelAdd) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(.tertiary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.accentColor.opacity(0.06))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Color.accentColor.opacity(0.2), lineWidth: 1)
                )
        )
    }

    // MARK: - Empty state

    private var emptyState: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: "checkmark.circle")
                .font(.system(size: 46))
                .foregroundStyle(.quaternary)
            Text("No tasks yet")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(.secondary)
            Text("Tap + or ask the assistant")
                .font(.system(size: 13))
                .foregroundStyle(.tertiary)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Actions

    private func addTask() {
        let text = newTaskText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { cancelAdd(); return }
        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
            newTaskText = ""
            isAddingTask = false
        }
        Task {
            if let newTask = try? await storeVM.addTask(text) {
                scrollToTop(taskID: newTask.id)
            }
        }
    }

    private func addTaskWithSubtasks() {
        let text = newTaskText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
            newTaskText = ""
            isAddingTask = false
        }
        Task {
            if let newTask = try? await storeVM.addTask(text) {
                collapsedTasks.remove(newTask.id)
                autoAddSubtaskTaskID = newTask.id
                tabCreatedTaskID = newTask.id
                scrollToTop(taskID: newTask.id)
            }
        }
    }

    private func scrollToTop(taskID: UUID) {
        // Clear first so the binding sees a change even if the same ID is set again
        scrollPositionID = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            var tx = Transaction(animation: .spring(response: 0.35, dampingFraction: 0.85))
            tx.disablesAnimations = false
            withTransaction(tx) {
                scrollPositionID = .task(taskID)
            }
        }
    }

    private func cancelAdd() {
        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
            newTaskText = ""
            isAddingTask = false
        }
        newTaskWasEverFocused = false
    }
}

// MARK: - Drop delegate for task reordering

struct TaskDropDelegate: DropDelegate {
    let targetTaskID: UUID
    @Binding var draggedTaskID: UUID?
    let storeVM: TodoStoreViewModel
    var scrollTo: ((RowScrollID) -> Void)?

    func performDrop(info: DropInfo) -> Bool {
        draggedTaskID = nil
        return true
    }

    func dropEntered(info: DropInfo) {
        guard let draggedID = draggedTaskID, draggedID != targetTaskID else { return }

        let movingDown = storeVM.tasks.firstIndex(where: { $0.id == draggedID }).flatMap { from in
            storeVM.tasks.firstIndex(where: { $0.id == targetTaskID }).map { from < $0 }
        } ?? false

        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
            storeVM.reorderTask(movingID: draggedID, toBeforeID: targetTaskID)
        }

        if let dragIdx = storeVM.tasks.firstIndex(where: { $0.id == draggedID }) {
            let revealIdx = movingDown ? dragIdx + 1 : dragIdx - 1
            if revealIdx >= 0 && revealIdx < storeVM.tasks.count {
                scrollTo?(.task(storeVM.tasks[revealIdx].id))
            }
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func validateDrop(info: DropInfo) -> Bool {
        draggedTaskID != nil
    }
}

// MARK: - Fallback drop delegate (catches drops in empty space)

struct FallbackDropDelegate: DropDelegate {
    @Binding var draggedTaskID: UUID?

    func performDrop(info: DropInfo) -> Bool {
        draggedTaskID = nil
        return true
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func validateDrop(info: DropInfo) -> Bool {
        draggedTaskID != nil
    }
}

// MARK: - Task card

struct TaskCardView: View {
    let task: TodoTask
    let isExpanded: Bool
    let storeVM: TodoStoreViewModel
    var linkRules: [LinkRule] = []
    var autoAddSubtask: Bool = false
    let onToggleExpand: () -> Void
    var onSubtaskActivated: (() -> Void)?
    var onAllChildEditingDone: (() -> Void)?
    @Binding var collapsedSubtasks: Set<String>
    var focusedItem: FocusedItem?
    var onFocus: ((FocusedItem) -> Void)?
    var keyboardAddSubSubtaskSubtaskID: UUID?
    @Binding var triggerEditItem: FocusedItem?
    @Binding var triggerAddChildItem: FocusedItem?
    @Binding var editDidEnd: Bool
    var editingItem: FocusedItem?
    var onEditStart: ((FocusedItem) -> Void)?

    @State private var isHovered = false
    @State private var isEditing = false
    @State private var editText = ""
    @State private var statusBounce = false
    @State private var pendingClickX: CGFloat?
    @State private var isAddingSubtask = false
    @State private var addSubSubtaskForSubtaskID: UUID?
    @State private var isInTabChain = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            mainRow
            if isExpanded {
                subtaskSection
            }
            if isAddingSubtask || autoAddSubtask {
                AddSubtaskRow(
                    taskID: task.id,
                    storeVM: storeVM,
                    autoActivate: true,
                    onActivated: {
                        isAddingSubtask = true
                        onSubtaskActivated?()
                    },
                    onDismissed: {
                        withAnimation(.spring(response: 0.3)) {
                            isAddingSubtask = false
                        }
                        if !isInTabChain {
                            onAllChildEditingDone?()
                        }
                    },
                    onTabAfterAdd: { subtaskID in
                        withAnimation(.spring(response: 0.3)) {
                            isAddingSubtask = false
                            isInTabChain = true
                            addSubSubtaskForSubtaskID = subtaskID
                            let key = "\(task.id)-\(subtaskID)"
                            collapsedSubtasks.remove(key)
                        }
                    }
                )
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .background {
            if focusedItem == .task(task.id) {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.accentColor.opacity(0.08))
            } else {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(.quaternary.opacity(isHovered ? 0.7 : 0.35))
            }
        }
        .overlay {
            if focusedItem == .task(task.id) {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.accentColor.opacity(0.3), lineWidth: 1.0)
            } else {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(.quaternary.opacity(0.3), lineWidth: 0.5)
            }
        }
        .scaleEffect(isHovered ? 1.002 : 1.0)
        .shadow(color: .black.opacity(isHovered ? 0.03 : 0), radius: 3, y: 1)
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.15)) {
                isHovered = hovering
            }
        }
        .onChange(of: keyboardAddSubSubtaskSubtaskID) { _, newVal in
            if let subtaskID = newVal {
                withAnimation(.spring(response: 0.3)) {
                    addSubSubtaskForSubtaskID = subtaskID
                }
            }
        }
        .onChange(of: triggerEditItem) { _, newVal in
            guard let newVal else { return }
            switch newVal {
            case .task(let id) where id == task.id:
                triggerEditItem = nil
                startEdit()
            default:
                break
            }
        }
        .onChange(of: triggerAddChildItem) { _, newVal in
            guard let newVal else { return }
            switch newVal {
            case .task(let id) where id == task.id:
                triggerAddChildItem = nil
                withAnimation(.spring(response: 0.3)) {
                    if !isExpanded { onToggleExpand() }
                    isAddingSubtask = true
                }
            default:
                break
            }
        }
    }

    // MARK: Main row

    private var mainRow: some View {
        HStack(spacing: 10) {
            StatusDotView(status: task.status, bounce: statusBounce)
                .onTapGesture { cycleStatus() }

            if isEditing {
                InlineEditField(
                    text: $editText,
                    font: .systemFont(ofSize: 15, weight: .medium),
                    clickX: pendingClickX,
                    onCommit: { saveEdit() },
                    onCancel: { cancelEdit() },
                    onTab: {
                        withAnimation(.spring(response: 0.3)) {
                            isAddingSubtask = true
                            if !task.subtasks.isEmpty && !isExpanded {
                                onToggleExpand()
                            }
                        }
                    }
                )
                Text("⇥ add subtask")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            } else {
                HStack(spacing: 4) {
                    let (taskAttributed, taskHasLinks) = linkedAttributedString(for: task.description, rules: linkRules)
                    Text(taskAttributed)
                        .font(.system(size: 15, weight: .medium))
                        .strikethrough(task.status == .completed)
                        .foregroundStyle(task.status == .completed ? .secondary : .primary)
                        .lineLimit(2)
                        .onHover { hovering in
                            if taskHasLinks {
                                if hovering { NSCursor.pointingHand.push() } else { NSCursor.pop() }
                            }
                        }

                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
                .gesture(SpatialTapGesture().onEnded { value in
                    guard editingItem == nil || editingItem == .task(task.id) else { return }
                    startEdit(clickX: value.location.x)
                })
            }

            if !task.subtasks.isEmpty {
                subtaskBadge

                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .animation(.spring(response: 0.3, dampingFraction: 0.7), value: isExpanded)
                    .contentShape(Rectangle().size(width: 24, height: 24))
                    .onTapGesture { onToggleExpand() }
            }

            if isHovered {
                Button(action: {
                    withAnimation(.spring(response: 0.3)) {
                        isAddingSubtask = true
                        if !task.subtasks.isEmpty && !isExpanded {
                            onToggleExpand()
                        }
                    }
                }) {
                    Image(systemName: "plus")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .transition(.scale.combined(with: .opacity))
                .help("Add subtask")

                Button(action: deleteTask) {
                    Image(systemName: "trash")
                        .font(.system(size: 12))
                        .foregroundStyle(.red.opacity(0.6))
                }
                .buttonStyle(.plain)
                .transition(.scale.combined(with: .opacity))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .simultaneousGesture(TapGesture().onEnded {
            onFocus?(.task(task.id))
        })
    }

    private var subtaskBadge: some View {
        let done = task.subtasks.filter { $0.status == .completed }.count
        let allDone = done == task.subtasks.count

        return Text("\(done)/\(task.subtasks.count)")
            .font(.system(size: 11, weight: .semibold, design: .rounded))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(
                Capsule().fill(allDone ? Color.green.opacity(0.15) : Color.orange.opacity(0.15))
            )
            .foregroundStyle(allDone ? .green : .orange)
    }

    // MARK: Subtask section

    private var subtaskSection: some View {
        VStack(spacing: 0) {
            Divider().padding(.horizontal, 12).opacity(0.2)

            ForEach(task.subtasks) { subtask in
                SubtaskRowView(
                    subtask: subtask,
                    taskID: task.id,
                    storeVM: storeVM,
                    linkRules: linkRules,
                    collapsedSubtasks: $collapsedSubtasks,
                    autoAddSubSubtask: addSubSubtaskForSubtaskID == subtask.id,
                    onSubSubtaskEditingDone: {
                        if isInTabChain {
                            isInTabChain = false
                            onAllChildEditingDone?()
                        }
                    },
                    focusedItem: focusedItem,
                    onFocus: onFocus,
                    triggerEditItem: $triggerEditItem,
                    triggerAddChildItem: $triggerAddChildItem,
                    editDidEnd: $editDidEnd,
                    editingItem: editingItem,
                    onEditStart: onEditStart
                )
                .onChange(of: addSubSubtaskForSubtaskID) { _, newVal in
                    if newVal == subtask.id {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                            addSubSubtaskForSubtaskID = nil
                        }
                    }
                }
            }
        }
        .padding(.bottom, 6)
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    // MARK: Actions

    private func cycleStatus() {
        let next: TaskStatus = switch task.status {
        case .open: .inProgress
        case .inProgress: .completed
        case .completed: .open
        }
        statusBounce.toggle()
        Task { try? await storeVM.setTaskStatus(taskID: task.id, status: next) }
    }

    private func startEdit(clickX: CGFloat? = nil) {
        editText = task.description
        pendingClickX = clickX
        isEditing = true
        onFocus?(.task(task.id))
        onEditStart?(.task(task.id))
    }

    private func saveEdit() {
        guard isEditing else { return }
        let text = editText.trimmingCharacters(in: .whitespacesAndNewlines)
        isEditing = false
        pendingClickX = nil
        editDidEnd = true
        guard !text.isEmpty, text != task.description else { return }
        Task { try? await storeVM.updateTask(taskID: task.id, newDescription: text) }
    }

    private func cancelEdit() {
        isEditing = false
        editText = ""
        editDidEnd = true
    }

    private func deleteTask() {
        Task { try? await storeVM.deleteTask(taskID: task.id) }
    }
}

// MARK: - Status dot

struct StatusDotView: View {
    let status: TaskStatus
    let bounce: Bool

    var body: some View {
        ZStack {
            Circle()
                .fill(color.opacity(0.2))
                .frame(width: 30, height: 30)
            Image(systemName: iconName)
                .font(.system(size: status == .completed ? 14 : 13, weight: .bold))
                .foregroundStyle(color)
        }
        .scaleEffect(bounce ? 0.7 : 1.0)
        .animation(.spring(response: 0.3, dampingFraction: 0.4), value: bounce)
    }

    private var color: Color {
        switch status {
        case .open: .gray
        case .inProgress: .orange
        case .completed: .green
        }
    }

    private var iconName: String {
        switch status {
        case .open: "circle"
        case .inProgress: "arrow.trianglehead.clockwise"
        case .completed: "checkmark"
        }
    }
}

// MARK: - Subtask row

struct SubtaskRowView: View {
    let subtask: Subtask
    let taskID: UUID
    let storeVM: TodoStoreViewModel
    var linkRules: [LinkRule] = []
    @Binding var collapsedSubtasks: Set<String>
    var autoAddSubSubtask: Bool = false
    var onSubSubtaskEditingDone: (() -> Void)?
    var focusedItem: FocusedItem?
    var onFocus: ((FocusedItem) -> Void)?
    @Binding var triggerEditItem: FocusedItem?
    @Binding var triggerAddChildItem: FocusedItem?
    @Binding var editDidEnd: Bool
    var editingItem: FocusedItem?
    var onEditStart: ((FocusedItem) -> Void)?

    @State private var isHovered = false
    @State private var isEditing = false
    @State private var editText = ""
    @State private var checkScale: CGFloat = 1.0
    @State private var pendingClickX: CGFloat?
    @State private var isAddingFirstSubSubtask = false

    private var isExpanded: Bool {
        !collapsedSubtasks.contains("\(taskID)-\(subtask.id)")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            mainRow
                .simultaneousGesture(TapGesture().onEnded {
                    onFocus?(.subtask(taskID, subtask.id))
                })
            if !subtask.subsubtasks.isEmpty && isExpanded {
                subsubtaskSection
            }
            if isAddingFirstSubSubtask {
                AddSubSubtaskRow(
                    taskID: taskID,
                    subtaskID: subtask.id,
                    storeVM: storeVM,
                    autoActivate: true,
                    onDismissed: {
                        withAnimation(.spring(response: 0.3)) {
                            isAddingFirstSubSubtask = false
                        }
                        onSubSubtaskEditingDone?()
                    }
                )
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .id(RowScrollID.subtask(taskID, subtask.id))
        .onChange(of: autoAddSubSubtask) { _, newVal in
            if newVal {
                withAnimation(.spring(response: 0.3)) {
                    isAddingFirstSubSubtask = true
                }
            }
        }
        .onAppear {
            if autoAddSubSubtask {
                isAddingFirstSubSubtask = true
            }
        }
        .onChange(of: triggerEditItem) { _, newVal in
            guard let newVal else { return }
            switch newVal {
            case .subtask(let tID, let sID) where tID == taskID && sID == subtask.id:
                triggerEditItem = nil
                startEdit()
            default:
                break
            }
        }
        .onChange(of: triggerAddChildItem) { _, newVal in
            guard let newVal else { return }
            switch newVal {
            case .subtask(let tID, let sID) where tID == taskID && sID == subtask.id:
                triggerAddChildItem = nil
                withAnimation(.spring(response: 0.3)) {
                    isAddingFirstSubSubtask = true
                    if !subtask.subsubtasks.isEmpty {
                        let key = "\(taskID)-\(subtask.id)"
                        collapsedSubtasks.remove(key)
                    }
                }
            default:
                break
            }
        }
    }

    private var mainRow: some View {
        HStack(spacing: 8) {
            checkboxButton

            if isEditing {
                InlineEditField(
                    text: $editText,
                    font: .systemFont(ofSize: 13),
                    clickX: pendingClickX,
                    onCommit: { saveEdit() },
                    onCancel: { cancelEdit() },
                    onTab: {
                        withAnimation(.spring(response: 0.3)) {
                            isAddingFirstSubSubtask = true
                            if !subtask.subsubtasks.isEmpty {
                                let key = "\(taskID)-\(subtask.id)"
                                collapsedSubtasks.remove(key)
                            }
                        }
                    }
                )
                Text("⇥ add step")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
            } else {
                HStack(spacing: 4) {
                    let (subtaskAttributed, subtaskHasLinks) = linkedAttributedString(for: subtask.description, rules: linkRules)
                    Text(subtaskAttributed)
                        .font(.system(size: 13))
                        .strikethrough(subtask.status == .completed)
                        .foregroundStyle(subtask.status == .completed ? AnyShapeStyle(.secondary) : subtask.status == .inProgress ? AnyShapeStyle(.orange) : AnyShapeStyle(.primary))
                        .lineLimit(2)
                        .onHover { hovering in
                            if subtaskHasLinks {
                                if hovering { NSCursor.pointingHand.push() } else { NSCursor.pop() }
                            }
                        }

                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
                .gesture(SpatialTapGesture().onEnded { value in
                    guard editingItem == nil || editingItem == .subtask(taskID, subtask.id) else { return }
                    startEdit(clickX: value.location.x)
                })
            }

            if !subtask.subsubtasks.isEmpty {
                subsubtaskBadge

                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .animation(.spring(response: 0.3, dampingFraction: 0.7), value: isExpanded)
                    .contentShape(Rectangle().size(width: 20, height: 20))
                    .onTapGesture { toggleExpand() }
            }

            if isHovered {
                Button(action: {
                    withAnimation(.spring(response: 0.3)) {
                        isAddingFirstSubSubtask = true
                        if !subtask.subsubtasks.isEmpty {
                            let key = "\(taskID)-\(subtask.id)"
                            collapsedSubtasks.remove(key)
                        }
                    }
                }) {
                    Image(systemName: "plus")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .transition(.scale.combined(with: .opacity))
                .help("Add sub-subtask")
            }

            if isHovered {
                Button(action: deleteSubtask) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.red.opacity(0.5))
                }
                .buttonStyle(.plain)
                .transition(.scale.combined(with: .opacity))
            }
        }
        .padding(.horizontal, 12)
        .padding(.leading, 22)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(focusedItem == .subtask(taskID, subtask.id) ? Color.accentColor.opacity(0.08) : Color.clear)
        )
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.12)) {
                isHovered = hovering
            }
        }
    }

    private var subsubtaskBadge: some View {
        let done = subtask.subsubtasks.filter { $0.status == .completed }.count
        let allDone = done == subtask.subsubtasks.count

        return Text("\(done)/\(subtask.subsubtasks.count)")
            .font(.system(size: 10, weight: .semibold, design: .rounded))
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(
                Capsule().fill(allDone ? Color.green.opacity(0.15) : Color.orange.opacity(0.15))
            )
            .foregroundStyle(allDone ? .green : .orange)
    }

    private var subsubtaskSection: some View {
        VStack(spacing: 0) {
            ForEach(subtask.subsubtasks) { subsubtask in
                SubSubtaskRowView(subsubtask: subsubtask, taskID: taskID, subtaskID: subtask.id, storeVM: storeVM, linkRules: linkRules, focusedItem: focusedItem, onFocus: onFocus, triggerEditItem: $triggerEditItem, editDidEnd: $editDidEnd, editingItem: editingItem, onEditStart: onEditStart)
            }
        }
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    private var checkboxButton: some View {
        Button(action: toggleStatus) {
            ZStack {
                Circle()
                    .stroke(
                        subtask.status == .completed ? Color.green :
                        subtask.status == .inProgress ? Color.orange :
                        Color.secondary.opacity(0.35),
                        lineWidth: 1.5
                    )
                    .frame(width: 18, height: 18)

                if subtask.status == .completed {
                    Circle()
                        .fill(Color.green)
                        .frame(width: 18, height: 18)
                    Image(systemName: "checkmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white)
                } else if subtask.status == .inProgress {
                    Circle()
                        .fill(Color.orange.opacity(0.2))
                        .frame(width: 18, height: 18)
                    Circle()
                        .fill(Color.orange)
                        .frame(width: 8, height: 8)
                }
            }
            .contentShape(Circle())
            .scaleEffect(checkScale)
            .animation(.spring(response: 0.25, dampingFraction: 0.4), value: checkScale)
        }
        .buttonStyle(.plain)
    }

    private func toggleExpand() {
        let key = "\(taskID)-\(subtask.id)"
        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
            if collapsedSubtasks.contains(key) {
                collapsedSubtasks.remove(key)
            } else {
                collapsedSubtasks.insert(key)
            }
        }
    }

    private func toggleStatus() {
        let newStatus: TaskStatus = subtask.status == .completed ? .open : .completed
        checkScale = 1.4
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            checkScale = 1.0
        }
        Task { try? await storeVM.setSubtaskStatus(taskID: taskID, subtaskID: subtask.id, status: newStatus) }
    }

    private func startEdit(clickX: CGFloat? = nil) {
        editText = subtask.description
        pendingClickX = clickX
        isEditing = true
        onFocus?(.subtask(taskID, subtask.id))
        onEditStart?(.subtask(taskID, subtask.id))
    }

    private func saveEdit() {
        guard isEditing else { return }
        let text = editText.trimmingCharacters(in: .whitespacesAndNewlines)
        isEditing = false
        pendingClickX = nil
        editDidEnd = true
        guard !text.isEmpty, text != subtask.description else { return }
        Task { try? await storeVM.updateSubtask(taskID: taskID, subtaskID: subtask.id, newDescription: text) }
    }

    private func cancelEdit() {
        isEditing = false
        editText = ""
        editDidEnd = true
    }

    private func deleteSubtask() {
        Task { try? await storeVM.deleteSubtask(taskID: taskID, subtaskID: subtask.id) }
    }
}

// MARK: - Sub-subtask row

struct SubSubtaskRowView: View {
    let subsubtask: SubSubtask
    let taskID: UUID
    let subtaskID: UUID
    let storeVM: TodoStoreViewModel
    var linkRules: [LinkRule] = []
    var focusedItem: FocusedItem?
    var onFocus: ((FocusedItem) -> Void)?
    @Binding var triggerEditItem: FocusedItem?
    @Binding var editDidEnd: Bool
    var editingItem: FocusedItem?
    var onEditStart: ((FocusedItem) -> Void)?

    @State private var isHovered = false
    @State private var isEditing = false
    @State private var editText = ""
    @State private var checkScale: CGFloat = 1.0
    @State private var pendingClickX: CGFloat?

    var body: some View {
        HStack(spacing: 6) {
            checkboxButton

            if isEditing {
                InlineEditField(
                    text: $editText,
                    font: .systemFont(ofSize: 12),
                    clickX: pendingClickX,
                    onCommit: { saveEdit() },
                    onCancel: { cancelEdit() }
                )
            } else {
                HStack(spacing: 4) {
                    let (subsubtaskAttributed, subsubtaskHasLinks) = linkedAttributedString(for: subsubtask.description, rules: linkRules)
                    Text(subsubtaskAttributed)
                        .font(.system(size: 12))
                        .strikethrough(subsubtask.status == .completed)
                        .foregroundStyle(subsubtask.status == .completed ? AnyShapeStyle(.secondary) : subsubtask.status == .inProgress ? AnyShapeStyle(.orange) : AnyShapeStyle(.primary))
                        .lineLimit(2)
                        .onHover { hovering in
                            if subsubtaskHasLinks {
                                if hovering { NSCursor.pointingHand.push() } else { NSCursor.pop() }
                            }
                        }

                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
                .gesture(SpatialTapGesture().onEnded { value in
                    guard editingItem == nil || editingItem == .subsubtask(taskID, subtaskID, subsubtask.id) else { return }
                    startEdit(clickX: value.location.x)
                })
            }

            if isHovered {
                Button(action: deleteSubSubtask) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.red.opacity(0.5))
                }
                .buttonStyle(.plain)
                .transition(.scale.combined(with: .opacity))
            }
        }
        .padding(.horizontal, 14)
        .padding(.leading, 46)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(focusedItem == .subsubtask(taskID, subtaskID, subsubtask.id) ? Color.accentColor.opacity(0.08) : Color.clear)
        )
        .simultaneousGesture(TapGesture().onEnded {
            onFocus?(.subsubtask(taskID, subtaskID, subsubtask.id))
        })
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.12)) {
                isHovered = hovering
            }
        }
        .onChange(of: triggerEditItem) { _, newVal in
            guard let newVal else { return }
            switch newVal {
            case .subsubtask(let tID, let sID, let ssID) where tID == taskID && sID == subtaskID && ssID == subsubtask.id:
                triggerEditItem = nil
                startEdit()
            default:
                break
            }
        }
        .id(RowScrollID.subsubtask(taskID, subtaskID, subsubtask.id))
    }

    private var checkboxButton: some View {
        Button(action: toggleStatus) {
            ZStack {
                Circle()
                    .stroke(
                        subsubtask.status == .completed ? Color.green :
                        subsubtask.status == .inProgress ? Color.orange :
                        Color.secondary.opacity(0.35),
                        lineWidth: 1.2
                    )
                    .frame(width: 14, height: 14)

                if subsubtask.status == .completed {
                    Circle()
                        .fill(Color.green)
                        .frame(width: 14, height: 14)
                    Image(systemName: "checkmark")
                        .font(.system(size: 7, weight: .bold))
                        .foregroundStyle(.white)
                } else if subsubtask.status == .inProgress {
                    Circle()
                        .fill(Color.orange.opacity(0.2))
                        .frame(width: 14, height: 14)
                    Circle()
                        .fill(Color.orange)
                        .frame(width: 6, height: 6)
                }
            }
            .contentShape(Circle())
            .scaleEffect(checkScale)
            .animation(.spring(response: 0.25, dampingFraction: 0.4), value: checkScale)
        }
        .buttonStyle(.plain)
    }

    private func toggleStatus() {
        let newStatus: TaskStatus = subsubtask.status == .completed ? .open : .completed
        checkScale = 1.4
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            checkScale = 1.0
        }
        Task { try? await storeVM.setSubSubtaskStatus(taskID: taskID, subtaskID: subtaskID, subsubtaskID: subsubtask.id, status: newStatus) }
    }

    private func startEdit(clickX: CGFloat? = nil) {
        editText = subsubtask.description
        pendingClickX = clickX
        isEditing = true
        onFocus?(.subsubtask(taskID, subtaskID, subsubtask.id))
        onEditStart?(.subsubtask(taskID, subtaskID, subsubtask.id))
    }

    private func saveEdit() {
        guard isEditing else { return }
        let text = editText.trimmingCharacters(in: .whitespacesAndNewlines)
        isEditing = false
        pendingClickX = nil
        editDidEnd = true
        guard !text.isEmpty, text != subsubtask.description else { return }
        Task { try? await storeVM.updateSubSubtask(taskID: taskID, subtaskID: subtaskID, subsubtaskID: subsubtask.id, newDescription: text) }
    }

    private func cancelEdit() {
        isEditing = false
        editText = ""
        editDidEnd = true
    }

    private func deleteSubSubtask() {
        Task { try? await storeVM.deleteSubSubtask(taskID: taskID, subtaskID: subtaskID, subsubtaskID: subsubtask.id) }
    }
}

// MARK: - Add item text field (keeps focus on Return for sequential entry)

struct AddItemTextField: NSViewRepresentable {
    @Binding var text: String
    var placeholder: String
    var font: NSFont
    var autoFocus: Bool = false
    var onReturnAndContinue: (String) -> Void
    var onCancel: () -> Void
    var onFocusLost: (String) -> Void
    var onTabWithText: ((String) -> Void)?

    func makeNSView(context: Context) -> NSTextField {
        let tf = NSTextField()
        tf.isBordered = false
        tf.drawsBackground = false
        tf.font = font
        tf.placeholderString = placeholder
        tf.focusRingType = .none
        tf.delegate = context.coordinator
        tf.stringValue = text
        return tf
    }

    func updateNSView(_ tf: NSTextField, context: Context) {
        context.coordinator.parent = self
        if !context.coordinator.isEditing {
            tf.stringValue = text
        }
        guard context.coordinator.autoFocus, !context.coordinator.didFocus else { return }
        context.coordinator.didFocus = true
        DispatchQueue.main.async {
            tf.window?.makeFirstResponder(tf)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: AddItemTextField
        var isEditing = false
        var didFocus = false
        var autoFocus: Bool { parent.autoFocus }
        private var escapeMonitor: Any?
        /// Suppresses `onFocusLost` for the Tab→sub-subtask transition.
        private var suppressNextFocusLost = false
        /// Set when Enter is pressed with non-empty text. `control(_:textShouldEndEditing:)`
        /// returns `false` while this is true, preventing the field from resigning first
        /// responder — so the user can immediately type the next item without a focus gap.
        private var keepEditing = false

        init(_ parent: AddItemTextField) {
            self.parent = parent
            super.init()
            escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, event.keyCode == 53 else { return event }
                self.parent.onCancel()
                return nil
            }
        }

        deinit {
            if let escapeMonitor { NSEvent.removeMonitor(escapeMonitor) }
        }

        /// Returning `false` here tells AppKit NOT to end editing on this cycle, which keeps
        /// the field as first responder after Enter-with-text so the next item can be typed.
        func control(_ control: NSControl, textShouldEndEditing fieldEditor: NSText) -> Bool {
            if keepEditing {
                keepEditing = false
                return false
            }
            return true
        }

        func controlTextDidBeginEditing(_ obj: Notification) {
            isEditing = true
        }

        func controlTextDidEndEditing(_ obj: Notification) {
            isEditing = false
            if suppressNextFocusLost {
                suppressNextFocusLost = false
                return
            }
            guard let tf = obj.object as? NSTextField else { return }
            let trimmed = tf.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            parent.onFocusLost(trimmed)
        }

        func controlTextDidChange(_ obj: Notification) {
            guard let tf = obj.object as? NSTextField else { return }
            parent.text = tf.stringValue
            // Keep the insertion point visible as the user types past the field width (Bug 2).
            if let editor = tf.currentEditor() as? NSTextView {
                editor.scrollRangeToVisible(editor.selectedRange())
            }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
            if sel == #selector(NSResponder.insertNewline(_:)) {
                let trimmed = (control as? NSTextField)?.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if trimmed.isEmpty {
                    parent.onCancel()
                } else {
                    // Clear the field and notify the parent before AppKit can end editing.
                    // Setting keepEditing=true means textShouldEndEditing returns false on
                    // the next call, so the field never resigns first responder and the user
                    // can type the next subtask/sub-subtask immediately.
                    keepEditing = true
                    (control as? NSTextField)?.stringValue = ""
                    parent.text = ""
                    parent.onReturnAndContinue(trimmed)
                }
                return true
            }
            if sel == #selector(NSResponder.insertTab(_:)), let onTabWithText = parent.onTabWithText {
                let trimmed = (control as? NSTextField)?.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if !trimmed.isEmpty {
                    suppressNextFocusLost = true
                    (control as? NSTextField)?.stringValue = ""
                    parent.text = ""
                    onTabWithText(trimmed)
                }
                return true
            }
            return false
        }
    }
}

// MARK: - Add sub-subtask row

struct AddSubSubtaskRow: View {
    let taskID: UUID
    let subtaskID: UUID
    let storeVM: TodoStoreViewModel
    var autoActivate: Bool = false
    var onDismissed: (() -> Void)?

    @State private var text = ""
    @State private var isAdding = false

    var body: some View {
        if isAdding || autoActivate {
            HStack(spacing: 6) {
                Circle()
                    .stroke(Color.secondary.opacity(0.25), lineWidth: 1.2)
                    .frame(width: 14, height: 14)

                AddItemTextField(
                    text: $text,
                    placeholder: "New sub-subtask...",
                    font: .systemFont(ofSize: 12),
                    autoFocus: true,
                    onReturnAndContinue: { trimmed in
                        Task { try? await storeVM.addSubSubtask(taskID: taskID, subtaskID: subtaskID, description: trimmed) }
                    },
                    onCancel: cancel,
                    onFocusLost: { trimmed in
                        if !trimmed.isEmpty {
                            Task { try? await storeVM.addSubSubtask(taskID: taskID, subtaskID: subtaskID, description: trimmed) }
                        }
                        cancel()
                    },
                    onTabWithText: nil
                )
            }
            .padding(.horizontal, 12)
            .padding(.leading, 46)
            .padding(.vertical, 3)
            .transition(.opacity)
        } else {
            HStack {
                Spacer()
                Button(action: {
                    withAnimation(.spring(response: 0.3)) {
                        isAdding = true
                    }
                }) {
                    Image(systemName: "plus")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.tertiary)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(.quaternary.opacity(0.5)))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 2)
        }
    }

    private func cancel() {
        withAnimation(.spring(response: 0.3)) {
            text = ""
            isAdding = false
        }
        onDismissed?()
    }
}

// MARK: - Add subtask row

struct AddSubtaskRow: View {
    let taskID: UUID
    let storeVM: TodoStoreViewModel
    var autoActivate: Bool = false
    var onActivated: (() -> Void)?
    var onDismissed: (() -> Void)?
    var onTabAfterAdd: ((_ subtaskID: UUID) -> Void)?

    @State private var isAdding = false
    @State private var text = ""
    @State private var wasAutoActivated = false

    var body: some View {
        Group {
            if isAdding {
                HStack(spacing: 8) {
                    Circle()
                        .stroke(Color.secondary.opacity(0.25), lineWidth: 1.5)
                        .frame(width: 18, height: 18)

                    AddItemTextField(
                        text: $text,
                        placeholder: "New subtask...",
                        font: .systemFont(ofSize: 13),
                        autoFocus: true,
                        onReturnAndContinue: { trimmed in
                            Task { try? await storeVM.addSubtask(taskID: taskID, description: trimmed) }
                        },
                        onCancel: cancel,
                        onFocusLost: { trimmed in
                            if !trimmed.isEmpty {
                                Task { try? await storeVM.addSubtask(taskID: taskID, description: trimmed) }
                            }
                            cancel()
                        },
                        onTabWithText: { trimmed in
                            Task {
                                if let newSubtask = try? await storeVM.addSubtask(taskID: taskID, description: trimmed) {
                                    await MainActor.run {
                                        text = ""
                                        onTabAfterAdd?(newSubtask.id)
                                    }
                                }
                            }
                        }
                    )

                    if !text.isEmpty {
                        Text("⇥ add step")
                            .font(.system(size: 10))
                            .foregroundStyle(.tertiary)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.leading, 22)
                .padding(.vertical, 5)
                .transition(.opacity)
            } else {
                HStack {
                    Spacer()
                    Button(action: {
                        withAnimation(.spring(response: 0.3)) {
                            isAdding = true
                        }
                    }) {
                        Image(systemName: "plus")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.tertiary)
                            .frame(width: 26, height: 26)
                            .background(Circle().fill(.quaternary.opacity(0.5)))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 2)
            }
        }
        .onAppear {
            if autoActivate {
                isAdding = true
                wasAutoActivated = true
                onActivated?()
            }
        }
        .onChange(of: autoActivate) { _, newValue in
            if newValue {
                isAdding = true
                wasAutoActivated = true
                onActivated?()
            }
        }
    }

    private func cancel() {
        let shouldNotifyDismissed = wasAutoActivated
        withAnimation(.spring(response: 0.3)) {
            text = ""
            isAdding = false
        }
        if shouldNotifyDismissed {
            wasAutoActivated = false
            onDismissed?()
        }
    }
}

// MARK: - Inline edit field (NSViewRepresentable)
//
// Uses NSTextView so text wraps when it reaches the field width, matching the
// display-mode Text() view.  sizeThatFits reports the wrapped height so SwiftUI
// expands the row automatically.

struct InlineEditField: NSViewRepresentable {
    @Binding var text: String
    var font: NSFont
    var clickX: CGFloat?
    var onCommit: () -> Void
    var onCancel: () -> Void
    var onTab: (() -> Void)?

    func makeNSView(context: Context) -> NSTextView {
        let tv = NSTextView()
        tv.isEditable = true
        tv.isSelectable = true
        tv.isRichText = false
        tv.font = font
        tv.backgroundColor = .clear
        tv.drawsBackground = false
        tv.focusRingType = .none
        tv.textContainerInset = .zero
        tv.textContainer?.lineFragmentPadding = 0
        // Horizontal wrapping: the container tracks the view width and the view
        // does NOT resize horizontally, so text wraps instead of scrolling.
        tv.isHorizontallyResizable = false
        tv.isVerticallyResizable = true
        tv.autoresizingMask = [.width]
        tv.textContainer?.widthTracksTextView = true
        tv.textContainer?.heightTracksTextView = false
        tv.isAutomaticLinkDetectionEnabled = false
        tv.isAutomaticDataDetectionEnabled = false
        tv.isAutomaticTextCompletionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.allowsUndo = true
        tv.string = text
        tv.textColor = .labelColor
        tv.typingAttributes = [.font: font, .foregroundColor: NSColor.labelColor]
        tv.delegate = context.coordinator
        return tv
    }

    func updateNSView(_ tv: NSTextView, context: Context) {
        context.coordinator.parent = self
        if !context.coordinator.isEditing {
            tv.string = text
            tv.font = font
            tv.textColor = .labelColor
            tv.typingAttributes = [.font: font, .foregroundColor: NSColor.labelColor]
        }
        guard !context.coordinator.didFocus else { return }
        context.coordinator.didFocus = true
        let savedClickX = clickX
        DispatchQueue.main.async {
            guard let window = tv.window, window.makeFirstResponder(tv) else { return }
            let length = tv.string.utf16.count
            let offset: Int
            if let x = savedClickX {
                let pt = NSPoint(x: x + tv.textContainerOrigin.x, y: tv.bounds.midY)
                offset = min(tv.characterIndexForInsertion(at: pt), length)
            } else {
                offset = length
            }
            tv.setSelectedRange(NSRange(location: offset, length: 0))
            tv.scrollRangeToVisible(tv.selectedRange())
        }
    }

    /// Reports the height needed to show the wrapped text so SwiftUI resizes the row.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView tv: NSTextView, context: Context) -> CGSize? {
        guard let lm = tv.layoutManager, let tc = tv.textContainer else { return nil }
        let width = max(1, proposal.width ?? 200)
        tc.containerSize = CGSize(width: width, height: .greatestFiniteMagnitude)
        lm.ensureLayout(for: tc)
        let used = lm.usedRect(for: tc)
        let minH = lm.defaultLineHeight(for: font)
        return CGSize(width: width, height: max(minH, ceil(used.height)))
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    class Coordinator: NSObject, NSTextViewDelegate {
        var parent: InlineEditField
        var didFocus = false
        var isEditing = false
        private var didFinish = false
        private var escapeMonitor: Any?

        init(_ parent: InlineEditField) {
            self.parent = parent
            super.init()
            escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, event.keyCode == 53, !self.didFinish else { return event }
                self.didFinish = true
                self.isEditing = false
                self.didFocus = false
                self.parent.onCancel()
                return nil
            }
        }

        deinit {
            if let escapeMonitor { NSEvent.removeMonitor(escapeMonitor) }
        }

        func textDidBeginEditing(_ notification: Notification) {
            isEditing = true
            didFinish = false
        }

        func textDidChange(_ notification: Notification) {
            guard let tv = notification.object as? NSTextView else { return }
            parent.text = tv.string
        }

        func textDidEndEditing(_ notification: Notification) {
            defer { didFocus = false }
            guard !didFinish else { return }
            didFinish = true
            isEditing = false
            parent.onCommit()
        }

        func textView(_ textView: NSTextView, doCommandBy sel: Selector) -> Bool {
            if sel == #selector(NSResponder.insertNewline(_:)) {
                guard !didFinish else { return true }
                didFinish = true
                parent.onCommit()
                return true
            }
            if sel == #selector(NSResponder.cancelOperation(_:)) {
                guard !didFinish else { return true }
                didFinish = true
                didFocus = false
                parent.onCancel()
                return true
            }
            if sel == #selector(NSResponder.insertTab(_:)), let onTab = parent.onTab {
                guard !didFinish else { return true }
                didFinish = true
                parent.onCommit()
                onTab()
                return true
            }
            return false
        }
    }
}

// MARK: - Click-outside-to-dismiss modifier

private struct ClickOutsideDismissModifier: ViewModifier {
    @State private var monitor: Any?

    func body(content: Content) -> some View {
        content
            .onAppear {
                guard monitor == nil else { return }
                monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
                    if let window = event.window,
                       let contentView = window.contentView {
                        let hitView = contentView.hitTest(event.locationInWindow)
                        if !(hitView is NSTextView) {
                            window.makeFirstResponder(nil)
                        }
                    }
                    return event
                }
            }
            .onDisappear {
                if let monitor {
                    NSEvent.removeMonitor(monitor)
                }
                monitor = nil
            }
    }
}

extension View {
    func dismissEditingOnClickOutside() -> some View {
        modifier(ClickOutsideDismissModifier())
    }
}
