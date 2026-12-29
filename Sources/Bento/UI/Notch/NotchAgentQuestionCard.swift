// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
import SwiftUI

/// A question Claude Code asks, answered here: one click picks an option, or
/// the person writes their own words. It never takes the keyboard by itself,
/// and Return never answers.
struct NotchAgentQuestionCard: View {
    let request: AgentQuestionRequest
    /// Which of the waiting questions this is, "1 of 3".
    var index = 0
    var count = 1
    var center: AgentSessionCenter? = .shared
    /// The question on screen long enough to be read before a click counts:
    /// a card can take another's place under the pointer.
    @State private var armed: String?
    @State private var wantsFocus = false
    @FocusState private var typing: Bool

    private static let padding = CGSize(width: 12, height: 10)
    private let text = FeatureStrings.agentSessions

    private var draft: AgentQuestionRequest.Draft { request.drafts[request.step] }
    private var key: String { "\(request.id).\(request.step)" }
    private var locked: Bool { request.state != .waiting }

    var body: some View {
        NotchAgentCardChrome { content }
            .task(id: key) {
                try? await Task.sleep(for: .milliseconds(400))
                if !Task.isCancelled { armed = key }
            }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 8) {
            NotchAgentCardHeader(title: request.project, symbol: "questionmark.bubble.fill", tint: .orange) { accessory }
            if request.state.isOutcome {
                outcome
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    if request.questions.count > 1 {
                        Text(text.questionStep(request.step + 1, of: request.questions.count))
                            .font(.system(size: 10))
                            .foregroundStyle(.white.opacity(0.55))
                    }
                    Text(request.question.text)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.95))
                        .fixedSize(horizontal: false, vertical: true)
                }
                VStack(spacing: 6) {
                    ForEach(request.question.options.indices, id: \.self) { option($0) }
                    ownWords
                }
                .disabled(locked)
            }
        }
    }

    // MARK: Header

    private var accessory: some View {
        HStack(spacing: 8) {
            let from = [request.isDelegate ? text.subagent : nil, request.app?.displayName].compactMap { $0 }
            if !from.isEmpty {
                Text(from.joined(separator: " · "))
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.55))
                    .lineLimit(1)
            }
            if count > 1, !locked {
                Button { center?.showQuestion(after: request.id) } label: {
                    HStack(spacing: 3) {
                        Text(text.place(index + 1, of: count)).monospacedDigit()
                        Image(systemName: "chevron.right").font(.system(size: 7.5, weight: .bold))
                    }
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.85))
                    .padding(.horizontal, 7)
                    .frame(height: 17)
                    .background(.white.opacity(0.1), in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(NotchButtonStyle(cornerRadius: 8.5, lifts: false))
                .help("Show the next waiting question")
            }
            Button { center?.leave(for: request.sessionID) } label: {
                Image(systemName: "arrow.up.forward.app")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.7))
                    .frame(width: 17, height: 17)
                    .contentShape(Rectangle())
            }
            .buttonStyle(NotchButtonStyle(cornerRadius: 5, lifts: false))
            .help(text.jump)
            .accessibilityLabel(text.jump)
        }
    }

    private var outcome: some View {
        let answered = request.state == .answered
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: answered ? "checkmark.circle.fill" : "info.circle.fill").frame(width: 13)
            Text(answered ? text.answered : request.state == .tooLate ? "Already answered" : text.unconfirmed)
        }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(answered ? Color.green : Color.white.opacity(0.75))
            .fixedSize(horizontal: false, vertical: true)
            .frame(minHeight: 24)
    }

    // MARK: Answers

    private func option(_ index: Int) -> some View {
        let option = request.question.options[index]
        let picked = draft.picked.contains(index)
        let several = request.question.multiSelect
        return Button { pick(index) } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: several ? (picked ? "checkmark.square.fill" : "square")
                      : (picked ? "largecircle.fill.circle" : "circle"))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(picked ? Color.orange : .white.opacity(0.45))
                    .frame(width: 14)
                VStack(alignment: .leading, spacing: 2) {
                    Text(option.label)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.95))
                    if !option.detail.isEmpty {
                        Text(option.detail)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.white.opacity(0.6))
                    }
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
            .background(.white.opacity(picked ? 0.13 : 0.07), in: Self.shape)
            .contentShape(Self.shape)
        }
        .buttonStyle(NotchButtonStyle(cornerRadius: 10, lifts: false))
        .accessibilityAddTraits(picked ? .isSelected : [])
    }

    /// The last row: back, the person's own words, and the button that sends
    /// what a click on an option alone does not.
    private var ownWords: some View {
        HStack(spacing: 6) {
            if request.step > 0 {
                Button { act { $0.step -= 1 } } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.8))
                        .frame(width: 32, height: 32)
                        .background(.white.opacity(0.07), in: Self.shape)
                        .contentShape(Self.shape)
                }
                .buttonStyle(NotchButtonStyle(cornerRadius: 10, lifts: false))
                .help(text.previousQuestion)
                .accessibilityLabel(text.previousQuestion)
            }
            if draft.text == nil {
                Button {
                    wantsFocus = true
                    act { request in
                        request.drafts[request.step].text = ""
                        if !request.question.multiSelect { request.drafts[request.step].picked = [] }
                    }
                } label: {
                    row { Text(text.typeAnswer).foregroundStyle(.white.opacity(0.6)) }
                }
                .buttonStyle(NotchButtonStyle(cornerRadius: 10, lifts: false))
            } else {
                row {
                    // Read live, so Return right after a key never brings
                    // back what this view was last drawn with.
                    TextField(text.typeAnswer, text: Binding(get: {
                        let live = center?.questions.requests.first { $0.id == request.id } ?? request
                        return live.drafts[request.step].text ?? ""
                    }, set: { typed in
                        center?.updateQuestion(request.id) { $0.drafts[request.step].text = typed }
                    }))
                    .textFieldStyle(.plain)
                    .focused($typing)
                    .onAppear {
                        guard wantsFocus else { return }
                        wantsFocus = false
                        NotchService.shared.presentationWindow?.makeKey()
                        typing = true
                    }
                }
                .overlay { Self.shape.strokeBorder(.white.opacity(typing ? 0.34 : 0), lineWidth: 1) }
            }
            if request.question.multiSelect || !draft.isEmpty || draft.text != nil || locked {
                Button(action: advance) {
                    Group {
                        if locked {
                            ProgressView().controlSize(.small).scaleEffect(0.8)
                        } else {
                            Text(request.isLast ? text.send : text.next)
                        }
                    }
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 64, height: 32)
                    .background(Color.orange.opacity(locked ? 0.25 : 0.75), in: Self.shape)
                    .contentShape(Self.shape)
                }
                .buttonStyle(NotchButtonStyle(cornerRadius: 10, lifts: false))
                .disabled(draft.isEmpty)
            }
        }
    }

    private func row(@ViewBuilder _ content: () -> some View) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "pencil")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.45))
                .frame(width: 14)
            content().font(.system(size: 12))
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, minHeight: 32, maxHeight: 32)
        .background(.white.opacity(0.07), in: Self.shape)
        .contentShape(Self.shape)
    }

    private static let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)

    // MARK: Actions

    private func act(_ change: (inout AgentQuestionRequest) -> Void) {
        guard armed == key else { return }
        center?.updateQuestion(request.id, change)
    }

    /// One choice answers a question by itself; several wait for the button.
    private func pick(_ index: Int) {
        guard armed == key else { return }
        let several = request.question.multiSelect
        act { request in
            guard several else { request.drafts[request.step] = .init(picked: [index]); return }
            request.drafts[request.step].picked.formSymmetricDifference([index])
        }
        if !several { advance() }
    }

    private func advance() {
        guard armed == key else { return }
        if request.isLast { center?.sendAnswer(request.id) } else { act { $0.step += 1 } }
    }

    // MARK: Size

    /// The card's height at a width, measured as SwiftUI lays it out, so the
    /// island makes room for every line of a long question.
    @MainActor static func height(_ request: AgentQuestionRequest, width: CGFloat) -> CGFloat {
        if let measured, measured.request == request, measured.width == width { return measured.height }
        let card = NotchAgentQuestionCard(request: request, center: nil)
        let host = NSHostingController(rootView: card.content.frame(width: width - padding.width * 2))
        let height = (host.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude)).height + padding.height * 2)
            .rounded(.up)
        measured = (request, width, height)
        return height
    }

    @MainActor private static var measured: (request: AgentQuestionRequest, width: CGFloat, height: CGFloat)?
}
