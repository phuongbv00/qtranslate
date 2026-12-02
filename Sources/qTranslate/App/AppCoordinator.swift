import AppKit
import Combine
import SwiftUI

/// Wires the hotkey → selection → popup → streamed translation, and owns the windows.
@MainActor
final class AppCoordinator: ObservableObject {
    static let shared = AppCoordinator()

    let settings = SettingsStore()
    @Published private(set) var hotkeyRegistered = false

    private let panel = PopupPanel()
    private var currentModel: TranslationViewModel?
    private var cancellables = Set<AnyCancellable>()

    private init() {
        panel.onClose = { [weak self] in
            self?.currentModel?.cancel()
            self?.currentModel = nil
        }
    }

    func start() {
        HotkeyManager.shared.onPressed = { [weak self] in
            Task { @MainActor in await self?.translateSelection() }
        }
        settings.$hotkey
            .removeDuplicates()
            .sink { [weak self] hotkey in
                self?.hotkeyRegistered = HotkeyManager.shared.register(hotkey)
            }
            .store(in: &cancellables)

        if !AccessibilityPermission.isTrusted {
            AccessibilityPermission.requestIfNeeded()
        }
        if ProcessInfo.processInfo.arguments.contains("--preview-popup") {
            showPreviewPopup()
            return
        }
        if settings.provider == .claude && settings.claudeAPIKey.isEmpty {
            showSettings()
        }
    }

    // MARK: Translate

    func translateSelection() async {
        let mouse = NSEvent.mouseLocation

        guard AccessibilityPermission.isTrusted else {
            AccessibilityPermission.requestIfNeeded()
            showPopup(
                text: "",
                error: "qTranslate needs Accessibility access to read the selected text. Enable qTranslate in System Settings → Privacy & Security → Accessibility, then try again.",
                at: mouse
            )
            return
        }

        guard let text = await SelectionReader.readSelectedText()?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty else {
            showPopup(text: "", error: "No selected text found.", at: mouse)
            return
        }
        showPopup(text: text, error: nil, at: mouse)
    }

    private func showPopup(text: String, error: String?, at point: NSPoint) {
        currentModel?.cancel()
        let model = TranslationViewModel(sourceText: text, settings: settings, errorMessage: error)
        model.onClose = { [weak self] in self?.panel.dismiss() }
        model.onOpenSettings = { [weak self] in
            self?.panel.dismiss()
            self?.showSettings()
        }
        currentModel = model
        panel.show(PopupView(model: model), near: point)
        if error == nil { model.start() }
    }

    /// Opens the popup with sample content, to check the design without an API call:
    /// `open build/qTranslate.app --args --preview-popup`
    private func showPreviewPopup() {
        let model = TranslationViewModel(
            sourceText: "CSはCSが管理する専用の詳細画面があるのでそこでCS用のダイアログを表示するのがよいとおもいます。",
            settings: settings
        )
        model.onClose = { [weak self] in self?.panel.dismiss() }
        model.onOpenSettings = { [weak self] in self?.showSettings() }
        model.showPreview(
            translation: """
            ## Đề xuất
            Vì CS có **màn hình chi tiết riêng**, tôi nghĩ nên hiển thị hộp thoại dành cho CS ở đó.

            - Tránh việc hành vi thay đổi tùy theo *người dùng đăng nhập*
            - Giữ `CSDialog` tách biệt khỏi màn hình Admin
            1. Hoàn thiện trước ngày 23/12
            2. Nếu dời triển khai sang năm sau thì revert
            """,
            providerName: "Claude · \(settings.claudeModel)"
        )
        currentModel = model
        let frame = NSScreen.main?.visibleFrame ?? .zero
        panel.show(PopupView(model: model), near: NSPoint(x: frame.midX - 280, y: frame.midY + 200))
    }

    // MARK: Settings window

    func showSettings() {
        NSApp.activate(ignoringOtherApps: true)
        NotificationCenter.default.post(name: .qTranslateOpenSettings, object: nil)
        // Bring the Settings window forward once SwiftUI has created/shown it.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            NSApp.activate(ignoringOtherApps: true)
            NSApp.windows.first { $0.identifier?.rawValue.contains("Settings") == true || $0.title == "General" || $0.title == "Provider" }?
                .orderFrontRegardless()
        }
    }
}
