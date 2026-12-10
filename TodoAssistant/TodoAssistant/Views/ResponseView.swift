import SwiftUI

// MARK: - Chat history (scrollable message list)

struct ChatHistoryView: View {
    let messages: [ChatMessage]
    let isLoading: Bool

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                if messages.isEmpty && !isLoading {
                    emptyState
                } else {
                    LazyVStack(spacing: 6) {
                        ForEach(messages) { message in
                            ChatBubbleView(message: message)
                                .id(message.id)
                        }

                        if isLoading {
                            TypingIndicator()
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 12)
                                .id("loading")
                        }
                    }
                    .padding(.vertical, 10)
                }
            }
            .onChange(of: messages.count) { _, _ in
                withAnimation(.easeOut(duration: 0.2)) {
                    if let last = messages.last {
                        proxy.scrollTo(last.id, anchor: .bottom)
                    }
                }
            }
            .onChange(of: isLoading) { _, newValue in
                if newValue {
                    withAnimation(.easeOut(duration: 0.2)) {
                        proxy.scrollTo("loading", anchor: .bottom)
                    }
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Spacer()
            Image(systemName: "bubble.left.and.text.bubble.right")
                .font(.system(size: 34))
                .foregroundStyle(.quaternary)
            Text("Ask the assistant anything")
                .font(.system(size: 14))
                .foregroundStyle(.tertiary)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.top, 40)
    }
}

// MARK: - Single chat bubble

struct ChatBubbleView: View {
    let message: ChatMessage

    var body: some View {
        if message.role == .tool {
            toolCallRow
        } else {
            chatBubble
        }
    }

    private var chatBubble: some View {
        HStack {
            if message.role == .user { Spacer(minLength: 30) }

            Text(message.text)
                .font(.system(size: 14))
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(bubbleColor)
                )
                .foregroundStyle(message.role == .user ? .white : .primary)
                .textSelection(.enabled)

            if message.role == .assistant { Spacer(minLength: 30) }
        }
        .padding(.horizontal, 10)
        .transition(.asymmetric(
            insertion: .move(edge: .bottom).combined(with: .opacity),
            removal: .opacity
        ))
    }

    private var toolCallRow: some View {
        HStack(spacing: 5) {
            Image(systemName: "wrench.and.screwdriver")
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(.tertiary)
            Text(message.text)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.secondary.opacity(0.07))
        )
        .padding(.horizontal, 10)
        .transition(.asymmetric(
            insertion: .move(edge: .bottom).combined(with: .opacity),
            removal: .opacity
        ))
    }

    private var bubbleColor: Color {
        switch message.role {
        case .user: return .accentColor
        case .assistant: return .secondary.opacity(0.12)
        case .tool: return .clear
        }
    }
}

// MARK: - Animated typing indicator

struct TypingIndicator: View {
    // Driven by TimelineView rather than a `Timer.publish` stored on the struct. The
    // stored publisher was re-created every time the parent re-rendered, and its
    // `withAnimation` invalidated the whole chat list four times a second.
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.4)) { context in
            let dotIndex = Int(context.date.timeIntervalSinceReferenceDate / 0.4) % 3
            HStack(spacing: 4) {
                ForEach(0..<3, id: \.self) { i in
                    Circle()
                        .fill(Color.secondary)
                        .frame(width: 6, height: 6)
                        .opacity(dotIndex == i ? 1.0 : 0.3)
                        .scaleEffect(dotIndex == i ? 1.3 : 1.0)
                }
            }
            .animation(.easeInOut(duration: 0.2), value: dotIndex)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.secondary.opacity(0.12))
        )
    }
}
