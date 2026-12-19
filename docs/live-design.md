# Thiết kế tính năng "Live": dịch cuộc họp trực tiếp

> Trạng thái: bản nháp thiết kế (v2) · 2026-12-19 · chưa có code.

## 0. Quyết định đã chốt

| # | Quyết định | Hệ quả |
|---|---|---|
| D1 | **Dùng cloud trước.** STT trên máy (whisper.cpp) và speaker embedding trên máy để sau. | Không có model native và không phải tải model, nên rủi ro build trên Windows ARM64 / Linux arm64 biến mất. Âm thanh được gửi lên dịch vụ STT. |
| D2 | **Ưu tiên hệ Claude.** | Claude lo mọi việc trên văn bản: dịch, gợi ý tên người nói, sửa nhãn người nói, gộp người trùng, tóm tắt biên bản. Claude API hiện **không nhận audio** (Media chỉ có Vision và PDF, đã kiểm tra trên docs ngày 2026-12-19), nên STT phải dùng một dịch vụ khác, giữ ở mức tối thiểu và thay được. |
| D3 | **Phải hỗ trợ họp nhóm**, không chỉ 1-1. | Micro ≠ "Tôi". Mỗi phía (phòng này / online) có thể có nhiều người, nên diarization phải chạy trên **cả hai kênh**. Danh tính người nói phải ổn định suốt buổi họp dài. |

## 1. Mục tiêu và các kịch bản

Mục tiêu:
1. Dịch live cuộc họp online và offline.
2. Phát hiện người nói để tự xếp hội thoại: mỗi lượt nói gắn tên người nói; đổi tên, gộp, tách được.

| Kịch bản | Nguồn âm thanh | Ai ở đâu |
|---|---|---|
| 1-1 online | Mic + âm thanh hệ thống | Phòng này: 1 người · Online: 1 người |
| **Nhóm online, mỗi người một máy** | Mic + hệ thống | Phòng này: 1 · Online: N |
| **Nhóm lai** (một phòng họp nối với người ở xa) | Mic phòng + hệ thống | Phòng này: N · Online: M |
| **Nhóm trực tiếp** | Chỉ mic | Phòng này: N |
| Webinar / video | Chỉ hệ thống | Online: N |

Ngoài phạm vi (để sau):
- STT và diarization trên máy, chế độ không cần mạng;
- bot tham gia cuộc họp;
- dịch ra giọng nói;
- lấy danh sách người dự từ UI của Zoom/Meet/Teams.

## 2. Trải nghiệm người dùng

| Hành động | Cách làm |
|---|---|
| Bắt đầu / dừng | **⌥L / Alt+L**, mục trên tray, hoặc `qtranslate --live` (Wayland) |
| Chọn kịch bản | Thanh trên cùng: **Họp online** · **Họp trực tiếp** · **Chỉ nghe máy** |
| Khai báo người dự (tuỳ chọn) | Ô "Người tham dự": `Minh, Lan, John (Acme), tôi là Phương`. Claude dùng danh sách này để gợi ý tên. |
| Đổi tên người nói | Bấm chip "Người 3" → chọn từ danh sách người dự, hoặc gõ tên |
| Nhận gợi ý | Chip "Người 3 · có phải **Minh**?" → ✓ / ✕ |
| Gộp / tách | Menu ⋯ của bong bóng: "Đây là Minh" / "Người khác" / "Đây là tôi" |
| Phụ đề nổi | Overlay 2 dòng, có tên người nói |
| Kết thúc | "Tóm tắt cuộc họp" (Claude): quyết định, việc cần làm, ai phụ trách. Xuất MD / SRT / JSON. |

**Bố cục kiểu chat nhóm**, không phải kiểu 2 cột trái/phải như chat 1-1. Lý do: kiểu 2 cột vỡ khi có nhiều người.

```
┌──────────────────────────────────────────────────────────────┐
│ ● 32:10  Họp online ▾   Tự động → Tiếng Việt ▾   ⏸  ■  ⋯     │
│ 👥 Minh · Lan · John · Người 4 (?)                 Tóm tắt  │
├──────────────────────────────────────────────────────────────┤
│ (M) Minh  🏠 · 31:58                                         │
│     Mình chốt deadline thứ Ba nhé.                           │
│     Let's lock the deadline on Tuesday.          ← dịch      │
│ (J) John  🌐 · 32:02                                         │
│     Tuesday is tight for us, could we do Thursday?           │
│     Thứ Ba hơi gấp với bên tôi, thứ Năm được không? │
│ (?) Người 4  🌐 · 32:06   [có phải Sarah? ✓ ✕]                │
│     I can help with QA if that…  ▍         ← đang nói        │
│                                           [ ↓ Mới nhất ]     │
└──────────────────────────────────────────────────────────────┘
```

- Mỗi người có một màu và chữ cái đầu. Tag 🏠/🌐 cho biết người đó ở phía nào. "Tôi" được tô đậm nếu người dùng đã đánh dấu.
- Thanh 👥 liệt kê người đang có trong cuộc họp và tổng thời gian nói của từng người. Bấm vào một người để lọc các lượt của họ.
- Hai lượt liền nhau của cùng một người, cách nhau dưới 2 s, hiện chung một khối. Câu đang nói hiện bằng chữ nghiêng (partial), rồi chốt lại và được dịch.
- Có tuỳ chọn hiện nguồn trước bản dịch hay ngược lại, và ẩn câu gốc khi câu gốc đã cùng ngôn ngữ với bản dịch.

**Quyền riêng tư:**
- Chấm đỏ ● và icon tray đổi sang trạng thái đang ghi.
- Mặc định không lưu audio.
- Dòng ghi chú: "Âm thanh gửi tới ‹STT host›, văn bản gửi tới Claude".
- Lần đầu chạy, app nhắc xin phép những người tham dự.

## 3. Kiến trúc

```
                ┌──────────── src-tauri/features/live ────────────┐
 Mic (phòng) ──►│ capture: cpal              ┐                     │
 Hệ thống ─────►│ capture: SCK / WASAPI      ├─► PCM 16 kHz mono   │
                │          loopback          ┘   theo Side         │
                └───────────────┬─────────────────────────────────┘
                                ▼  một luồng STT streaming cho mỗi Side
 ┌───────────────────── qtranslate-core::live (thuần, có test) ─────────────────────┐
 │  trait SttProvider ──► SttEvent{Partial, Final(words+speaker), UtteranceEnd}      │
 │           │                                                                       │
 │           ▼                                                                       │
 │  SpeakerRegistry  (Side, stream_epoch, provider_speaker) → SpeakerId ổn định      │
 │           │                                                                       │
 │           ▼                                                                       │
 │  Transcript (lượt nói, gộp khối, chống tiếng vọng) ──► Translator (Claude) ──┐    │
 │           │                                                                  │    │
 │           └──► SpeakerAdvisor (Claude, định kỳ): tên, gộp, sửa nhãn ─────────┤    │
 │                                                       Summarizer (Claude) ───┘    │
 └───────────────────────────────────────────────────────────────────┬──────────────┘
                                                                     ▼
                 live://status · live://speakers · live://utterance · live://suggestion
                                                                     ▼
                                cửa sổ `live`  +  overlay `live-subtitles`
```

Sơ đồ đi theo ba tầng của repo:

| Tầng | Nội dung |
|---|---|
| `crates/qtranslate-core/src/live/` | Không phụ thuộc Tauri. Gồm `stt/` (trait, Deepgram qua WebSocket, OpenAI-compatible dạng batch), `speakers.rs`, `transcript.rs`, `echo.rs`, `advisor.rs`, `summary.rs`, `pipeline.rs`, `vad.rs` (VAD năng lượng thuần Rust, chỉ dùng cho STT batch). |
| `src-tauri/src/features/live/` | `LiveFeature: Feature`, `capture/{macos,windows,linux}.rs`, state, cửa sổ, lệnh `live_*`, sự kiện `live://…`. |
| Không có crate native mới | Theo D1. Sau này nếu thêm STT trên máy thì mới tạo `crates/qtranslate-speech`. |

### 3.1 Thu âm: kênh = **phía**, không phải người

`Side::Room` là micro, gồm mọi người trong phòng. `Side::Remote` là âm thanh hệ thống, gồm mọi người ở xa. Theo D3, kênh chỉ cho biết **phía**, còn việc tách từng người là việc của diarization (§3.3).

| OS | Micro | Âm thanh hệ thống |
|---|---|---|
| macOS | `cpal` | ScreenCaptureKit `capturesAudio` (macOS 13+, dùng chung quyền Screen Recording với screenshot). Sau này: Core Audio process tap (14.2+) để chỉ nghe đúng ứng dụng họp. |
| Windows | `cpal` | WASAPI loopback (cpal hỗ trợ) |
| Linux | `cpal` | Monitor source của PipeWire/Pulse. P2: tạm ẩn chế độ này bằng `capture::system_supported() == false`. |

- Mỗi phía có một luồng thu. App resample về 16 kHz mono, gửi PCM 16-bit theo khung khoảng 100 ms qua `tokio::mpsc`.
- Họp nhóm trong phòng: app khuyên dùng micro hội nghị đa hướng. Micro laptop đặt xa thì diarization kém đi.

### 3.2 STT cloud

```rust
pub trait SttProvider: Send + Sync {
    fn name(&self) -> String;
    /// Mở một phiên nhận dạng cho một phía. Trả về sink nhận PCM và stream sự kiện.
    fn open(&self, config: SttSessionConfig) -> BoxFuture<'_, Result<(AudioSink, SttEventStream), SttError>>;
}
pub struct SttSessionConfig { pub side: Side, pub language: SttLanguage /* Auto | Fixed(id) */, pub diarize: bool,
                              pub keyterms: Vec<String> /* tên người dự, thuật ngữ */ }
pub enum SttEvent {
    Partial { text: String },
    Final { words: Vec<Word> },       // Word { text, start_ms, end_ms, speaker: Option<u32>, confidence }
    UtteranceEnd,
    Reconnected { epoch: u32 },       // id người nói của provider đã bị đặt lại (xem §3.3)
}
```

| Provider | Vai trò | Lý do |
|---|---|---|
| **Deepgram, streaming qua WebSocket** | **Mặc định đề xuất** | Một kết nối có đủ ba thứ cần cho họp nhóm: partial (interim results), endpointing, và **diarization khi streaming** (mỗi từ có `speaker`). Có tiếng Việt và tiếng Anh. Đã xem trên docs ngày 2026-12-19, nhưng cần spike để xác nhận chất lượng tiếng Việt và diarization tiếng Việt. |
| OpenAI-compatible `POST {base}/audio/transcriptions` | Dự phòng, khi người dùng đã có key OpenAI hoặc server tương thích | Dạng batch theo từng đoạn, cần VAD cục bộ (`vad.rs`). **Mỗi request không biết người nói của các request trước**, nên trong mỗi phía chỉ có một "người" ⇒ không đủ cho họp nhóm. Chỉ hợp với 1-1 online. UI ghi rõ điều này. |
| Provider streaming khác | Sau này | Thêm bằng cùng trait. |

- **Mỗi phía một phiên.** Mỗi phía một WebSocket, nên đặt được **ngôn ngữ riêng cho từng phía** (ví dụ phòng nói tiếng Việt, đối tác online nói tiếng Anh). Đây là cách chắc chắn nhất cho cuộc họp song ngữ. Chế độ tự nhận ngôn ngữ / code-switching chỉ dùng nếu spike cho thấy dùng được với tiếng Việt.
- **Keyterms**: tên người dự và thuật ngữ trong "Ghi chú cuộc họp" được gửi cho STT để nhận đúng tên riêng.
- **Bền bỉ**:
  - gửi keep-alive khi im lặng;
  - tự kết nối lại với backoff;
  - giữ khoảng 5 s audio trong ring buffer để gửi lại khi kết nối lại;
  - phát `Reconnected { epoch }`.
- **Proxy**: `reqwest` đã dùng system proxy, còn WebSocket (`tokio-tungstenite` + rustls) cần tự đọc cấu hình proxy (HTTP CONNECT). Phải xử lý ngay từ đầu, vì nhiều mạng công ty bắt buộc dùng proxy.
- Khoá API lưu trong keychain ở tài khoản `deepgram-api-key` (hoặc `stt-openai-api-key`), theo cách `secrets` đang làm.

### 3.3 Phát hiện người nói cho họp nhóm

Có bốn lớp. Lớp sau sửa lớp trước. Lớp người dùng luôn thắng.

**Lớp 1, phía (kênh).** `Room` hoặc `Remote`. Lớp này luôn đúng và miễn phí. Ở kịch bản "1-1 online", lớp này đã đủ.

**Lớp 2, diarization của provider trong từng phía.** Provider trả về `speaker: 0, 1, 2…` cho mỗi từ. Trong core:
- `SpeakerRegistry` ánh xạ `(side, epoch, provider_speaker)` sang `SpeakerId` ổn định của app, đặt nhãn "Người 1, 2, 3…" theo thứ tự xuất hiện.
- Một `Final` chứa từ của nhiều người được **tách thành nhiều lượt nói** tại điểm đổi `speaker`.
- Lượt quá ngắn (dưới 3 từ) mà người nói khác hai lượt kẹp hai bên được đánh dấu `confidence: Low`, vì diarization hay nhầm ở đoạn ngắn.
- **Kết nối lại**: provider đánh số lại người nói từ đầu, vì đây là một phiên mới. Người xuất hiện sau `epoch` mới sẽ là người *chưa xác nhận*, viền đứt. Nếu chỉ có một người mới và lượt cuối trước khi ngắt là của một người cụ thể, app gán tạm cho người đó. Còn lại để lớp 3 đề xuất gộp.

**Lớp 3, Claude làm `SpeakerAdvisor`** (văn bản, chạy định kỳ khoảng 30 s một lần hoặc sau 8 lượt mới, Haiku 5.5, structured output):
- Đầu vào: danh sách người dự (nếu có), các lượt nói gần đây kèm `SpeakerId`, phía, mốc thời gian, và các nhãn người dùng đã khoá.
- Đầu ra JSON, mỗi đề xuất có `confidence` và `reason` ngắn:
  - `name_suggestions`: `[{speaker, name, evidence}]`, suy ra từ cách mọi người gọi nhau ("Minh nói tiếp đi" → người nói *lượt sau* là Minh), lời tự giới thiệu, và danh sách người dự.
  - `merge_suggestions`: `[{a, b}]`, hai nhãn có khả năng là một người (sau khi kết nối lại, hoặc do diarization tách nhầm).
  - `relabel_suggestions`: `[{utterance, speaker}]`, các lỗi rõ ràng ở ranh giới lượt nói (một câu hỏi và câu trả lời của nó bị gán cùng người).
- **Không tự áp dụng.** Mọi đề xuất hiện thành chip ✓/✕ (`live://suggestion`), vì gán nhầm tên một người trong biên bản là lỗi nghiêm trọng. Có thể bật "Tự áp dụng gợi ý tên khi độ tin cậy cao". Đề xuất bị ✕ thì không đề xuất lại.
- Chi phí nhỏ: mỗi lần là một request ngắn tới Haiku 5.5, và phần đầu (system prompt + người dự) được cache.

**Lớp 4, người dùng.** Đổi tên, gộp, tách, "Đây là tôi". Các lượt đã sửa bị **khoá**: lớp 2 và lớp 3 không đổi lại.
- Gộp hai người ⇒ mọi `(side, epoch, provider_speaker)` của cả hai cùng trỏ về một `SpeakerId`.
- Tách ⇒ tạo `SpeakerId` mới cho lượt đó và các lượt sau có cùng `provider_speaker` (có hỏi xác nhận).

**Tiếng vọng** (nhóm lai, phòng dùng loa ngoài): giọng người ở xa phát ra loa rồi lọt vào mic phòng, tạo ra **người "ma"** ở phía phòng. Hai cách xử lý, dùng cả hai:
1. Gating theo năng lượng: khi phía `Remote` đang có tiếng, lời của `Room` phải to hơn hẳn mới được nhận.
2. **Khử trùng bằng văn bản** (`echo.rs`): lượt của `Room` có văn bản giống trên 80% với một lượt của `Remote` trong vòng ±1,5 s thì bị bỏ. Cách này chạy được vì có transcript của cả hai phía.

**Giới hạn đã biết**:
- Hai người nói chồng lên nhau thì chỉ được gán cho một người.
- Hơn khoảng 6–8 người cùng phía thì diarization giảm chất lượng.
- Phòng vang hoặc micro ở xa cũng làm diarization kém đi.

Các giới hạn này được ghi trong tài liệu, và cách sửa nhanh là lớp 4.

### 3.4 Dịch bằng Claude

- Mỗi lượt nói đã chốt là một `TranslateJob { style: PromptStyle::Live, … }` qua `translate()` có sẵn. Mặc định dùng `claude-haiku-5-5`, effort `low` như `ClaudeProvider` đang làm. Provider OpenAI-compatible vẫn dùng được.
- **Ngữ cảnh append-only + prompt caching**:
  - Một cuộc họp là một chuỗi hội thoại chỉ nối thêm: system prompt (gồm ghi chú cuộc họp và người dự), rồi các cặp (lượt nói có tên người nói, bản dịch).
  - Đặt `cache_control` ở cuối để phần đầu được cache. Haiku 5.5 cache từ 512 token trở lên. Request sau chỉ trả phí đọc cache cho lịch sử, và token đầu tiên về nhanh hơn.
  - Khi chuỗi vượt khoảng 20k token, mở **cửa sổ mới**: system prompt + bản tóm tắt ngắn do Claude viết + 6 lượt gần nhất.
  - Cách này *thay cho* kiểu "6 lượt gần nhất" của bản v1. Cửa sổ trượt làm phần đầu thay đổi liên tục nên không cache được.
  - Cần thêm hỗ trợ `cache_control` cho `ChatRequest` / `ClaudeProvider` (`cache: bool`), có test hình dạng request.
- **Tên người nói trong ngữ cảnh.** Mỗi lượt được gửi dạng `<speaker>Minh</speaker><text>…</text>`. Điều này quan trọng với họp nhóm: Claude chọn đúng đại từ và xưng hô (anh/chị/em…), và hiểu "anh ấy" đang chỉ ai.
- **Song song nhưng giữ thứ tự.** `JoinSet` với tối đa 3 request cùng lúc. Họp nhóm có nhiều lượt rất ngắn ("ừ", "OK", "đúng rồi"): lượt dưới 3 từ thì không dịch nếu là từ đệm, hoặc gộp vào lượt kế tiếp của cùng người, để đỡ request.
- Đích là `TranslationTarget::Auto` theo từng lượt, nên cuộc họp nhiều ngôn ngữ vẫn tự hoạt động. Người dùng chọn được ngôn ngữ đích cố định trên thanh trên cùng.
- `TranslateEvent::Restart` giữ nguyên ngữ nghĩa.

### 3.5 Tóm tắt cuộc họp (Claude)

- Nút "Tóm tắt" dùng được lúc đang họp (tóm tắt đến thời điểm đó) hoặc khi kết thúc.
- Kết quả: bối cảnh, các ý chính, **quyết định**, **việc cần làm (ai · việc · hạn)**, câu hỏi còn mở. Viết bằng ngôn ngữ chính của người dùng, gắn tên người nói đã xác nhận.
- Model đặt riêng (`live.summary_model`), mặc định `claude-opus-5-5` vì mỗi buổi họp chỉ chạy một lần và cần chất lượng; đổi được sang Sonnet / Haiku.
- Kết quả được stream vào cửa sổ.
- Transcript dài được chia khúc, mỗi khúc tóm tắt riêng rồi tóm tắt các bản tóm tắt. Không cắt bớt transcript một cách âm thầm.

### 3.6 Mô hình dữ liệu và hợp đồng frontend ↔ Rust

```rust
// features/live/mod.rs, serde rename_all = "camelCase"; ipc.ts phải mirror bằng tay
pub enum Side { Room, Remote }
pub struct SpeakerView {
    id: u32, label: String,              // "Người 3" hoặc tên đã đặt
    name: Option<String>, me: bool, side: Side, color: u8,
    confirmed: bool,                     // false: mới sau kết nối lại / độ tin cậy thấp
    talk_ms: u64,
}
pub struct UtteranceView {
    id: u64, revision: u32, speaker_id: u32, speaker_locked: bool, confidence: Confidence,
    side: Side, start_ms: u64, end_ms: u64,
    text: String, partial: bool, source_language: Option<String>,
    translation: Option<String>, translating: bool, error: Option<String>,
}
pub enum Suggestion { Name { id: u64, speaker: u32, name: String, evidence: String },
                      Merge { id: u64, a: u32, b: u32, reason: String },
                      Relabel { id: u64, utterance: u64, speaker: u32 } }
pub struct LiveStatusView { session_id: u64, status: LiveStatus, scenario: Scenario, elapsed_ms: u64,
                            stt_name: String, provider_name: String, target_label: String,
                            sides: Vec<SideStatus> /* đã kết nối / đang kết nối lại / lỗi */,
                            error: Option<String>, needs_permission: Option<Permission>, needs_settings: bool }
```

**Ngoại lệ có chủ đích** so với selection và screenshot (hai tính năng đó gửi toàn bộ view sau mỗi cập nhật): cuộc họp có hàng nghìn lượt nói, nên Live gửi **trọn từng đối tượng đã đổi**:
- `live://status`;
- `live://speakers` (cả danh sách, vì danh sách nhỏ);
- `live://utterance` (upsert theo `id`, bỏ bản có `revision` cũ);
- `live://suggestion`;
- `live://summary` (văn bản tóm tắt đầy đủ đến thời điểm đó);
- `live://reset`.

Cửa sổ gọi `live_state()` rồi lắng nghe sự kiện. Backend giữ toàn bộ state. Gộp người nói thì phát lại `speakers` và các `utterance` bị đổi.

**Lệnh**: `live_state`, `live_start(scenario)`, `live_stop`, `live_pause`, `live_resume`, `live_set_target`, `live_set_notes`, `live_set_attendees`, `live_rename_speaker`, `live_mark_me`, `live_merge_speakers(a, b)`, `live_assign_speaker(utterance, speaker | new)`, `live_resolve_suggestion(id, accept)`, `live_summarize`, `live_export(format)`, `live_toggle_subtitles`, `live_open_permission_settings`.

### 3.7 Vòng đời, độ trễ, chi phí

- Cả phiên là **một job** `Jobs::spawn("live", …)`. Bên trong có các task con: thu âm, mỗi phía một phiên STT, dịch, advisor. `live_stop` gọi `Jobs::cancel("live")` và mọi task con dừng theo. Job `"selection"` vẫn chạy độc lập trong lúc họp.
- **Độ trễ mục tiêu** (từ lúc người nói ngừng đến lúc có token dịch đầu tiên) khoảng 1–2 s: endpointing của STT khoảng 0,3–0,8 s, cộng thời gian ra token đầu của Haiku 5.5 (cache giúp giảm). Partial hiện dưới 1 s trong lúc đang nói. Đây là ước lượng, cần đo trong spike.
- **Chi phí** có hai phần: STT tính theo phút audio, nhân với số phía, và Claude tính theo token.
  - Số phía: "Họp online" dùng 2 phiên. Phía `Room` chỉ gửi khi VAD năng lượng thấy có tiếng; im lặng chỉ có keep-alive.
  - Claude: nhờ cache, mỗi lượt chủ yếu tốn token của chính lượt đó.
  - Spike cần đo chi phí thực của một giờ họp nhóm. App hiện ước tính chi phí trong Settings. Con số ước tính ở §3.10.

### 3.8 Settings (`FeatureSettings.live`, `#[serde(default)]`)

```rust
pub struct LiveSettings {
    pub hotkey: String,                     // "Alt+KeyL"
    pub scenario: Scenario,                 // Online | InPerson | ListenOnly
    pub mic_device: Option<String>,
    pub stt: SttSettings,                   // Deepgram { model } | OpenAICompatible { base_url, model }
    pub room_language: SttLanguageSetting,  // Auto | "vi" | "en" | …
    pub remote_language: SttLanguageSetting,
    pub diarization: bool,                  // true
    pub speaker_suggestions: SuggestMode,   // Ask (mặc định) | AutoHighConfidence | Off
    pub summary_model: String,              // "claude-opus-5-5"
    pub show_original: bool,
    pub subtitles: SubtitleSettings,
    pub save_transcripts: bool,             // false
}
```

Tab **Live** trong Settings gồm:
- thiết bị mic, có thanh đo mức âm;
- STT: provider, key, model, nút "Kiểm tra kết nối";
- ngôn ngữ từng phía;
- diarization và gợi ý tên;
- model tóm tắt;
- phụ đề;
- phím tắt (dùng lại `HotkeyRecorder`).

Provider dịch dùng chung tab **Provider** hiện có (mặc định Claude).

### 3.9 Quyền hệ thống, đóng gói, riêng tư

- **macOS**: `src-tauri/Info.plist` với `NSMicrophoneUsageDescription`, entitlement `com.apple.security.device.audio-input`. Âm thanh hệ thống cần Screen Recording.
- **Windows**: quyền micro. **Linux**: `libasound2` (CI cài `libasound2-dev`).
- **Không còn model native** (D1): build trên cả 5 target như hiện nay. Dependency mới chỉ có `cpal`, `tokio-tungstenite` (rustls) và resampler thuần Rust.
- **Riêng tư**:
  - audio được gửi tới provider STT; văn bản (transcript, tên người dự) được gửi tới Claude;
  - không lưu audio; transcript chỉ được lưu khi người dùng bật;
  - export chỉ diễn ra khi người dùng bấm.
  
  README cần một mục giải thích rõ luồng dữ liệu.

### 3.10 Chi phí ước tính

Giá lấy ngày 2026-12-19 từ deepgram.com/pricing và developers.openai.com/api/docs/pricing; giá Claude lấy từ docs Claude.

**Giá Deepgram streaming (pay-as-you-go):**
- Giá tính theo giây audio thực gửi lên. **Mỗi phía là một luồng, nên tính tiền riêng.**
- Giá Nova-3 đang là *giá khuyến mãi*. Trang không ghi ngày hết hạn, nên bảng dưới có thêm cột giá gốc.

| Hạng mục | $/phút (KM) | $/phút (gốc) |
|---|---|---|
| Nova-3 một ngôn ngữ | 0.0048 | 0.0077 |
| Nova-3 đa ngôn ngữ | 0.0058 | 0.0092 |
| + Diarization (streaming tính thêm) | 0.0020 | |
| + Keyterm (tên người dự, thuật ngữ) | 0.0013 | |

Như vậy **một phía có diarization tốn khoảng $0.41/giờ**: $0.0068/phút theo giá khuyến mãi, $0.0097/phút theo giá gốc, tức khoảng $0.58/giờ. Thêm keyterm thì khoảng $0.49/giờ.

**STT cho một buổi họp 1 giờ:**

| Kịch bản | Cách tính | Giá KM | Giá gốc |
|---|---|---|---|
| Họp nhóm online / lai | Phía online gửi cả giờ; phía phòng chỉ gửi khi có tiếng (giả định khoảng 30% thời gian); cả hai phía có diarization | ≈ $0.53 | ≈ $0.76 |
| Như trên, mic gửi liên tục, có keyterm | 2 × (0.0048 + 0.002 + 0.0013) × 60 | ≈ $0.97 | ≈ $1.32 |
| Họp nhóm trực tiếp (chỉ mic) | 1 phía, có diarization | ≈ $0.41 | ≈ $0.58 |
| 1-1 online | Không cần diarization: mỗi phía chỉ có 1 người | ≈ $0.37 | ≈ $0.60 |

**Phần Claude cho một buổi họp 1 giờ** (≈ $0.15–0.30):

Giả định: khoảng 9.000 từ, khoảng 400 lượt nói; Haiku 5.5 giá $0.10 / $0.50 mỗi MTok, đọc cache $0.01, ghi cache $0.125.

| Phần | Ước tính |
|---|---|
| Dịch | Mỗi lượt đọc khoảng 10k token lịch sử từ cache, ghi khoảng 100 token mới, sinh khoảng 40 token, tức khoảng $0.00013 mỗi lượt. Cả giờ khoảng **$0.05**. |
| SpeakerAdvisor | Khoảng 120 lần mỗi giờ, phần lớn đọc từ cache: khoảng **$0.01–0.03** |
| Tóm tắt bằng Opus 5.5 ($4 / $20) | Khoảng 15k token transcript vào, vài nghìn token ra (cả thinking): khoảng **$0.10–0.20** |

Tiếng Việt có thể tốn nhiều token hơn tiếng Anh, nên các con số này cần đo lại trong spike.

**Tổng: khoảng $0.7–1.2 cho một giờ họp nhóm online.** Gói $200 credit miễn phí của Deepgram dùng được khoảng 375 giờ họp hai phía theo giá khuyến mãi.

**So sánh: OpenAI dạng batch** (mỗi đoạn một request, chỉ trả tiền phần có tiếng nhờ VAD cục bộ):

| Model | Giá | Ghi chú |
|---|---|---|
| `gpt-4o-mini-transcribe` | $0.003/phút (≈ $0.18/giờ mỗi phía) | |
| `gpt-4o-transcribe` | $0.006/phút | |
| `gpt-4o-transcribe-diarize` | $0.006/phút | Có diarization, nhưng **số người nói không giữ được giữa các request**, nên vẫn không giải quyết họp nhóm khi gửi theo từng đoạn ngắn |
| Realtime (`gpt-live-transcribe`) | $0.017/phút | Đắt gấp khoảng 2,5 lần Deepgram mà không có diarization |

**Cách giảm chi phí** (đã có trong thiết kế):
- phía phòng chỉ gửi audio khi VAD thấy tiếng nói (cần xác nhận trong spike rằng ngắt quãng không làm diarization kém đi);
- kịch bản 1-1 tắt diarization;
- chỉ bật keyterm khi có danh sách người dự hoặc thuật ngữ;
- cố định ngôn ngữ từng phía để dùng giá một ngôn ngữ;
- dùng nhiều thì chuyển sang gói Growth của Deepgram (rẻ hơn khoảng 12–20%).

## 4. Thay đổi trong repo

| Ở đâu | Việc |
|---|---|
| `crates/qtranslate-core/src/live/` | `stt/{mod,deepgram,openai}.rs`, `vad.rs`, `speakers.rs`, `transcript.rs`, `echo.rs`, `advisor.rs`, `summary.rs`, `pipeline.rs` |
| `crates/qtranslate-core/src/llm/` | `ChatRequest.cache` → `cache_control` trong `claude.rs`; structured output (`output_config.format`) cho advisor |
| `crates/qtranslate-core/src/translate/prompt.rs` | Prompt `Live` có tên người nói, người dự, ghi chú cuộc họp; thêm prompt cho advisor và tóm tắt |
| `src-tauri/src/features/live/` | `mod.rs`, `capture/{mod,macos,windows,linux}.rs`, `window.rs`, `commands.rs` |
| Shell | `features::all()`, `FeatureSettings.live`, lệnh trong `lib.rs`, tài khoản keychain mới |
| Frontend | `live.html`, `subtitles.html` (`rollupOptions.input`), `src/windows/live/`, `src/windows/subtitles/`, `src/features/live/settings.tsx` + `registry.ts`, `src/lib/ipc.ts` |
| `capabilities/default.json` | cửa sổ `live`, `live-subtitles` |
| CLI | `--live`, `--live-file <wav> [--remote <wav>]` (chạy cả pipeline trên file ghi âm, mỗi phía một file), `--preview-live` (UI với dữ liệu mẫu nhiều người nói) |
| Docs | README (mục Live, quyền, luồng dữ liệu), AGENTS.md (feature thứ ba) |

## 5. Kiểm thử

- **Core** (không cần mạng):
  - `SpeakerRegistry`: ánh xạ, tách `Final` nhiều người, kết nối lại với epoch mới, gộp/tách, nhãn đã khoá không bị đổi.
  - `echo.rs`: khử trùng giữa hai phía.
  - Gộp khối lượt nói; bỏ qua từ đệm.
  - Cửa sổ ngữ cảnh append-only và việc mở cửa sổ mới.
  - Parse JSON của advisor, và bỏ qua đề xuất không hợp lệ (speaker không tồn tại).
  - `pipeline` đầu cuối với `FakeStt` (kịch bản 3 người, có kết nối lại) và `FakeProvider`.
- **Deepgram**: test với một server WebSocket cục bộ (`tokio-tungstenite`) phát lại các JSON mẫu (interim, final có speaker, utterance end, đóng kết nối). **OpenAI-compatible**: `wiremock` (multipart, 401, 429).
- **Claude**: hình dạng request (có `cache_control`, có `output_config.format` cho advisor), theo kiểu test hiện có trong `claude.rs`.
- **Thủ công / spike**: `--live-file` trên vài bản ghi tự thu, có giấy phép rõ ràng: 1-1 Việt–Anh, nhóm 4 người tiếng Việt, nhóm lai 3+2. Ghi lại DER thô, độ trễ và chi phí.
- CI giữ nguyên: `npm run build`, clippy `-D warnings`, `cargo test --workspace`.

## 6. Lộ trình

| Giai đoạn | Nội dung | Kết quả |
|---|---|---|
| **Spike** (vài ngày) | Deepgram streaming với tiếng Việt và Anh: độ chính xác, diarization trên bản ghi nhóm, độ trễ, chi phí, đi qua proxy. ScreenCaptureKit audio, WASAPI loopback. | Chốt provider STT và cấu hình mặc định |
| **P0** | Thu 2 phía (macOS, Windows). Deepgram streaming. Lớp 1 + 2 + 4 (phía, diarization của provider, sửa tay). Dịch bằng Claude có cache và tên người nói. Cửa sổ chat nhóm. Phím tắt, tray, `--live-file`. | Dịch live được cả họp nhóm online, lai và trực tiếp |
| **P1** | Lớp 3 (Claude gợi ý tên, gộp, sửa nhãn), người dự và ghi chú, chống tiếng vọng, tóm tắt cuộc họp, overlay phụ đề, export | Biên bản dùng được ngay sau buổi họp |
| **P2** | Linux, process tap theo ứng dụng, lưu lịch sử, OpenAI-compatible batch, STT và embedding trên máy (chế độ không cần mạng) | Hoàn thiện |

## 7. Rủi ro và câu hỏi mở

1. **Chất lượng tiếng Việt và diarization tiếng Việt** của provider STT. Đây là rủi ro số 1, phải spike trước khi viết code UI.
2. **Danh tính người nói khi kết nối lại** (provider đánh số lại người nói). P0 dựa vào heuristic và sửa tay, P1 có Claude đề xuất gộp. Muốn chắc chắn hơn thì cần speaker embedding (P2, trên máy).
3. **Cuộc họp lai dùng loa ngoài**: có người "ma" do tiếng vọng; giảm được bằng khử trùng văn bản.
4. **Proxy công ty với WebSocket**.
5. **Chi phí STT** cho cuộc họp dài với 2 phía. Cần con số thực từ spike.
6. **Ghi âm và xin phép**: app chỉ nhắc người dùng; trách nhiệm xin phép thuộc về người dùng.
7. **Câu hỏi cho chủ dự án**:
   - (a) Đồng ý chọn **Deepgram** làm STT mặc định không? Hay có provider nào khác đang dùng, hoặc đã có key?
   - (b) Gợi ý tên của Claude: mặc định hỏi lại người dùng (an toàn) hay tự áp dụng khi chắc chắn?
   - (c) Có cần lưu lịch sử transcript ngay ở P0 không?
