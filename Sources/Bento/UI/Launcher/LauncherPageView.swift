// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
import SwiftUI

/// The page on top of the launcher's navigation stack, drawn in the space the
/// result list uses, with the same row shapes so nothing new has to be learnt.
struct LauncherPageView: View {
    @ObservedObject var navigator = LauncherNavigator.shared

    var body: some View {
        if let page = navigator.top {
            Group {
                if navigator.actionsOpen {
                    LauncherPageActionsList(actions: navigator.pageActions,
                                            selected: navigator.actionIndex)
                } else {
                    switch page.content {
                    case .list(let model): LauncherListPageView(model: model)
                    case .detail(let model): LauncherDetailPageView(model: model)
                    case .chat(let session): LauncherChatPageView(session: session)
                    case .form(let model): LauncherFormPageView(model: model)
                    }
                }
            }
            .id(page.id)
            .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                    removal: .opacity))
        }
    }
}

// MARK: - Shared row

/// One row, the same shape as the search results: icon, title, caption, and
/// the accessory or the Return glyph at the right edge.
struct LauncherRowView: View {
    let entry: CommandBarEntry
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 10) {
            LauncherIconView(entry: entry)
            VStack(alignment: .leading, spacing: 1.5) {
                Text(entry.title)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.tail)
                if !entry.subtitle.isEmpty {
                    Text(entry.subtitle)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            Spacer(minLength: 12)
            if let accessory = entry.launcher?.accessory {
                Text(accessory)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
            Image(systemName: "return")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.tertiary)
                .opacity(isSelected ? 1 : 0)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(isSelected ? Color.accentColor.opacity(0.14) : .clear))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .strokeBorder(Color.accentColor.opacity(isSelected ? 0.45 : 0), lineWidth: 1))
    }
}

struct LauncherIconView: View {
    let entry: CommandBarEntry

    var body: some View {
        switch entry.icon {
        case .symbol(let name):
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.06))
                .frame(width: 30, height: 30)
                .overlay(Image(systemName: name)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(Color.primary.opacity(0.85)))
        case .appIcon(let path), .filePath(let path):
            Image(nsImage: CommandBarIconCache.icon(forPath: path))
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 28, height: 28)
                .frame(width: 30, height: 30)
        case .clipboardImage(let name):
            ClipboardThumbnailImage(source: .stored(name: name), contentMode: .fill)
                .frame(width: 28, height: 28)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .frame(width: 30, height: 30)
        case .color(let color):
            ColorSwatch(color: color, size: 22)
                .frame(width: 30, height: 30)
        }
    }
}

// MARK: - List

struct LauncherListPageView: View {
    @ObservedObject var model: LauncherListModel

    var body: some View {
        let text = FeatureStrings.launcher(L10n.shared.language)
        VStack(spacing: 0) {
            if model.rows.isEmpty {
                LauncherPageEmpty(isLoading: model.isLoading,
                                  message: model.isLoading ? text.pageLoading : (model.emptyMessage ?? text.pageEmpty))
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 1) {
                            ForEach(Array(model.rows.enumerated()), id: \.element.id) { index, entry in
                                Button {
                                    guard let current = model.rows.firstIndex(where: { $0.id == entry.id }),
                                          model.rows[current].title == entry.title else { return }
                                    model.selectedIndex = current
                                    CommandBarService.shared.runFromPage(entry)
                                } label: {
                                    LauncherRowView(entry: entry, isSelected: index == model.selectedIndex)
                                }
                                .buttonStyle(.plain)
                                .id(entry.id)
                            }
                        }
                        .padding(8)
                    }
                    .frame(maxHeight: CommandBarView.listCeiling)
                    .fixedSize(horizontal: false, vertical: model.rows.count <= 12)
                    .onChange(of: model.selectedIndex) { _, index in
                        guard model.rows.indices.contains(index) else { return }
                        proxy.scrollTo(model.rows[index].id)
                    }
                }
                if model.isLoading {
                    ProgressView().controlSize(.small).padding(.bottom, 6)
                }
            }
        }
    }
}

struct LauncherPageEmpty: View {
    let isLoading: Bool
    let message: String

    var body: some View {
        VStack(spacing: 10) {
            if isLoading {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: "tray")
                    .font(.system(size: 22, weight: .light))
                    .foregroundStyle(.tertiary)
            }
            Text(message)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
        .padding(.horizontal, 24)
    }
}

// MARK: - Detail

struct LauncherDetailPageView: View {
    @ObservedObject var model: LauncherDetailModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if model.isLoading && model.body.isEmpty {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(FeatureStrings.launcher(L10n.shared.language).pageLoading)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                }
                if !model.body.isEmpty {
                    if model.monospaced {
                        Text(model.body)
                            .font(.system(size: 12, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        LauncherMarkdownText(text: model.body, size: 13)
                    }
                }
                if !model.metadata.isEmpty {
                    Divider()
                    ForEach(Array(model.metadata.enumerated()), id: \.offset) { _, item in
                        HStack(alignment: .firstTextBaseline) {
                            Text(item.label)
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .frame(width: 110, alignment: .leading)
                            Text(item.value)
                                .font(.system(size: 11.5))
                                .textSelection(.enabled)
                        }
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(height: 340)
    }
}

/// Markdown as the AI and dictionaries write it: inline styles, with the
/// line breaks kept, and headings and code drawn plainly but distinctly.
struct LauncherMarkdownText: View {
    let text: String
    let size: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(LauncherMarkdownBlocks.split(text).enumerated()), id: \.offset) { _, block in
                switch block {
                case .code(let code):
                    Text(code)
                        .font(.system(size: size - 1.5, design: .monospaced))
                        .textSelection(.enabled)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.primary.opacity(0.06)))
                case .heading(let heading):
                    Text(LauncherMarkdownBlocks.attributed(heading))
                        .font(.system(size: size + 1, weight: .semibold))
                        .padding(.top, 2)
                case .text(let paragraph):
                    Text(LauncherMarkdownBlocks.attributed(paragraph))
                        .font(.system(size: size))
                        .lineSpacing(2.5)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }
}

// MARK: - Chat

struct LauncherChatPageView: View {
    @ObservedObject var session: LauncherChatSession

    var body: some View {
        let text = FeatureStrings.launcher(L10n.shared.language)
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(Array(session.messages.enumerated()), id: \.offset) { index, message in
                        if message.role == .user {
                            HStack(alignment: .top, spacing: 8) {
                                Text(text.aiYou.uppercased())
                                    .font(.system(size: 9, weight: .bold))
                                    .tracking(0.5)
                                    .foregroundStyle(.tertiary)
                                    .frame(width: 34, alignment: .leading)
                                    .padding(.top, 2)
                                Text(session.displayText(at: index))
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(4)
                                    .textSelection(.enabled)
                            }
                        } else {
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: "sparkles")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(Color.accentColor)
                                    .frame(width: 34, alignment: .leading)
                                    .padding(.top, 2)
                                LauncherMarkdownText(text: message.text, size: 13)
                            }
                            .id("answer-\(index)")
                        }
                    }
                    if session.streaming && (session.messages.last?.text.isEmpty ?? true) {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text(text.aiThinking)
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.leading, 42)
                    }
                    if let error = session.errorMessage {
                        VStack(alignment: .leading, spacing: 10) {
                            Label(error, systemImage: "exclamationmark.triangle")
                                .font(.system(size: 12))
                                .foregroundStyle(.orange)
                                .fixedSize(horizontal: false, vertical: true)
                            if !session.otherWays.isEmpty {
                                HStack(spacing: 8) {
                                    ForEach(session.otherWays) { way in
                                        Button(way.title, systemImage: way.symbolName, action: way.run)
                                    }
                                }
                                .controlSize(.small)
                            }
                        }
                        .padding(.leading, 42)
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
            }
            .frame(height: 360)
            .onChange(of: session.messages.last?.text) { _, _ in
                proxy.scrollTo("bottom", anchor: .bottom)
            }
            .overlay(alignment: .bottomTrailing) {
                if let model = session.modelName {
                    Text(model)
                        .font(.system(size: 9, design: .rounded))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Color.primary.opacity(0.05)))
                        .padding(8)
                }
            }
        }
    }
}

// MARK: - Form

struct LauncherFormField: View {
    @ObservedObject var model: LauncherFormModel
    @Binding var query: String
    @FocusState.Binding var focused: Bool

    var body: some View {
        Group {
            if model.current?.isSecure == true {
                SecureField(model.current?.placeholder ?? "", text: $query)
            } else {
                TextField(model.current?.placeholder ?? "", text: $query)
            }
        }
        .focused($focused)
        .onChange(of: model.index) { _, _ in focused = true }
    }
}

struct LauncherFormPageView: View {
    @ObservedObject var model: LauncherFormModel

    var body: some View {
        let text = FeatureStrings.launcher(L10n.shared.language)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                ForEach(Array(model.fields.enumerated()), id: \.offset) { index, field in
                    Text(index < model.index && !field.isSecure ? (model.values[index].isEmpty ? "—" : model.values[index])
                         : field.placeholder)
                        .font(.system(size: 11, weight: index == model.index ? .semibold : .regular))
                        .foregroundStyle(index == model.index ? Color.accentColor : Color.secondary)
                        .lineLimit(1)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(index == model.index
                                                   ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.05)))
                }
                Spacer()
                Text(String(format: text.formStepFormat, model.index + 1, model.fields.count))
                    .font(.system(size: 10, design: .rounded))
                    .foregroundStyle(.tertiary)
            }
            if let field = model.current {
                Text(model.index + 1 < model.fields.count
                     ? (field.isOptional ? "Optional · Return skips it" : "Return for the next field · Esc goes back")
                     : (field.isOptional ? "Optional · Return runs the command" : "Return runs the command"))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 17)
        .padding(.vertical, 12)
    }
}

// MARK: - Page actions

struct LauncherPageActionsList: View {
    let actions: [CommandBarService.RowAction]
    let selected: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            ForEach(Array(actions.enumerated()), id: \.element.id) { index, action in
                Button {
                    LauncherNavigator.shared.actionsOpen = false
                    action.run()
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: action.symbolName)
                            .font(.system(size: 13, weight: .semibold))
                            .frame(width: 30, height: 30)
                        Text(action.title)
                            .font(.system(size: 13, weight: .medium))
                        Spacer()
                        if index == 0 {
                            LauncherKeyCap("↵")
                        } else if index == 1, !action.id.hasPrefix("retry.") {
                            LauncherKeyCap("⌘↵")
                        } else if action.id == "copy" {
                            LauncherKeyCap("⌘C")
                        }
                    }
                    .foregroundStyle(action.isDestructive ? Color.red : Color.primary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(index == selected ? Color.accentColor.opacity(0.14) : .clear))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(8)
    }
}

/// A key hint in the footer's own style.
struct LauncherKeyCap: View {
    let label: String

    init(_ label: String) { self.label = label }

    var body: some View {
        Text(label)
            .font(.system(size: 9.5, weight: .semibold, design: .rounded))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(Color.primary.opacity(0.07)))
    }
}
