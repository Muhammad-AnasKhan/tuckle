import SwiftUI
import TuckleCore

/// Claude's multiple-choice questions, one at a time.
struct QuestionCard: View {
    let approval: Approval
    let answer: ([String: String]) -> Void
    let open: () -> Void

    @State private var index = 0
    @State private var answers: [String: String] = [:]
    @State private var picked: Set<String> = []
    /// Ignores clicks at first, in case the card appeared under a click meant for something else.
    @State private var armed = false

    var body: some View {
        let question = approval.questions[index]
        VStack(alignment: .leading, spacing: 10) {
            CardTitle(mood: .asking, name: approval.name, folder: nil, title: question.question,
                      badge: approval.questions.count > 1 ? "\(index + 1)/\(approval.questions.count)" : nil, open: open)
            if let detail = question.detail {
                Text(detail).font(.system(size: 12)).foregroundStyle(.white.opacity(0.65)).lineLimit(6)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(spacing: 6) {
                ForEach(question.options, id: \.label) { option in
                    Button { choose(option.label, in: question) } label: { row(option, multiple: question.multiSelect == true) }
                        .buttonStyle(.plain)
                }
            }
            .disabled(!armed)
            if question.multiSelect == true {
                Button { next(question, picked: question.options.map(\.label).filter(picked.contains)) } label: {
                    CardButtonLabel(title: "Done", prominent: true)
                }
                .buttonStyle(.plain)
                .frame(height: 30)
                .disabled(picked.isEmpty || !armed)
                .opacity(picked.isEmpty ? 0.4 : 1)
            }
        }
        .padding(12)
        .modifier(Glow(color: ActivityState.waiting.color))
        .task(id: index) {
            armed = false
            try? await Task.sleep(for: .milliseconds(400))
            armed = true
        }
    }

    private func row(_ option: Question.Option, multiple: Bool) -> some View {
        HStack(spacing: 9) {
            if multiple {
                Image(systemName: picked.contains(option.label) ? "checkmark.circle.fill" : "circle").font(.system(size: 13))
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(option.label).font(.system(size: 12, weight: .medium)).foregroundStyle(.white)
                if let description = option.description, !description.isEmpty {
                    Text(description).font(.system(size: 11)).foregroundStyle(.white.opacity(0.5)).lineLimit(2)
                }
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white.opacity(0.8))
        .padding(.horizontal, 11)
        .padding(.vertical, 7)
        .background(.white.opacity(picked.contains(option.label) ? 0.22 : 0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .contentShape(Rectangle())
    }

    private func choose(_ label: String, in question: Question) {
        guard question.multiSelect == true else { return next(question, picked: [label]) }
        picked.formSymmetricDifference([label])
    }

    private func next(_ question: Question, picked labels: [String]) {
        answers[question.question] = labels.joined(separator: ", ")
        picked = []
        if index + 1 < approval.questions.count { index += 1 } else { answer(answers) }
    }
}

/// The turtle, who is asking and what.
struct CardTitle: View {
    let mood: Turtle.Mood
    let name: String
    let folder: String?
    let title: String
    let badge: String?
    let open: () -> Void

    var body: some View {
        HStack(spacing: 11) {
            Turtle(mood: mood, width: 58)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(name).font(.system(size: 12, weight: .semibold)).foregroundStyle(ActivityState.waiting.color).layoutPriority(1)
                    if let folder {
                        Text(folder).font(.system(size: 11)).foregroundStyle(.white.opacity(0.4)).truncationMode(.head)
                    }
                }
                .lineLimit(1)
                Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if let badge { Text(badge).font(.system(size: 11, weight: .semibold)).foregroundStyle(ActivityState.waiting.color) }
            Button(action: open) {
                Image(systemName: "arrow.up.forward").font(.system(size: 10, weight: .semibold))
                    .frame(width: 24, height: 24).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white.opacity(0.6))
            .accessibilityLabel("Answer in Claude instead")
        }
    }
}

struct CardButtonLabel: View {
    let title: String
    let prominent: Bool

    var body: some View {
        Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(prominent ? .black : .white)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(prominent ? .white : .white.opacity(0.16), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
    }
}

extension Approval {
    var name: String { project ?? title }
}
