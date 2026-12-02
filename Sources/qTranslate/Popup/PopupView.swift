import AppKit
import SwiftUI
import qTranslateCore

struct PopupView: View {
    @ObservedObject var model: TranslationViewModel

    private let width: CGFloat = 560
    private let maxTranslationHeight: CGFloat = 420
    private let hPad: CGFloat = 18

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.horizontal, hPad)
                .padding(.top, 14)
                .padding(.bottom, 12)

            content
                .padding(.horizontal, hPad)
                .padding(.vertical, 16)

            footer
                .padding(.horizontal, hPad)
                .padding(.top, 2)
                .padding(.bottom, 16)
        }
        .frame(width: width, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .modifier(PanelChrome(cornerRadius: PopupPanel.cornerRadius))
    }

    // MARK: Header — direction picker + close

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            Menu {
                Button("Auto (from Settings)") { model.targetOverride = nil }
                Divider()
                ForEach(Language.all) { language in
                    Button(language.displayName) { model.targetOverride = language }
                }
            } label: {
                HStack(spacing: 6) {
                    Text(model.sourceLabel)
                        .foregroundStyle(.secondary)
                    Image(systemName: "arrow.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.tertiary)
                    Text(model.targetLabel)
                        .foregroundStyle(.primary)
                }
                .font(.system(size: 13, weight: .semibold))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .modifier(GlassCapsule())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Choose the target language for this translation")

            Spacer(minLength: 0)

            Button { model.onClose?() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 26, height: 26)
                    .modifier(GlassCapsule())
            }
            .buttonStyle(.plain)
            .help("Close (Esc)")
        }
    }

    // MARK: Translation / loading / error

    @ViewBuilder
    private var content: some View {
        if let error = model.errorMessage {
            VStack(alignment: .leading, spacing: 12) {
                if !model.translation.isEmpty { translationText }
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(error)
                        .font(.system(size: 13))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(12)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.orange.opacity(0.12))
                )
                if model.needsAPIKeyHint {
                    Button("Open Settings") { model.onOpenSettings?() }
                        .controlSize(.regular)
                }
            }
        } else if model.translation.isEmpty && model.isLoading {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Translating…")
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
            }
            .frame(height: 22)
        } else {
            translationText
        }
    }

    private static let renderer = MarkdownRenderer()

    private var translationText: some View {
        let markdown = model.translation.trimmingCharacters(in: .whitespacesAndNewlines)
        let rendered = Self.renderer.render(markdown)
        // Height is computed up front with the same layout engine as the text view,
        // so streamed chunks lay out in one pass (no flicker).
        let contentHeight = MarkdownRenderer.height(of: rendered, width: width - hPad * 2) + 2
        return RichTextView(text: rendered)
            .frame(height: min(max(contentHeight, 20), maxTranslationHeight))
            .transaction { $0.animation = nil }
    }

    // MARK: Footer — provider + actions

    private var footer: some View {
        HStack(spacing: 10) {
            if model.isLoading && !model.translation.isEmpty {
                ProgressView().controlSize(.mini)
            }
            Text(model.providerName)
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
                .lineLimit(1)

            Spacer(minLength: 12)

            Button { model.copyTranslation() } label: {
                Label(model.copied ? "Copied" : "Copy", systemImage: model.copied ? "checkmark" : "doc.on.doc")
            }
            .modifier(GlassButton())
            .keyboardShortcut("c", modifiers: .command)
            .disabled(model.translation.isEmpty)
        }
        .controlSize(.large)
    }
}

// MARK: - Liquid Glass (macOS 26+) with material fallback

private struct PanelChrome: ViewModifier {
    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if #available(macOS 26.0, *) {
            content // the panel hosts this in an NSGlassEffectView
        } else {
            content
                .background(.regularMaterial, in: shape)
                .overlay(shape.strokeBorder(.separator, lineWidth: 0.5))
        }
    }
}

private struct GlassCapsule: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.glassEffect(.regular.interactive(), in: Capsule())
        } else {
            content.background(Color.primary.opacity(0.07), in: Capsule())
        }
    }
}

private struct GlassButton: ViewModifier {
    var prominent = false

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            if prominent {
                content.buttonStyle(.glassProminent)
            } else {
                content.buttonStyle(.glass)
            }
        } else {
            if prominent {
                content.buttonStyle(.borderedProminent)
            } else {
                content.buttonStyle(.bordered)
            }
        }
    }
}
