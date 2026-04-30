import SwiftUI

// MARK: - Editor sheet

/// A sheet-based editor for creating or updating a `LinkRule`.
/// Presents name, pattern (with live regex validation), URL template,
/// and a live preview that shows which parts of test text will become links.
struct LinkRuleEditorView: View {
    @Binding var rule: LinkRule
    let isNew: Bool
    let onSave: () -> Void
    let onCancel: () -> Void

    @State private var testInput = ""
    @State private var patternError: String? = nil

    private var isPatternValid: Bool {
        !rule.pattern.isEmpty && patternError == nil
    }

    private var canSave: Bool {
        !rule.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        isPatternValid &&
        !rule.urlTemplate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(isNew ? "New Link Rule" : "Edit Link Rule")
                .font(.system(size: 15, weight: .semibold))
                .padding(.bottom, 16)

            VStack(alignment: .leading, spacing: 14) {
                labeledField("Name") {
                    TextField("e.g. Jira Ticket", text: $rule.name)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12))
                }

                patternField

                urlTemplateField

                Divider()

                previewField
            }

            Spacer(minLength: 16)

            HStack {
                Spacer()
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button("Save", action: onSave)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSave)
            }
        }
        .padding(20)
        .frame(width: 440, height: 400)
        .onAppear { validatePattern() }
    }

    // MARK: - Pattern field

    private var patternField: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .center, spacing: 6) {
                Text("Pattern")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                patternStatusIcon
            }
            TextField("e.g. [A-Z][A-Z0-9]+-[1-9][0-9]*", text: $rule.pattern)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12, design: .monospaced))
                .onChange(of: rule.pattern) { _, _ in validatePattern() }
            if let err = patternError {
                Label(err, systemImage: "exclamationmark.circle.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Regular expression. Matched within task text — no ^ or $ anchors needed.")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private var patternStatusIcon: some View {
        if !rule.pattern.isEmpty {
            Image(systemName: isPatternValid ? "checkmark.circle.fill" : "xmark.circle.fill")
                .foregroundStyle(isPatternValid ? .green : .red)
                .font(.system(size: 12))
        }
    }

    // MARK: - URL template field

    private var urlTemplateField: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("URL Template")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
            TextField("e.g. https://jira.example.com/browse/$0", text: $rule.urlTemplate)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12, design: .monospaced))
            HStack(spacing: 4) {
                Image(systemName: "info.circle")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                Text("Use $0 for the full match, $1 / $2 … for capture groups.")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
            }
        }
    }

    // MARK: - Live preview

    private var previewField: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Preview")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)

            TextField("Enter test text to preview matches…", text: $testInput)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12))

            if !testInput.isEmpty {
                let (attributed, hasLinks) = LinkRuleEngine.apply(rules: [rule], to: testInput)
                VStack(alignment: .leading, spacing: 4) {
                    Text(hasLinks
                         ? "Matches found — underlined parts will open in your browser."
                         : "No matches found in test text.")
                        .font(.system(size: 10))
                        .foregroundStyle(hasLinks ? AnyShapeStyle(.green) : AnyShapeStyle(.tertiary))
                    Text(attributed)
                        .font(.system(size: 12))
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(.quaternary.opacity(0.4))
                        )
                }
            }
        }
    }

    // MARK: - Helpers

    private func labeledField<C: View>(
        _ label: String,
        @ViewBuilder content: () -> C
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
            content()
        }
    }

    private func validatePattern() {
        guard !rule.pattern.isEmpty else { patternError = nil; return }
        do {
            _ = try NSRegularExpression(pattern: rule.pattern)
            patternError = nil
        } catch {
            patternError = error.localizedDescription
        }
    }
}
