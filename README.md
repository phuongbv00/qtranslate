# qTranslate

A macOS menu bar translator: **select text in any app → press ⌥T → the translation streams into a popup right next to the pointer.**

- Works with a **Claude API key** (default `claude-haiku-5-5`: fast and cheap; switch to Sonnet 5.5 / Opus 5.5 or enter any model ID).
- Or any **OpenAI-compatible** server: OpenAI, OpenRouter, Ollama, LM Studio…
- Automatic language detection: foreign text → your language (Vietnamese by default), text already in your language → English. Change it in Settings, or pick a target language right in the popup.
- Single words come with pronunciation, part of speech, meanings and examples.
- Markdown in the translation is rendered; Copy keeps the raw Markdown.
- API keys are stored in the macOS Keychain.

## Requirements

macOS 14+, Xcode 15+ (Swift 5.10+). Liquid Glass styling on macOS 26+.

## Build & install

```bash
scripts/install.sh      # build, install to /Applications and launch
```

Build only (outputs `build/qTranslate.app`, no install): `scripts/build-app.sh`.

On first launch:
1. macOS asks for **Accessibility** access → enable qTranslate in System Settings → Privacy & Security → Accessibility (needed to read the selected text).
2. Settings opens → **Provider** tab → paste your Claude API key (from console.anthropic.com) → **Test connection**.

## Usage

| Action | How |
|---|---|
| Translate the selection | Select text → **⌥T** (change in Settings → General) |
| Copy the translation | ⌘C in the popup or the Copy button |
| Change the target language for this translation | The "Source → Target" menu at the top of the popup |
| Close the popup | Esc or click outside |

## Notes

- `scripts/build-app.sh` signs with the first "Apple Development" certificate in your Keychain (or `SIGN_IDENTITY=…`). A stable signature keeps the Accessibility permission across rebuilds. Without a certificate the app is signed ad-hoc, and after each rebuild you have to remove qTranslate from the Accessibility list (− button) and grant it again.
- For apps that don't expose selected text via Accessibility (Chrome, Electron…), qTranslate sends ⌘C and then restores your previous clipboard.

## Project layout

```
Sources/qTranslateCore/   # Claude / OpenAI-compatible providers, SSE parser, prompts, Markdown renderer (unit tested)
Sources/qTranslate/       # app: hotkey, selection reading, popup, Settings
Tests/qTranslateTests/
scripts/                  # build-app.sh, install.sh, make-icon.swift
```

Run tests: `swift test`.

## License

MIT — see [LICENSE](LICENSE).
