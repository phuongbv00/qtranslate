# qTranslate

App dịch trên thanh menu macOS: **bôi đen text ở bất kỳ app nào → nhấn ⌥T → popup hiện bản dịch ngay cạnh con trỏ** (stream dần).

- Dùng **API key của Claude** (mặc định `claude-haiku-5-5`: nhanh, rẻ; đổi sang Sonnet 5.5 / Opus 5.5 hoặc nhập model ID tuỳ ý).
- Hoặc bất kỳ server **OpenAI-compatible** nào: OpenAI, OpenRouter, Ollama, LM Studio…
- Tự nhận diện ngôn ngữ: text nước ngoài → Tiếng Việt, text tiếng Việt → English (đổi được trong Settings, hoặc chọn ngôn ngữ đích ngay trên popup).
- Từ đơn → kèm phiên âm, từ loại, nghĩa và ví dụ.
- API key lưu trong Keychain.

## Yêu cầu

macOS 14+, Xcode 15+ (Swift 5.10+).

## Build & cài

```bash
scripts/install.sh      # build + cài vào /Applications + mở app
```

Chỉ build (ra `build/qTranslate.app`, không cài): `scripts/build-app.sh`.

Lần đầu chạy:
1. macOS hỏi quyền **Accessibility** → bật qTranslate trong System Settings → Privacy & Security → Accessibility (cần để đọc text đang bôi đen).
2. Cửa sổ Settings mở ra → tab **Provider** → dán Claude API key (lấy ở console.anthropic.com) → **Kiểm tra kết nối**.

## Dùng

| Thao tác | Cách |
|---|---|
| Dịch đoạn đang chọn | Bôi đen → **⌥T** (đổi trong Settings → Chung) |
| Copy bản dịch | ⌘C trong popup hoặc nút copy |
| Đổi ngôn ngữ đích cho lần dịch này | Menu "→ …" trên đầu popup |
| Đóng popup | Esc hoặc click ra ngoài |

## Ghi chú

- `scripts/build-app.sh` tự ký bằng chứng chỉ "Apple Development" đầu tiên trong Keychain (hoặc `SIGN_IDENTITY=…`). Nhờ chữ ký ổn định, quyền Accessibility được giữ qua các lần build. Nếu máy không có chứng chỉ, app được ký ad-hoc: mỗi lần build lại phải gỡ qTranslate khỏi danh sách Accessibility (nút −) rồi cấp lại.
- Với app không hỗ trợ Accessibility text (Chrome, Electron…), qTranslate gửi ⌘C rồi khôi phục clipboard cũ.

## Cấu trúc

```
Sources/qTranslateCore/   # provider Claude / OpenAI-compatible, SSE parser, prompt (có unit test)
Sources/qTranslate/       # app: hotkey, đọc selection, popup, Settings
Tests/qTranslateTests/
scripts/build-app.sh
```

Chạy test: `swift test`.

## License

MIT — xem [LICENSE](LICENSE).
