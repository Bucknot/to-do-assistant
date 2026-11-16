import SwiftUI

// MARK: - TaskListSnippetView

struct TaskListSnippetView: View {
    let tasks: [TodoTask]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("\(tasks.count) Task\(tasks.count == 1 ? "" : "s")", systemImage: "checklist")
                    .font(.headline)
                    .foregroundStyle(.primary)
                Spacer()
            }
            .padding(.bottom, 2)

            if tasks.isEmpty {
                Text("No tasks found.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 8)
            } else {
                ForEach(tasks.prefix(6)) { task in
                    HStack(spacing: 8) {
                        Image(systemName: statusIcon(task.status))
                            .foregroundStyle(statusColor(task.status))
                            .font(.system(size: 14))

                        VStack(alignment: .leading, spacing: 2) {
                            Text(task.description)
                                .font(.system(size: 13, weight: .medium))
                                .lineLimit(1)

                            if !task.subtasks.isEmpty {
                                let doneCount = task.subtasks.filter { $0.status == .completed }.count
                                Text("\(doneCount)/\(task.subtasks.count) subtasks")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                        }

                        Spacer()

                        Text(task.status.rawValue.replacingOccurrences(of: "_", with: " ").capitalized)
                            .font(.system(size: 10, weight: .medium))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(statusColor(task.status).opacity(0.15))
                            .clipShape(Capsule())
                    }
                    .padding(.vertical, 3)

                    if task.id != tasks.prefix(6).last?.id {
                        Divider()
                    }
                }

                if tasks.count > 6 {
                    Text("+ \(tasks.count - 6) more tasks")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.top, 2)
                }
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func statusIcon(_ status: TaskStatus) -> String {
        switch status {
        case .open: return "circle"
        case .inProgress: return "arrow.triangle.2.circlepath.circle"
        case .completed: return "checkmark.circle.fill"
        }
    }

    private func statusColor(_ status: TaskStatus) -> Color {
        switch status {
        case .open: return .blue
        case .inProgress: return .orange
        case .completed: return .green
        }
    }
}

// MARK: - TaskDetailSnippetView

struct TaskDetailSnippetView: View {
    let task: TodoTask

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: task.status == .completed ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(task.status == .completed ? .green : .blue)
                Text(task.description)
                    .font(.headline)
                Spacer()
            }

            if task.subtasks.isEmpty {
                Text("No subtasks.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                Text("Subtasks (\(task.subtasks.count)):")
                    .font(.caption.bold())
                    .foregroundStyle(.secondary)

                VStack(alignment: .leading, spacing: 6) {
                    ForEach(task.subtasks) { sub in
                        HStack(spacing: 6) {
                            Image(systemName: sub.status == .completed ? "checkmark.circle" : "circle")
                                .font(.system(size: 11))
                                .foregroundStyle(sub.status == .completed ? .green : .secondary)
                            Text(sub.description)
                                .font(.system(size: 12))
                                .lineLimit(1)
                            Spacer()
                        }
                        .padding(.leading, 8)

                        // Sub-subtasks
                        ForEach(sub.subsubtasks) { ss in
                            HStack(spacing: 6) {
                                Image(systemName: ss.status == .completed ? "checkmark" : "minus")
                                    .font(.system(size: 9))
                                    .foregroundStyle(ss.status == .completed ? .green : .secondary)
                                Text(ss.description)
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                Spacer()
                            }
                            .padding(.leading, 20)
                        }
                    }
                }
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
