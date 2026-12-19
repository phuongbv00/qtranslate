# Thiết kế tính năng "Live": dịch cuộc họp trực tiếp

> Trạng thái: bản nháp thiết kế · 2026-12-19 · chưa có code.

## 1. Mục tiêu

1. **Dịch live cuộc họp online và offline.**
   - *Họp online* (Zoom, Meet, Teams, Slack huddle…): nghe **âm thanh hệ thống** (giọng người khác) và **micro** (giọng mình).
   - *Họp offline* (ngồi cùng phòng): nghe **một micro** thu tất cả mọi người.
   - Ngoài ra "offline" còn có nghĩa là **xử lý trên máy**: có chế độ nhận dạng giọng nói (STT) hoàn toàn trên thiết bị. Nếu dùng thêm một LLM chạy trên máy (Ollama / LM Studio qua provider OpenAI-compatible có sẵn), cả pipeline chạy được **không cần Internet**.
2. **Phát hiện người nói** (speaker diarization) để tự xếp transcript thành hội thoại: mỗi lượt nói là một "bong bóng" gắn tên người nói, có thể đổi tên, gộp hoặc tách người nói.

Ngoài phạm vi (để sau): tóm tắt biên bản, tham gia cuộc họp như một bot, dịch ra giọng nói (TTS), lấy tên người tham dự từ UI của ứng dụng họp.

## 2. Trải nghiệm người dùng

| Hành động | Cách làm |
|---|---|
| Bắt đầu / dừng | Phím tắt **⌥L / Alt+L** (đổi trong Settings → Live), mục trên tray, hoặc `qtranslate --live` (Wayland) |
| Chọn nguồn âm thanh | Trên thanh trên cùng của cửa sổ Live: **Họp online** (mic + hệ thống) · **Họp trực tiếp** (chỉ mic) · **Chỉ hệ thống** (xem video, webinar) |
| Đổi tên người nói | Bấm vào tên "Người 2" → gõ "Anh Minh" |
| Gộp hoặc tách người nói | Menu ⋯ của bong bóng: "Đây là Anh Minh" / "Người mới" |
| Phụ đề nổi | Bật/tắt overlay 2 dòng ở đáy màn hình, nổi trên ứng dụng họp |
| Xuất file | Markdown / SRT / JSON (có người nói và mốc thời gian) |

**Cửa sổ `live`** (thường, đổi được kích thước, dùng `WindowFrame`):

```
┌──────────────────────────────────────────────────────────┐
│ ● 12:04  Họp online ▾   Tự động → Tiếng Việt ▾   ⏸  ■  ⋯ │
├──────────────────────────────────────────────────────────┤
│ (A) Người 1 · 00:03                                      │
│   ┌─────────────────────────────────────────┐            │
│   │ Chúng ta dời deadline sang thứ Ba nhé.  │  ← bản dịch │
│   │ Let's move the deadline to Tuesday.     │  ← gốc, mờ  │
│   └─────────────────────────────────────────┘            │
│                                     Tôi · 00:07 (M)      │
│            ┌──────────────────────────────────────┐      │
│            │ OK, Tuesday works for me.            │      │
│            │ OK, thứ Ba được.                     │      │
│            └──────────────────────────────────────┘      │
│ (B) Anh Minh · 00:11                                     │
│   │ I think we also need…  ▍            ← đang nói (nghiêng) │
│                                     [ ↓ Mới nhất ]       │
└──────────────────────────────────────────────────────────┘
```

- "Tôi" ở bên phải, những người khác ở bên trái, mỗi người một màu.
- Lời đang nói hiện ngay ở dạng **partial** (chữ nghiêng). Câu chốt xong mới được dịch; bản dịch stream vào bong bóng.
- Tự cuộn xuống cuối, nhưng ngừng cuộn khi người dùng kéo lên đọc lại (khi đó có nút "↓ Mới nhất").
- Hai lượt nói liền nhau của cùng một người, cách nhau dưới 2 giây, hiện chung một bong bóng.

**Overlay `live-subtitles`**: dùng `app::windows::create_overlay` (đã dự kiến cho việc này), luôn nằm trên cùng, click xuyên qua được, và chỉ hiện bản dịch mới nhất kèm tên người nói.

**Quyền riêng tư** hiện rõ trong UI:
- Chấm đỏ ● cùng đồng hồ, và icon tray đổi sang trạng thái đang ghi.
- Mặc định **không lưu audio**. Transcript chỉ nằm trong bộ nhớ, trừ khi người dùng bật "Lưu transcript".
- Khi dùng STT đám mây, một dòng ghi chú nói rõ "Âm thanh được gửi tới ‹host›".
- Lần đầu bắt đầu, app nhắc người dùng xin phép những người tham gia trước khi ghi hoặc dịch.

## 3. Kiến trúc tổng quan

```
             ┌───────────── src-tauri/features/live ─────────────┐
 Mic ───────►│ capture (cpal)            ┐                        │
 System ────►│ capture (SCK / WASAPI /   ├─► AudioFrame 16 kHz mono│
 audio       │   PipeWire monitor)       ┘   kèm Channel           │
             └──────────────┬────────────────────────────────────┘
                            ▼
 ┌────────────────── qtranslate-core::live (thuần, có test) ──────────────────┐
 │ Segmenter (VAD + endpoint) ─► Recognizer (STT) ─► Diarizer ─► Transcript    │
 │      trait Vad                trait SpeechRecognizer  trait SpeakerEmbedder │
 │                                                          │                  │
 │                                    Translator (translate(), PromptStyle::Live)
 └──────────────────────────────────────────────┬─────────────────────────────┘
                                                ▼
                       live://utterance · live://speakers · live://status
                                                ▼
                         cửa sổ `live`   +   overlay `live-subtitles`
```

Sơ đồ đi theo ba tầng của repo (xem AGENTS.md):

| Tầng | Nội dung mới |
|---|---|
| `crates/qtranslate-core/src/live/` | Không phụ thuộc Tauri và model native. Gồm resampler, ring buffer, endpointing, LocalAgreement cho partial, online clustering người nói, mô hình transcript, orchestrator `pipeline`, STT đám mây (HTTP, test bằng `wiremock`). |
| `crates/qtranslate-speech/` (crate mới) | Engine chạy trên máy, nặng và native: `whisper-rs` (whisper.cpp) để nhận dạng, `sherpa-rs` (sherpa-onnx) cho Silero VAD và speaker embedding. Mỗi engine implement một trait của core. Tách riêng để core vẫn build và test nhanh. |
| `src-tauri/src/features/live/` | `LiveFeature: Feature`, thu âm theo từng OS, trình quản lý tải model, cửa sổ, lệnh `live_*`, sự kiện `live://…`. |

### 3.1 Thu âm thanh (`features/live/capture/{macos,windows,linux}.rs`)

| OS | Micro | Âm thanh hệ thống |
|---|---|---|
| macOS | `cpal` (CoreAudio) | **ScreenCaptureKit** `capturesAudio` (macOS 13+, dùng chung quyền Screen Recording mà tính năng screenshot đã xin). Sau này: Core Audio **process tap** (macOS 14.2+) để chỉ nghe đúng ứng dụng họp mà không cần quyền Screen Recording. |
| Windows | `cpal` (WASAPI) | **WASAPI loopback** trên thiết bị output mặc định (cpal hỗ trợ). Sau này: process loopback theo từng ứng dụng (Windows 10 2004+). |
| Linux | `cpal` (ALSA/Pulse) | Nguồn **monitor** của PipeWire/PulseAudio. Ở giai đoạn đầu có thể ẩn chế độ này: `capture::system_supported()` trả về false, tương tự `capture::supported()` của screenshot. |

- Mỗi nguồn chạy trên một luồng riêng và đẩy `AudioFrame { channel: Mic | System, t0_ms, samples: Vec<f32> }` qua `tokio::mpsc`. Core resample về 16 kHz mono.
- **Kênh là tín hiệu diarization miễn phí**: lời từ `Mic` là "Tôi", lời từ `System` là "người khác". Ở chế độ họp online, chỉ còn phải tách người nói *trong* kênh System.
- **Tiếng vọng** (dùng loa ngoài, không đeo tai nghe): mic sẽ thu lại giọng người ở xa. Biện pháp v1 là *gating*: khi kênh System đang có tiếng, một đoạn của Mic chỉ được nhận nếu năng lượng của mic cao hơn hẳn System và nội dung transcript không trùng với đoạn System cùng lúc. App cũng khuyên người dùng đeo tai nghe. Sau này có thể dùng Voice Processing I/O (AEC) của macOS.

### 3.2 Cắt đoạn (VAD + endpointing), trong core: `live/segmenter.rs`

- `trait Vad { fn speech_prob(&mut self, frame: &[f32]) -> f32 }`. Implementation là Silero VAD (khoảng 2 MB, chạy được trên mọi OS).
- Cắt đoạn khi im lặng quá `endpoint_ms` (mặc định 600 ms). Một đoạn dài quá `max_segment_ms` (15 s) bị cắt cưỡng bức ở điểm có năng lượng thấp nhất. Đoạn ngắn dưới 300 ms bị bỏ.
- Mỗi kênh có một segmenter riêng.
- Kết quả: `SpeechSegment { id, channel, start_ms, end_ms, samples }`, cùng các sự kiện "đoạn đang lớn dần" để chạy partial.

### 3.3 Nhận dạng giọng nói (STT)

```rust
pub trait SpeechRecognizer: Send + Sync {
    fn name(&self) -> String;
    /// `prompt` = thuật ngữ / tên riêng / transcript trước đó, giúp nhận đúng từ chuyên ngành.
    fn transcribe(&self, audio: &[f32], hint: RecognizeHint) -> BoxFuture<'_, Result<Recognized, SttError>>;
}
pub struct Recognized { pub text: String, pub language: Option<Language>, pub words: Vec<Word> /* có mốc thời gian nếu engine trả về */ }
```

| Engine | Dùng khi | Ghi chú |
|---|---|---|
| **Trên máy: whisper.cpp** (`whisper-rs`) | Mặc định khi đã tải model; cũng là chế độ riêng tư | Model tải khi cần, vào `app_data_dir/models/`, có kiểm tra SHA-256. Gợi ý: `large-v3-turbo` lượng tử hoá (khoảng 0,5–0,8 GB, chất lượng tốt nhất), `small` (khoảng 0,2 GB, cho máy yếu). Tăng tốc bằng Metal trên macOS, CPU trên Windows/Linux (Vulkan/CUDA để sau). |
| **Đám mây: OpenAI-compatible** `POST {base}/audio/transcriptions` | Máy yếu, hoặc không muốn tải model | Dùng được với mọi server tương thích OpenAI. Khoá API nằm ở một tài khoản keychain riêng (`stt-api-key`), không dùng chung khoá của provider dịch. Mỗi đoạn là một request multipart. |
| Sau này: STT streaming qua WebSocket, hoặc engine nhận dạng giọng nói của OS | Khi cần độ trễ thấp hơn | Thêm vào bằng cùng trait. |

**Partial khi đang nói.** Whisper không stream được, nên trong lúc một đoạn đang dài ra, app chạy lại `transcribe` khoảng mỗi 1 s trên phần audio đã có. Áp dụng chính sách **LocalAgreement-2**: tiền tố chung của hai lần chạy liên tiếp được coi là *ổn định*, phần còn lại là *chưa ổn định*. UI hiện phần ổn định bằng chữ thường, phần chưa ổn định bằng chữ nghiêng. Khi đoạn kết thúc, app chạy một lần cuối cho ra văn bản chốt. Partial chỉ chạy với engine trên máy, vì với engine đám mây thì chi phí và rate limit tăng gấp nhiều lần (có thể bật tay).

**Chống "ảo giác" của Whisper** ("Thank you for watching", câu lặp lại):
- Chỉ đưa vào STT các đoạn mà VAD xác nhận có tiếng nói.
- Bỏ kết quả khi `no_speech_prob` cao hoặc avg-logprob thấp.
- Lọc theo danh sách câu ảo giác đã biết.
- Bỏ khi transcript lặp lại y hệt đoạn trước.

### 3.4 Phát hiện người nói (diarization), trong core: `live/diarize.rs`

Có ba lớp, từ rẻ đến đắt:

1. **Theo kênh.** `Mic` cho ra người nói "Tôi" (cố định), `System` cho ra các người nói khác. Ở chế độ họp online, chỉ lớp này đã xếp được hội thoại hai phía một cách chính xác.
2. **Theo giọng (embedding), online clustering trong từng kênh.**
   - `trait SpeakerEmbedder { fn embed(&self, audio: &[f32]) -> Vec<f32> }`. Implementation là model speaker embedding ONNX qua sherpa-onnx (họ ECAPA-TDNN / CAM++ / WeSpeaker, khoảng 7–30 MB, vector 192–256 chiều).
   - Mỗi đoạn dài từ 1 s trở lên có một embedding (chuẩn hoá L2). Lấy cosine với centroid của từng người đã biết trong cùng kênh:
     - `sim ≥ τ_assign` (mặc định khoảng 0,6, chỉnh được bằng thanh "Độ nhạy"): gán cho người đó, rồi cập nhật centroid bằng trung bình có trọng số theo độ dài.
     - `sim < τ_new` và chưa đạt `max_speakers`: tạo người mới ("Người 3").
     - Ở giữa hai ngưỡng: gán tạm cho người gần nhất, đánh dấu `confidence: low` (UI hiện viền đứt).
   - Đoạn dưới 1 s quá ngắn để lấy embedding tin cậy: gán theo người vừa nói trước đó nếu khoảng nghỉ dưới 1,5 s, nếu không thì để "?" chờ đoạn sau.
   - **Phát hiện đổi người giữa một đoạn** (hai người nói nối nhau không có khoảng nghỉ): lấy embedding theo cửa sổ trượt 1,5 s, bước 0,75 s. Khi độ tương đồng giữa hai cửa sổ kề nhau tụt dưới ngưỡng, tách đoạn tại đó, dựa vào mốc thời gian từng từ của STT.
   - **Sửa sai định kỳ.** Khoảng mỗi 30 s, chạy lại agglomerative clustering trên toàn bộ embedding của kênh. Nếu hai centroid quá gần nhau thì gộp, rồi phát `live://speakers` và `live://utterance` cho các lượt bị đổi nhãn. Người dùng thấy nhãn tự sửa, giống phụ đề tự động của các ứng dụng họp.
3. **Người dùng sửa tay**, luôn thắng thuật toán. Đổi tên, gộp ("Đây là Anh Minh") hoặc tách ("Người mới") đều cập nhật centroid và *khoá* nhãn của các lượt đã sửa để lần chạy lại clustering không đổi lại.
   - **Đăng ký giọng "Tôi"** (tuỳ chọn, cho họp trực tiếp chỉ có một micro): đọc khoảng 10 s trong Settings để lưu voiceprint. Voiceprint là một vector số, lưu ở `app_data_dir`, không lưu audio. Khi có voiceprint, các đoạn khớp giọng sẽ là "Tôi" ngay cả khi chỉ có kênh Mic.

Giới hạn đã biết, ghi trong UI và tài liệu: khi hai người nói chồng lên nhau, đoạn đó chỉ được gán cho một người. Chất lượng cũng giảm khi micro ở xa hoặc phòng vang.

### 3.5 Dịch

- Mỗi lượt nói đã chốt sinh ra một `TranslateJob` với `style: PromptStyle::Live`, `context` là N (mặc định 6) cặp (gốc, bản dịch) gần nhất, rồi gọi `translate()` có sẵn. Không cần thêm logic mới vào `translate/`.
- Ngôn ngữ nguồn của mỗi lượt lấy từ Whisper (nếu có), nếu không thì dùng `detect()`. Đích là `TranslationTarget::Auto` theo `general.primary_language`, nên **cuộc họp song ngữ tự hoạt động**: lời tiếng Anh được dịch sang tiếng Việt, lời tiếng Việt được dịch sang tiếng Anh.
- Prompt `Live` được bổ sung tên người nói (`<speaker>Anh Minh</speaker>`) trong các lượt context, để LLM chọn đúng ngôi xưng hô (anh/chị/em…). Đây là thay đổi nhỏ trong `prompt.rs`, có test.
- **"Ghi chú cuộc họp"** (tuỳ chọn, nhập ở thanh trên): chủ đề, tên riêng, thuật ngữ. Ghi chú được đưa vào `hint.prompt` của STT và system prompt của bản dịch.
- **Song song nhưng giữ thứ tự.** Các bản dịch chạy trong một `JoinSet` với semaphore (3 request cùng lúc). Mỗi sự kiện mang `utterance_id`, nên lượt nào xong trước thì hiện trước mà không làm lộn thứ tự hiển thị.
- `TranslateEvent::Restart` được giữ nguyên ngữ nghĩa: xoá bản dịch của lượt đó và nhận lại.
- (Tuỳ chọn) **Dịch sớm**: khi một partial có từ 12 từ ổn định trở lên, dịch phần đó trước. Khi lượt chốt, gửi `Restart` cho lượt đó và dịch lại toàn văn. Mặc định tắt vì tốn gấp đôi request.

### 3.6 Mô hình dữ liệu và hợp đồng frontend ↔ Rust

```rust
// features/live/mod.rs, serde rename_all = "camelCase"; ipc.ts phải mirror bằng tay
pub enum Channel { Mic, System }
pub enum LiveStatus { Idle, Starting, Listening, Paused, Error }
pub struct SpeakerView { id: u32, label: String /* "Người 2" / tên đã đặt */, me: bool, channel: Channel, color: u8 }
pub struct UtteranceView {
    id: u64, revision: u32, speaker_id: Option<u32>, speaker_confidence: Confidence,
    start_ms: u64, end_ms: u64,
    stable: String, unstable: String,      // partial
    final_: bool,
    source_language: Option<String>,
    translation: Option<String>, translating: bool, error: Option<String>,
}
pub struct LiveStatusView {
    session_id: u64, status: LiveStatus, mode: CaptureMode, elapsed_ms: u64,
    stt_name: String, provider_name: String, target_label: String,
    error: Option<String>, needs_permission: Option<Permission>, needs_model: bool,
}
```

**Một ngoại lệ có chủ đích so với quy ước hiện tại.** Selection và screenshot gửi *toàn bộ* view sau mỗi cập nhật. Một cuộc họp dài 1 giờ có hàng nghìn lượt nói, nên gửi cả view mỗi lần là quá nặng. Thay vào đó, Live vẫn gửi **trọn từng đối tượng** (không gửi delta văn bản), nhưng chỉ gửi đối tượng nào thay đổi:

- `live://status`: `LiveStatusView`.
- `live://speakers`: toàn bộ danh sách người nói (danh sách này nhỏ).
- `live://utterance`: một `UtteranceView` đầy đủ (upsert theo `id`, bỏ bản cũ nếu `revision` thấp hơn).
- `live://reset`: phiên mới.

Cửa sổ mở lên gọi `live_state()` (trả về status, speakers và toàn bộ lượt nói), rồi lắng nghe sự kiện. Backend vẫn là nơi giữ toàn bộ state.

**Lệnh**: `live_state`, `live_start(mode)`, `live_stop`, `live_pause`, `live_resume`, `live_set_target(lang?)`, `live_rename_speaker(id, name)`, `live_assign_speaker(utterance_id, speaker_id | "new")`, `live_set_notes(text)`, `live_export(format) -> String`, `live_toggle_subtitles`, `live_model_status`, `live_download_model(id)` (tiến độ qua `live://model`), `live_open_permission_settings(kind)`.

### 3.7 Vòng đời và luồng xử lý

- Cả phiên Live là **một job** `Jobs::spawn("live", …)`. `live_stop` gọi `Jobs::cancel("live")`, và mọi task con (VAD, STT, dịch) đều nằm dưới job đó nên bị huỷ theo. Job `"selection"` vẫn chạy độc lập, nên vẫn dịch được text đã chọn ngay trong lúc họp.
- STT và embedding là việc tính toán chặn luồng, nên chạy bằng `spawn_blocking` trên một worker riêng, theo hàng đợi. Partial có độ ưu tiên thấp hơn đoạn chốt: nếu hàng đợi chốt bị dồn, app bỏ qua partial.
- **Ngân sách độ trễ** (từ lúc người nói ngừng đến lúc có bản dịch đầu tiên) nhắm khoảng 1,5–2,5 s:
  - endpoint 0,6 s;
  - STT trên máy khoảng 0,3–0,8 s cho 5 s audio trên Apple Silicon (máy Windows/Linux không có GPU sẽ chậm hơn; với model `small` thì chấp nhận được);
  - token đầu tiên của LLM khoảng 0,3–0,8 s.
  
  Các con số này là ước lượng, cần đo trong spike.
- **Backpressure.** Nếu STT chậm hơn thời gian thực (hàng đợi vượt 20 s audio), app hiện cảnh báo "Máy đang chậm, nên dùng model nhỏ hơn hoặc STT đám mây" và tự chuyển sang model nhỏ nếu đã tải.

### 3.8 Settings (`FeatureSettings.live`, `#[serde(default)]`)

```rust
pub struct LiveSettings {
    pub hotkey: String,                 // "Alt+KeyL"
    pub mode: CaptureMode,              // Online | InPerson | SystemOnly
    pub mic_device: Option<String>,     // None = mặc định của OS
    pub stt: SttSettings,               // engine: Local{model} | OpenAICompatible{base_url, model}
    pub diarization: bool,              // true
    pub max_speakers: u8,               // 8
    pub speaker_sensitivity: f32,       // ánh xạ sang τ_assign
    pub show_original: bool,            // true
    pub subtitles: SubtitleSettings,    // bật/tắt, cỡ chữ, vị trí
    pub save_transcripts: bool,         // false
    pub eager_translation: bool,        // false
}
```

Tab **Live** trong Settings (`src/features/live/settings.tsx`, đăng ký trong `registry.ts`) gồm:
- chọn thiết bị mic, có thanh đo mức âm;
- engine STT: nút tải model kèm dung lượng, hoặc base URL, model và key;
- bật/tắt diarization, độ nhạy, đăng ký giọng "Tôi";
- tuỳ chọn phụ đề;
- phím tắt (dùng lại `HotkeyRecorder`).

### 3.9 Quyền hệ thống và đóng gói

- **macOS**:
  - thêm `src-tauri/Info.plist` (Tauri sẽ merge) với `NSMicrophoneUsageDescription`, và sau này `NSAudioCaptureUsageDescription` cho process tap;
  - entitlement `com.apple.security.device.audio-input` cho hardened runtime;
  - âm thanh hệ thống qua ScreenCaptureKit cần quyền Screen Recording (đã có hướng dẫn trong README).
- **Windows**: quyền micro trong Privacy settings. Loopback không cần quyền.
- **Linux**: deb và rpm cần thêm thư viện âm thanh (`libasound2`; `libpulse0` nếu dùng monitor). CI cần cài thêm `libasound2-dev`.
- **Model không đi kèm bộ cài.** Nếu kèm, bộ cài sẽ phình lên hàng trăm MB, nên model được tải khi cần, có tiến độ, tiếp tục được khi tải dở và kiểm tra checksum. Việc tải do Rust làm, nên CSP của webview giữ nguyên.
- **Build native** trên cả 5 target của CI (macOS arm64, Windows x64/arm64, Linux x64/arm64): whisper.cpp và onnxruntime/sherpa-onnx phải build được trên **Windows ARM64**. Đây là rủi ro số 1, cần spike sớm. Nếu không được: tắt engine trên máy trên target đó bằng `cfg` và chỉ cho dùng STT đám mây.

## 4. Thay đổi cụ thể trong repo

| Ở đâu | Việc |
|---|---|
| `crates/qtranslate-core/src/live/` | `audio.rs` (resample, ring buffer), `segmenter.rs`, `agreement.rs` (LocalAgreement), `diarize.rs`, `transcript.rs` (lượt nói, gộp bong bóng, xuất MD/SRT/JSON), `stt/openai.rs`, `pipeline.rs` |
| `crates/qtranslate-core/src/translate/prompt.rs` | Prompt `Live` có thêm tên người nói và ghi chú cuộc họp |
| `crates/qtranslate-speech/` | `WhisperRecognizer`, `SileroVad`, `OnnxSpeakerEmbedder`, cùng `cfg` theo target |
| `src-tauri/src/features/live/` | `mod.rs` (`LiveFeature`, state, publish), `capture/{mod,macos,windows,linux}.rs`, `models.rs` (tải model), `window.rs`, `commands.rs` |
| `features::all()` | thêm `Arc::new(live::LiveFeature)` |
| `app/settings.rs` | `FeatureSettings.live`, kèm test giá trị mặc định |
| `lib.rs` | lệnh `live_*` trong `generate_handler!` |
| Frontend | `live.html` và `subtitles.html` (thêm vào `rollupOptions.input`), `src/windows/live/`, `src/windows/subtitles/`, `src/features/live/settings.tsx`, đăng ký trong `registry.ts`, kiểu và hàm trong `src/lib/ipc.ts` |
| `capabilities/default.json` | thêm cửa sổ `live` và `live-subtitles` |
| CLI | `--live` (bật/tắt), `--live-file <wav>` (chạy cả pipeline trên một file ghi âm, tương tự `--translate-image`), `--preview-live` (UI với dữ liệu mẫu, không gọi API) |
| README / AGENTS.md | mục Live, quyền hệ thống, model |

## 5. Kiểm thử

- **Unit test trong core** (nhanh, không cần model):
  - Segmenter với VAD giả (chuỗi xác suất định sẵn).
  - LocalAgreement.
  - Clustering với embedding tổng hợp: các cụm Gauss trên mặt cầu, kiểm tra gán, tạo người mới, gộp định kỳ, và nhãn đã khoá không bị đổi.
  - Gộp bong bóng; xuất SRT/MD.
  - `pipeline` chạy đầu cuối với `FakeRecognizer`, `FakeEmbedder` và `FakeProvider` (giống `translator.rs`).
  - STT OpenAI-compatible bằng `wiremock` (kiểm tra hình dạng multipart, lỗi 401/429).
- **Integration test** (`#[ignore]`, chạy tay hoặc trong job CI riêng): `--live-file` trên vài file WAV mẫu ngắn, tự ghi và có giấy phép rõ ràng (2–3 người, song ngữ). Đo DER (diarization error rate) ở mức thô và độ trễ.
- Vẫn qua `cargo clippy --workspace --all-targets -D warnings` và `npm run build` như hiện nay.

## 6. Lộ trình

| Giai đoạn | Nội dung | Kết quả |
|---|---|---|
| **Spike** (khoảng 1 tuần) | Build `whisper-rs` + `sherpa-rs` trên 5 target của CI. Đo độ trễ và RAM của `large-v3-turbo` / `small`. Thử ScreenCaptureKit audio và WASAPI loopback. | Quyết định engine và target hỗ trợ |
| **P0, MVP** | Mic + âm thanh hệ thống (macOS, Windows). STT trên máy và đám mây. Diarization **theo kênh** (Tôi / Người khác). Dịch theo lượt. Cửa sổ Live. Phím tắt, tray, `--live-file`. | Dịch được cuộc họp online hai phía |
| **P1** | Diarization theo embedding, partial bằng LocalAgreement, đổi tên / gộp / tách, overlay phụ đề, xuất file, ghi chú cuộc họp | Đáp ứng đủ hai mục tiêu |
| **P2** | Âm thanh hệ thống trên Linux, đăng ký giọng "Tôi", process tap (macOS 14.2+) theo ứng dụng, lưu lịch sử transcript, tóm tắt cuộc họp (dùng lại `llm` multi-turn), STT streaming | Hoàn thiện |

## 7. Rủi ro và câu hỏi mở

1. **Build native trên Windows ARM64 và Linux arm64** (whisper.cpp, onnxruntime). Phương án dự phòng là chỉ dùng STT đám mây trên các target đó.
2. **Hiệu năng trên máy không có GPU.** Có thể cần model `base`/`small` làm mặc định ngoài macOS.
3. **Tiếng vọng khi dùng loa ngoài** ở chế độ họp online. v1 chỉ có gating, nên chất lượng phụ thuộc thiết bị.
4. **Đúng quy định về ghi âm và thông báo** cho người tham gia: app chỉ nhắc người dùng; trách nhiệm xin phép thuộc về người dùng.
5. **Chi phí LLM**: mỗi lượt nói là một request, kèm khoảng 6 lượt context. Cần đo số request mỗi giờ trong spike và cân nhắc gộp các lượt rất ngắn.
6. **Câu hỏi cho chủ dự án**:
   - (a) Có muốn ưu tiên họp trực tiếp (một micro, cần diarization theo giọng ngay từ P0) hơn họp online không?
   - (b) Có chấp nhận tải model khoảng 0,5–0,8 GB không, hay ưu tiên model nhỏ / STT đám mây làm mặc định?
   - (c) Có cần lưu lịch sử transcript ngay từ đầu không?
