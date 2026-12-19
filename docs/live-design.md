# Thiết kế tính năng "Live": dịch cuộc họp trực tiếp

> Trạng thái: bản nháp thiết kế (v3) · 2026-12-19 · chưa có code.
> v3: đổi STT mặc định sang Soniox, thêm khảo sát thị trường Việt Nam (§8).
> v4: cặp ngôn ngữ chính là **Nhật → Việt** (D4, §3.4a).
> v6: settings và endpoint **cô lập theo từng tính năng**; API key nằm trong registry dùng chung (§3.11).
> v5: **không vendor lock-in**, đích cuối là self-hosted (D5, §3.0, §9). STT nói chuyện qua giao thức mở; Soniox, Deepgram… chỉ là adapter.

## Nguyên tắc định hướng

> "Trước mắt dùng cloud để speedrun, nhưng thiết kế phải mở lối đi self-host, hoặc dựa trên standard đa nhà cung cấp, để làm chủ lõi công nghệ, không bị phụ thuộc quá nhiều vào một vendor cụ thể." (chủ dự án, 2026-12-19)

Hệ quả, áp dụng cho mọi quyết định bên dưới:
1. **Tốc độ trước.** P0 dùng dịch vụ cloud có sẵn và chưa tự host gì cả.
2. **Lõi thuộc về mình.** Pipeline, mô hình dữ liệu, tách người nói, prompt và bộ đánh giá nằm trong `qtranslate-core`. Không dùng SDK hay tính năng chỉ một vendor có.
3. **Chuẩn mở ở mọi biên**: OpenAI Realtime transcription, WebSocket kiểu Deepgram, OpenAI-compatible chat (kèm Claude Messages). Vendor nào cũng chỉ là một adapter, và đổi vendor là đổi cấu hình endpoint.
4. **Quyết định bằng số đo.** Chọn hay bỏ một vendor, hay chuyển sang tự host, đều dựa trên `--live-eval` chạy trên dữ liệu thật. Dữ liệu là **golden set** các cuộc họp thật, có nhãn, theo đặc tả ở [`live-golden-set.md`](live-golden-set.md).
5. **Lối thoát luôn mở.** Mỗi thành phần cloud phải có ít nhất một phương án tự host nói cùng giao thức (§9). Thành phần nào không có thì chỉ được làm tuỳ chọn, không được làm tuyến chính.

## 0. Quyết định đã chốt

| # | Quyết định | Hệ quả |
|---|---|---|
| D1 | **Dùng cloud trước.** STT trên máy (whisper.cpp) và speaker embedding trên máy để sau. | Không có model native và không phải tải model, nên rủi ro build trên Windows ARM64 / Linux arm64 biến mất. Âm thanh được gửi lên dịch vụ STT. |
| D2 | **Ưu tiên hệ Claude.** | Claude lo mọi việc trên văn bản: dịch, gợi ý tên người nói, sửa nhãn người nói, gộp người trùng, tóm tắt biên bản. Claude API hiện **không nhận audio** (Media chỉ có Vision và PDF, đã kiểm tra trên docs ngày 2026-12-19), nên STT phải dùng một dịch vụ khác, giữ ở mức tối thiểu và thay được. |
| D3 | **Phải hỗ trợ họp nhóm**, không chỉ 1-1. | Micro ≠ "Tôi". Mỗi phía (phòng này / online) có thể có nhiều người, nên diarization phải chạy trên **cả hai kênh**. Danh tính người nói phải ổn định suốt buổi họp dài. |
| D4 | **Cặp chính là Nhật → Việt.** Kịch bản điển hình: team Việt Nam họp với khách hàng hoặc đối tác Nhật, kiểu offshore hoặc BrSE. | Mặc định **dịch một chiều**: chỉ lời không phải tiếng Việt mới được dịch sang tiếng Việt; lời tiếng Việt hiện nguyên văn, không gọi LLM. STT dùng `language_hints = ["ja","vi"]`. Prompt, bộ lọc câu đệm, cách cắt câu và mẫu biên bản đều làm riêng cho tiếng Nhật (§3.4a). Các cặp khác (Anh, Hàn…) vẫn chạy được nhờ chế độ Auto. |
| D5 | **Không vendor lock-in. Đích cuối là toàn bộ model tự host.** Chất lượng tốt mà phải khoá vào một nhà cung cấp thì cũng không nhận. | Core chỉ biết các **giao thức mở**: OpenAI Realtime transcription, giao thức WebSocket kiểu Deepgram, OpenAI-compatible chat. Mỗi nhà cung cấp cloud là một adapter, đổi bằng cấu hình (base URL, key). Không dùng tính năng chỉ một vendor có. Diarization tách thành một bước riêng, không buộc vào STT. Có bộ đánh giá chạy trên mọi provider (§3.0). Lộ trình self-hosted ở §9. |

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
| `crates/qtranslate-core/src/live/` | Không phụ thuộc Tauri. Gồm `stt/` (trait; Soniox và Deepgram qua WebSocket; OpenAI-compatible dạng batch), `speakers.rs`, `transcript.rs`, `echo.rs`, `advisor.rs`, `summary.rs`, `pipeline.rs`, `vad.rs` (VAD năng lượng thuần Rust, chỉ dùng cho STT batch). |
| `src-tauri/src/features/live/` | `LiveFeature: Feature`, `capture/{macos,windows,linux}.rs`, state, cửa sổ, lệnh `live_*`, sự kiện `live://…`. |
| Không có crate native mới | Theo D1. Sau này nếu thêm STT trên máy thì mới tạo `crates/qtranslate-speech`. |

### 3.0 Nguyên tắc chống lock-in

1. **Giao thức trước, vendor sau.** Mỗi chức năng có một giao thức chuẩn mà cả cloud lẫn self-hosted đều nói được:

| Chức năng | Giao thức chuẩn trong core | Cloud hôm nay | Self-hosted sau này |
|---|---|---|---|
| STT streaming | **OpenAI Realtime transcription** (`/v1/realtime`, WebSocket) | OpenAI | vLLM (Voxtral Mini 4B Realtime, Qwen3-ASR), WhisperLiveKit, speaches, LocalAI |
| STT streaming kèm speaker | **WebSocket kiểu Deepgram** (`/v1/listen`) | Deepgram | WhisperLiveKit (có endpoint Deepgram-compatible, diarization bằng Sortformer); Deepgram self-hosted (bản enterprise, chạy container) |
| STT batch | OpenAI `/v1/audio/transcriptions` | OpenAI, Groq… | vLLM, WhisperLiveKit, speaches, whisper.cpp server |
| Dịch / advisor / tóm tắt | Messages API của Claude **và** OpenAI-compatible chat (đã có trong app) | Claude | vLLM / SGLang / Ollama / LM Studio với model mở |
| Diarization lại sau buổi họp | Bước batch riêng (§3.3, lớp 2b) | (provider batch) | pyannote, Sortformer |

   Adapter riêng cho vendor (ví dụ **Soniox**) chỉ là **tuỳ chọn thêm**. Vendor đó có thể rẻ hoặc tốt nhưng không phải tuyến chính, vì không có server self-hosted nào nói giao thức của họ, và mình không tìm thấy bản on-prem.

2. **Core không dùng tính năng chỉ một vendor có.** Nếu provider có thì dùng, không có thì core vẫn chạy:
   - Thiếu `language` của từng từ thì dùng `detect()` trên máy.
   - Thiếu `speaker` thì để bước Diarizer riêng lo.
   - Prompt caching của Claude là tuỳ chọn. Thiết kế ngữ cảnh append-only (§3.4) cũng có lợi với **prefix caching tự động của vLLM / SGLang**.
   - Structured output đi qua `ChatRequest.json_schema`: Claude map sang `output_config.format`, OpenAI-compatible map sang `response_format: json_schema`, mà vLLM cũng hỗ trợ. Kết quả luôn được parse "khoan dung" và validate lại.
   - `effort` chỉ gửi khi provider là Claude.
3. **Dữ liệu thuộc về người dùng.** Transcript, người nói, bản dịch và biên bản dùng định dạng JSON của qTranslate (có `version`), export được. Không phụ thuộc định dạng của vendor nào.
4. **Đổi provider là đổi cấu hình, quyết định bằng số đo.** `qtranslate --live-eval <bộ bản ghi> --stt <profile> --llm <profile>` chạy cả pipeline trên bộ bản ghi chuẩn (Nhật–Việt), rồi in ra:
   - CER theo từng ngôn ngữ, DER thô, độ trễ p50/p90 tới partial và tới bản dịch;
   - chi phí ước tính;
   - bản dịch, để người chấm (BrSE) đánh giá.
   
   Cùng một bộ chạy được với Soniox, Deepgram, vLLM, WhisperLiveKit hay Claude so với Qwen. Test tự động dùng server giả cho từng giao thức (conformance tests), nên một adapter mới phải qua cùng một bộ kiểm tra.
5. **Endpoint theo từng vai trò.** Mỗi vai trò của Live (STT, LLM dịch, LLM advisor, LLM tóm tắt) có một endpoint riêng: giao thức, base URL, model, tham chiếu tới một credential trong registry (tuỳ chọn, vì server nội bộ có thể không cần key) và cách đi qua proxy. Endpoint **thuộc về tính năng**, không dùng chung với tính năng khác (§3.11).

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
| **Adapter "Deepgram protocol"** (`/v1/listen`, base URL đổi được) | **Tuyến chính, có speaker** | Một adapter dùng được cho Deepgram cloud hôm nay, **WhisperLiveKit tự host** (Whisper / Qwen3-ASR / Voxtral cùng diarization Sortformer) và Deepgram self-hosted. Deepgram cloud có tiếng Việt và Nhật, diarization tính thêm (≈ $0.41/giờ mỗi phía). |
| **Adapter "OpenAI Realtime transcription"** (`/v1/realtime`) | **Tuyến chính, chưa có speaker** | Đây là giao thức mà nhiều server mở nói nhất: vLLM (Voxtral Realtime, Qwen3-ASR), WhisperLiveKit, speaches, LocalAI. Bản của vLLM chỉ là một tập con với tên sự kiện riêng (`transcription.delta` / `done`), nên adapter phải chịu được cả hai biến thể, và có test cho từng biến thể. Giao thức này không có `speaker`, nên khi dùng nó thì phải chạy Diarizer riêng (§3.3). |
| Adapter Soniox (`stt-rt-v6`) | **Tuỳ chọn**, nếu spike cho thấy tốt rõ rệt | Theo trang của Soniox (đọc 2026-12-19): $0.12/giờ đã gồm diarization, có tiếng Nhật và Việt, tối đa 15 người, phiên dài tối đa 300 phút. Giao thức độc quyền và chỉ có cloud, nên không làm tuyến chính. Core không dùng gì chỉ Soniox có. |
| OpenAI-compatible `POST {base}/audio/transcriptions` | Dự phòng / 1-1 | Dạng batch theo đoạn, cần VAD cục bộ (`vad.rs`). Không giữ được người nói giữa các request. Tự host được bằng vLLM, whisper.cpp server, speaches. |

- **Mỗi phía một phiên.** Mỗi phía một WebSocket, nên đặt được **gợi ý ngôn ngữ riêng cho từng phía** (ví dụ phòng `["vi","en"]`, đối tác `["ja"]`). Kiểu nói tiếng Việt chen thuật ngữ tiếng Anh rất phổ biến ở các công ty IT Việt Nam, nên mặc định dùng `language_hints = [primary, "en"]`. Spike phải xác nhận provider được chọn xử lý được kiểu nói lẫn này. Gợi ý ngôn ngữ gửi theo cách mà từng giao thức hỗ trợ (`language` / `language_hints` / `prompt`).
- **Không dùng tính năng dịch có sẵn của STT** (Soniox, WhisperLiveKit đều có). Bản dịch luôn đi qua LLM profile của người dùng, vì LLM có ngữ cảnh cuộc họp, tên người nói và bảng thuật ngữ. Như vậy đổi STT không làm đổi chất lượng dịch.
- **Keyterms**: tên người dự và thuật ngữ trong "Ghi chú cuộc họp" được gửi cho STT để nhận đúng tên riêng.
- **Bền bỉ**:
  - gửi keep-alive khi im lặng;
  - tự kết nối lại với backoff;
  - giữ khoảng 5 s audio trong ring buffer để gửi lại khi kết nối lại;
  - phát `Reconnected { epoch }`.
- **Proxy**: `reqwest` đã dùng system proxy, còn WebSocket (`tokio-tungstenite` + rustls) cần tự đọc cấu hình proxy (HTTP CONNECT). Phải xử lý ngay từ đầu, vì nhiều mạng công ty bắt buộc dùng proxy.
- Khoá API nằm trong **credential registry dùng chung** (§3.11); endpoint STT chỉ giữ `credential_id`. Soniox nhận key qua header `Authorization: Bearer` khi mở WebSocket. Không gửi key trong message cấu hình: cách đó bị bỏ từ 2027-01-15.

### 3.3 Phát hiện người nói cho họp nhóm

Có bốn lớp. Lớp sau sửa lớp trước. Lớp người dùng luôn thắng.

**Lớp 1, phía (kênh).** `Room` hoặc `Remote`. Lớp này luôn đúng và miễn phí. Ở kịch bản "1-1 online", lớp này đã đủ.

**Lớp 2, diarization của provider trong từng phía.** Provider trả về `speaker: 0, 1, 2…` cho mỗi từ. Trong core:
- `SpeakerRegistry` ánh xạ `(side, epoch, provider_speaker)` sang `SpeakerId` ổn định của app, đặt nhãn "Người 1, 2, 3…" theo thứ tự xuất hiện.
- Một `Final` chứa từ của nhiều người được **tách thành nhiều lượt nói** tại điểm đổi `speaker`.
- Lượt quá ngắn (dưới 3 từ) mà người nói khác hai lượt kẹp hai bên được đánh dấu `confidence: Low`, vì diarization hay nhầm ở đoạn ngắn.
- **Kết nối lại**: provider đánh số lại người nói từ đầu, vì đây là một phiên mới. Người xuất hiện sau `epoch` mới sẽ là người *chưa xác nhận*, viền đứt. Nếu chỉ có một người mới và lượt cuối trước khi ngắt là của một người cụ thể, app gán tạm cho người đó. Còn lại để lớp 3 đề xuất gộp.

**Lớp 2b, Diarizer riêng, không phụ thuộc STT** (P2). `trait Diarizer` nhận audio của từng phía và trả về các khoảng `(start, end, speaker)`. Pipeline ghép kết quả này với mốc thời gian từng từ của STT. Dùng khi STT không có speaker (OpenAI Realtime, vLLM), hoặc khi muốn diarization giống nhau bất kể đổi STT nào. Có hai cách chạy:
- **Online**: speaker embedding + clustering như bản v1 (sherpa-onnx, chạy trên máy hoặc trên server), hoặc Sortformer streaming.
- **Sau buổi họp**: chạy lại diarization dạng batch (pyannote / Sortformer, chính xác hơn streaming) trên audio ghi tạm, chỉ để làm biên bản. Chỉ chạy khi người dùng bật; audio tạm bị xoá ngay sau đó.

Lưu ý: Sortformer streaming mặc định tối đa 4 người (WhisperLiveKit nhận `--sortformer-max-speakers` từ 1 đến 4). Với khách Nhật 2–4 người ở một phía thì đủ, nhưng họp đông hơn thì cần cách khác.

**Lớp 3, LLM làm `SpeakerAdvisor`** (mặc định Claude) (văn bản, chạy định kỳ khoảng 30 s một lần hoặc sau 8 lượt mới, Haiku 5.5, structured output):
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
- **Chế độ dịch** (`live.translation`):
  - **Mặc định là `OneWay { target: primary }`**, ví dụ Nhật → Việt. Lượt nói mà STT báo là tiếng Việt (trường `language` trên token của Soniox; nếu không có thì dùng `detect()`) được hiện nguyên văn và không gửi request dịch. Họp Việt–Nhật thường có khoảng nửa số lượt là tiếng Việt, nên cách này giảm chi phí và giảm chữ thừa trên màn hình.
  - **`TwoWay`**: dịch cả lời tiếng Việt sang tiếng Nhật, cho BrSE hoặc phiên dịch muốn kiểm tra cách nói tiếng Nhật của mình.
  - **`Auto`**: hành vi hiện tại của `TranslationTarget::Auto`.
  - Người dùng đổi được chế độ trên thanh trên cùng.
- `TranslateEvent::Restart` giữ nguyên ngữ nghĩa.

### 3.4a Tối ưu cho tiếng Nhật → Việt

| Đặc điểm tiếng Nhật | Ảnh hưởng | Cách xử lý |
|---|---|---|
| **Động từ đứng cuối câu**, phủ định cũng ở cuối (〜ません, 〜ないです) | Dịch partial giữa câu dễ sai nghĩa hoàn toàn, chẳng hạn "làm được" thành "không làm được" | **Không dịch sớm** từ partial tiếng Nhật; chỉ dịch khi câu đã chốt. Lúc đang nói, vẫn hiện partial tiếng Nhật để người biết tiếng Nhật đọc theo. |
| **Lượt nói dài**: giải thích dài bằng kính ngữ, nhiều câu liền nhau | Nếu đợi hết lượt mới dịch thì độ trễ tới 10–20 s | **Cắt theo câu**: một câu tiếng Nhật đã chốt (có 。？, hoặc ngừng ≥ 400 ms sau đuôi câu như です / ます / ました / でしょうか…) được dịch ngay, rồi nối vào cùng bong bóng. Vì phần đầu được cache, mỗi câu thêm vào rất rẻ. |
| **Aizuchi** (câu đệm: はい / ええ / なるほど / そうですね / 確かに…) | Nhiều lượt rất ngắn, rối màn hình, tốn request. Câu đệm của người nghe chen vào giữa lời người nói còn làm diarization bị lẫn. | Lọc theo danh sách: không dịch, hiện mờ; tuỳ chọn ẩn hẳn. Lượt chỉ có aizuchi của người khác chen giữa lượt của một người thì không làm vỡ khối hội thoại của người đó. |
| **Kính ngữ** (敬語, 謙譲語) và hậu tố tên (〜さん / 〜様) | Dịch máy hay làm mất sắc thái lịch sự, hoặc dịch tên sai | Prompt: dịch kính ngữ sang tiếng Việt lịch sự tương ứng (ạ, dạ, quý công ty…). Mặc định **giữ "-san"** (Tanaka-san), vì team Việt–Nhật hay giữ hậu tố này; có tuỳ chọn đổi sang "anh / chị". 御社 / 弊社 dịch thành "quý công ty" / "công ty chúng tôi". |
| **Cách nói gián tiếp**: 検討します, ちょっと難しいですね, 前向きに… | Dịch sát chữ thì người Việt hiểu là "đồng ý xem xét", trong khi ý thật thường là từ chối khéo | Tuỳ chọn **"Gợi ý sắc thái"** (P1): Claude thêm một chú thích ngắn in nhỏ dưới bản dịch khi gặp cách nói này, ví dụ *"(cách nói giảm, thường mang nghĩa khó chấp nhận)"*. Chú thích tách khỏi bản dịch (`UtteranceView.note`) để không làm sai bản dịch. Có thể dùng như một điểm khác biệt so với đối thủ. |
| **Thuật ngữ IT / offshore**: 仕様書, 見積もり, 納期, 不具合, 改修, 検収, 工数, 結合テスト… | Dịch sai thuật ngữ thì biên bản vô dụng | **Bảng thuật ngữ** (glossary) Nhật–Việt có sẵn cho IT offshore, sửa được trong Settings, gửi vào system prompt (nên được cache) và vào context của Soniox. Người dùng thêm từ riêng của dự án vào "Ghi chú cuộc họp". |
| **Tên người Nhật** (kanji có nhiều cách đọc), tên công ty, tên sản phẩm | STT ra sai kanji, Claude không nhận ra đó là tên | Danh sách người dự ghi được cả cách đọc, ví dụ `田中 (Tanaka)`, `鈴木 (Suzuki)`, rồi gửi làm context cho STT và Claude. Bản dịch tiếng Việt viết tên bằng romaji (Tanaka-san). |
| **Nhiều người Nhật ở cùng một phía** (khách hàng họp từ phòng của họ) | Diarization phía `Remote` phải tách được 3–5 giọng qua codec của Zoom/Teams | Spike phải có bản ghi kiểu này; trường hợp xấu nhất vẫn có lớp 4 (sửa tay). |

**Chọn model dịch:** mặc định vẫn là Haiku 5.5. Spike cần chấm thử **Haiku 5.5 so với Sonnet 5.5** trên các câu Nhật → Việt có kính ngữ và cách nói gián tiếp; người chấm nên là người biết cả hai thứ tiếng (BrSE). Nếu Sonnet tốt hơn rõ rệt thì đặt Sonnet làm mặc định cho cặp ja→vi. Chi phí dịch khi đó khoảng $0.3–0.4/giờ thay vì $0.05/giờ (cache read $0.10/MTok, output $10/MTok).

### 3.5 Tóm tắt cuộc họp (Claude)

- Nút "Tóm tắt" dùng được lúc đang họp (tóm tắt đến thời điểm đó) hoặc khi kết thúc.
- Kết quả: bối cảnh, các ý chính, **quyết định**, **việc cần làm (ai · việc · hạn)**, câu hỏi còn mở. Viết bằng ngôn ngữ chính của người dùng, gắn tên người nói đã xác nhận.
- Model đặt riêng (`live.summary_model`), mặc định `claude-opus-5-5` vì mỗi buổi họp chỉ chạy một lần và cần chất lượng; đổi được sang Sonnet / Haiku.
- Kết quả được stream vào cửa sổ.
- Transcript dài được chia khúc, mỗi khúc tóm tắt riêng rồi tóm tắt các bản tóm tắt. Không cắt bớt transcript một cách âm thầm.
- **Hai mẫu biên bản:**
  - **"Biên bản họp" tiếng Việt** cho nội bộ;
  - **"議事録" tiếng Nhật** (日時・参加者・議題・決定事項・宿題 (担当・期限)・次回) để gửi lại cho khách sau buổi họp. Khách Nhật thường mong nhận biên bản theo dạng này, nên đây là tính năng có giá trị cao với team offshore.
  
  Cả hai mẫu đều lấy từ cùng một transcript.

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
    pub stt: SttEndpoint,                   // { protocol: DeepgramWs | OpenAIRealtime | Soniox | OpenAIBatch, base_url, model, credential: Option<CredentialId> }
    pub translate_llm: LlmEndpoint,         // { protocol: Claude | OpenAICompatible, base_url, model, credential: Option<CredentialId> }
    pub advisor_llm: LlmEndpoint,
    pub summary_llm: LlmEndpoint,           // model mặc định "claude-opus-5-5"
    pub room_language: SttLanguageSetting,  // Auto | "vi" | "en" | …
    pub remote_language: SttLanguageSetting,
    pub diarization: bool,                  // true
    pub speaker_suggestions: SuggestMode,   // Ask (mặc định) | AutoHighConfidence | Off
    pub translation: LiveTranslationMode,  // OneWay { target } (mặc định, target = primary) | TwoWay | Auto
    pub stt_language_hints: Vec<String>,    // mặc định ["ja", primary]
    pub honorific_style: HonorificStyle,    // KeepSan (mặc định) | Vietnamese
    pub nuance_notes: bool,                 // false (P1)
    pub glossary: Vec<GlossaryEntry>,       // có sẵn bộ IT offshore Nhật–Việt
    pub show_original: bool,
    pub subtitles: SubtitleSettings,
    pub save_transcripts: bool,             // false
}
```

Tab **Live** trong Settings gồm:
- thiết bị mic, có thanh đo mức âm;
- **Kết nối** của riêng Live: STT, LLM dịch, LLM advisor, LLM tóm tắt. Mỗi mục có giao thức, base URL, model, chọn key từ registry, và nút "Kiểm tra kết nối";
- ngôn ngữ từng phía;
- diarization và gợi ý tên;
- model tóm tắt;
- phụ đề;
- phím tắt (dùng lại `HotkeyRecorder`).

Live **không** đọc hay ghi section `provider` của Selection và Screenshot (§3.11).

### 3.9 Quyền hệ thống, đóng gói, riêng tư

- **macOS**: `src-tauri/Info.plist` với `NSMicrophoneUsageDescription`, entitlement `com.apple.security.device.audio-input`. Âm thanh hệ thống cần Screen Recording.
- **Windows**: quyền micro. **Linux**: `libasound2` (CI cài `libasound2-dev`).
- **Không còn model native** (D1): build trên cả 5 target như hiện nay. Dependency mới chỉ có `cpal`, `tokio-tungstenite` (rustls) và resampler thuần Rust.
- **Riêng tư**:
  - audio được gửi tới provider STT; văn bản (transcript, tên người dự) được gửi tới Claude;
  - không lưu audio; transcript chỉ được lưu khi người dùng bật;
  - export chỉ diễn ra khi người dùng bấm.
  
  README cần một mục giải thích rõ luồng dữ liệu.

### 3.11 Settings và API key: cô lập theo từng tính năng

**Yêu cầu** (chủ dự án): đổi API key hay model ở Live không được ảnh hưởng tới Selection và Screenshot. API key có thể nằm trong registry chung, nhưng settings (profile, model…) độc lập cho từng tính năng.

**Mô hình hai tầng:**

```
Settings
├─ general …
├─ credentials: [ CredentialMeta { id, label, kind, created_at } ]   ← registry chung, CHỈ metadata
├─ provider: ProviderSettings                                        ← giữ nguyên: thuộc Selection + Screenshot
└─ features
   ├─ selection { hotkey }                (dùng `provider`, như hiện nay)
   ├─ screenshot { hotkey }               (dùng `provider`, như hiện nay)
   └─ live { stt, translate_llm, advisor_llm, summary_llm, … }       ← endpoint riêng, chỉ trỏ tới credential id
OS keychain (service com.qtranslate.app)
   account = "<credential id>" → secret
```

1. **Credential registry, dùng chung, chỉ chứa key.**
   - Settings chỉ lưu metadata (`id`, tên hiển thị, loại: Claude / OpenAI-compatible / Deepgram / Soniox / custom). Secret nằm trong keychain với account là `id`, qua `app::secrets` như hiện nay.
   - Hai key hiện có được giữ nguyên tên account (`claude-api-key`, `openai-api-key`) và xuất hiện trong registry như hai credential có sẵn. Không phải nhập lại key, và không phải chuyển dữ liệu trong keychain.
   - Đổi *giá trị* của một key là thay đổi dùng chung, nên UI ghi rõ "Key này đang được dùng bởi: Selection, Screenshot, Live" và hỏi xác nhận. Muốn Live dùng key riêng thì **thêm credential mới** (ví dụ "Claude – Live") rồi chọn nó trong Live. Các tính năng khác không bị đụng tới.
   - Xoá một credential đang được dùng thì bị chặn, kèm danh sách nơi đang dùng.
2. **Endpoint và model thuộc về từng tính năng.**
   - `LiveSettings` có các `SttEndpoint` / `LlmEndpoint` riêng. Mỗi endpoint chỉ giữ `credential: Option<CredentialId>`, không chép secret.
   - Live **không bao giờ đọc hay ghi** `settings.provider`. Selection và Screenshot không đọc `features.live`.
   - **Khởi tạo một lần bằng cách sao chép.** Lần đầu `features.live` chưa có trong file, `settings::load()` tạo `translate_llm` và `advisor_llm` từ `provider` hiện tại (cùng giao thức, base URL, model, credential id). `summary_llm` dùng cùng giao thức và credential nhưng model mặc định là `claude-opus-5-5` khi giao thức là Claude. Sau đó các endpoint này **độc lập**: đổi model trong Live không đổi `provider`, và ngược lại.
3. **Nâng cấp không phá dữ liệu cũ.**
   - `provider` giữ nguyên tên và hình dạng JSON, vẫn được Selection và Screenshot dùng như trước.
   - `credentials` và `features.live` dùng `#[serde(default)]`.
   - `CURRENT_VERSION` tăng lên 2, chỉ để đánh dấu đã khởi tạo bằng sao chép, không đổi dữ liệu cũ. File cũ vẫn đọc được, và một bản cũ của app đọc file mới thì bỏ qua các field lạ, vì Settings đã chịu được field lạ.
   - Muốn tách tiếp Selection khỏi Screenshot thì dùng cùng cơ chế: `features.screenshot.llm: Option<LlmEndpoint>`, với `None` nghĩa là dùng `provider`. Ngoài phạm vi Live.
4. **Lúc chạy.**
   - Mỗi tính năng tự dựng provider của nó từ endpoint của chính nó. Cache trong `Secrets` theo account vẫn dùng chung, nên đọc keychain một lần.
   - Khi nhận `settings://changed`, mỗi tính năng chỉ so **section của mình** (và credential mà nó tham chiếu) để quyết định có dựng lại client hay không. Ví dụ, đổi model ở Live không làm phiên dịch selection đang chạy bị huỷ.
   - Lệnh dành riêng cho Live: `live_test_endpoint(role)`. Lệnh cho registry thuộc shell: `app_list_credentials`, `app_add_credential(label, kind)`, `app_set_credential_secret(id, value)`, `app_remove_credential(id)`, `app_credential_usage(id)`. `app_get_api_key` / `app_set_api_key` hiện có trở thành wrapper cho `claude-api-key` / `openai-api-key`, để tab Provider không phải sửa.
5. **Kiểm thử** (`app/settings.rs`):
   - file v1 (không có `credentials`, không có `live`) đọc ra `provider` y hệt, và `live` được sao chép đúng;
   - đổi `features.live.translate_llm.model` thì `provider` không đổi, và ngược lại;
   - registry luôn có hai credential có sẵn với đúng tên account cũ;
   - không xoá được credential đang được dùng;
   - JSON vẫn dùng camelCase và field lạ vẫn bị bỏ qua như hiện nay.
   
   `ipc.ts` phải mirror các kiểu mới: `CredentialMeta`, `SttEndpoint`, `LlmEndpoint`.

### 3.10 Chi phí ước tính

Giá lấy ngày 2026-12-19 từ trang giá của Soniox, Deepgram và OpenAI. Đây là giá niêm yết, cần đo lại bằng hoá đơn thật trong spike.

**STT, mỗi phía là một luồng nên tính tiền riêng:**

| Provider | Một phía, có diarization | Ghi chú |
|---|---|---|
| **Soniox real-time** | **$0.12/giờ** | Diarization và nhận diện ngôn ngữ đã gồm trong giá. Giá quy ra từ token: audio $2/1M token, text ra $4/1M token. Gửi thêm context (tên người dự, thuật ngữ) tốn thêm một chút token text. |
| Deepgram Nova-3 streaming | ≈ $0.41/giờ (giá khuyến mãi) · ≈ $0.58/giờ (giá gốc) | $0.0048 + diarization $0.0020/phút; keyterm thêm $0.0013/phút. Giá Nova-3 đang là khuyến mãi, không rõ ngày hết hạn. |
| OpenAI `gpt-4o-mini-transcribe` / `gpt-4o-transcribe(-diarize)` | $0.18 / $0.36 mỗi giờ (batch) | Không giữ được danh tính người nói giữa các request, nên không dùng cho họp nhóm. Bản realtime ($0.017/phút ≈ $1.02/giờ) không có diarization. |
| FPT.AI / VNPT SmartVoice / Viettel AI | ≈ 600–700 đ/phút, tức khoảng $1.4–1.7/giờ | Bán theo gói tháng hoặc gói phút; VNPT có streaming trong gói. Docs không xác nhận có diarization. Đắt hơn Soniox khoảng 12 lần. |

**Một giờ họp, ví dụ với Soniox (rẻ nhất trong các lựa chọn cloud):**

| Kịch bản | STT | Claude | Tổng |
|---|---|---|---|
| Họp nhóm online / lai (2 phía) | ≈ $0.16–0.24 (phía phòng chỉ gửi khi có tiếng) | ≈ $0.15–0.30 | **≈ $0.3–0.55** |
| Họp nhóm trực tiếp (1 phía) | ≈ $0.12 | ≈ $0.15–0.30 | **≈ $0.3–0.4** |
| 1-1 online | ≈ $0.16–0.24 | ≈ $0.06–0.25 | **≈ $0.2–0.5** |

Với **Deepgram cloud** (tuyến giao thức mở), họp nhóm online tốn STT ≈ $0.53–0.82/giờ, tổng cộng ≈ $0.7–1.1/giờ.

Khi **tự host**, chi phí chuyển thành chi phí cố định: GPU server và điện. Chi phí theo giờ họp gần như bằng 0. Nếu cả team họp nhiều mỗi tháng thì tự host có thể rẻ hơn cloud, nhưng cần đo bằng số giờ họp thật.

**Phần Claude** (giả định khoảng 9.000 từ và 400 lượt nói mỗi giờ):

| Phần | Ước tính |
|---|---|
| Dịch bằng Haiku 5.5 ($0.10 / $0.50 mỗi MTok, đọc cache $0.01) | Mỗi lượt đọc lịch sử từ cache và sinh khoảng 40 token: **≈ $0.05/giờ** |
| SpeakerAdvisor | **≈ $0.01–0.03/giờ** |
| Tóm tắt bằng Opus 5.5 ($4 / $20) | Khoảng 15k token vào, vài nghìn token ra: **≈ $0.10–0.20/buổi** |

Tiếng Việt có thể tốn nhiều token hơn tiếng Anh, nên các con số này cần đo lại trong spike.

Để so sánh, các app thương mại thường bán gói tháng: NoteMeeting từ khoảng $8/tháng (xem §8). Với mô hình BYOK của qTranslate (người dùng dùng key của chính mình), 20 giờ họp mỗi tháng tốn khoảng **$6–11**.

**Cách giảm chi phí:**
- phía phòng chỉ gửi audio khi VAD thấy tiếng nói; Soniox ngắt phiên nếu không có audio quá 20 s, nên cần gửi keep-alive (spike cần kiểm tra ngắt quãng có làm diarization kém đi không);
- chỉ gửi context khi có danh sách người dự hoặc thuật ngữ;
- tóm tắt có thể dùng Sonnet 5.5 thay Opus.

## 4. Thay đổi trong repo

| Ở đâu | Việc |
|---|---|
| `crates/qtranslate-core/src/live/` | `stt/{mod,soniox,deepgram,openai}.rs`, `vad.rs`, `speakers.rs`, `transcript.rs`, `echo.rs`, `advisor.rs`, `summary.rs`, `pipeline.rs` |
| `crates/qtranslate-core/src/llm/` | `ChatRequest.cache` → `cache_control` trong `claude.rs`; structured output (`output_config.format`) cho advisor |
| `crates/qtranslate-core/src/translate/prompt.rs` | Prompt `Live` có tên người nói, người dự, ghi chú cuộc họp; thêm prompt cho advisor và tóm tắt |
| `src-tauri/src/features/live/` | `mod.rs`, `capture/{mod,macos,windows,linux}.rs`, `window.rs`, `commands.rs` |
| Shell | `features::all()`, `FeatureSettings.live`, **credential registry** (`Settings.credentials`, lệnh `app_*_credential*`), khởi tạo `live` bằng sao chép từ `provider` trong `settings::load()`, `CURRENT_VERSION = 2`, lệnh trong `lib.rs` |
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
- **Soniox và Deepgram**: test với một server WebSocket cục bộ (`tokio-tungstenite`) phát lại các JSON mẫu (interim, final có speaker, utterance end, đóng kết nối). **OpenAI-compatible**: `wiremock` (multipart, 401, 429).
- **Claude**: hình dạng request (có `cache_control`, có `output_config.format` cho advisor), theo kiểu test hiện có trong `claude.rs`.
- **Thủ công / spike**: `--live-file` trên vài bản ghi tự thu, có giấy phép rõ ràng: 1-1 Việt–Anh, nhóm 4 người tiếng Việt, nhóm lai 3+2. Ghi lại DER thô, độ trễ và chi phí.
- CI giữ nguyên: `npm run build`, clippy `-D warnings`, `cargo test --workspace`.

## 6. Lộ trình

| Giai đoạn | Nội dung | Kết quả |
|---|---|---|
| **Spike** (1–2 tuần) | Viết bộ `--live-eval` trước, rồi chạy trên **bản ghi họp Nhật–Việt thật** (khách Nhật 2–4 người qua Zoom/Teams, team Việt trong phòng) với 4 cấu hình STT: Deepgram cloud, Soniox cloud, **WhisperLiveKit tự host** (Whisper large-v3 + Sortformer), **vLLM tự host** (Qwen3-ASR / Voxtral Realtime). Với LLM: Haiku 5.5, Sonnet 5.5 và một model mở (họ Qwen) chạy qua vLLM, chấm ja→vi. Đo độ trễ, chi phí, đi qua proxy. Kèm thử ScreenCaptureKit audio và WASAPI loopback. | Chốt profile mặc định cho cloud; có số liệu thật về khoảng cách giữa cloud và self-hosted |
| **P0** | Thu 2 phía (macOS, Windows). Hai adapter giao thức mở: Deepgram protocol và OpenAI Realtime; profile endpoint. Lớp 1 + 2 + 4 (phía, speaker của provider, sửa tay). Dịch qua LLM profile (mặc định Claude) có cache và tên người nói. Cửa sổ chat nhóm. Phím tắt, tray, `--live-file`, `--live-eval`. | Dịch live được cả họp nhóm; đổi được giữa cloud và self-hosted bằng cấu hình |
| **P1** | Lớp 3 (Claude gợi ý tên, gộp, sửa nhãn), người dự và ghi chú, chống tiếng vọng, tóm tắt cuộc họp, overlay phụ đề, export | Biên bản dùng được ngay sau buổi họp |
| **P2** | Linux, process tap theo ứng dụng, lưu lịch sử. **Diarizer riêng** (speaker embedding chạy trên máy hoặc trên server) cho các STT không có speaker. **Bộ self-hosted tham chiếu** (§9). Chế độ không cần mạng cho một người dùng. Adapter Soniox (nếu spike cho thấy đáng). | Tự host toàn bộ |

## 7. Rủi ro và câu hỏi mở

1. **Chất lượng tiếng Việt và diarization tiếng Việt** của provider STT. Đây là rủi ro số 1, phải spike trước khi viết code UI.
2. **Danh tính người nói khi kết nối lại** (provider đánh số lại người nói). P0 dựa vào heuristic và sửa tay, P1 có Claude đề xuất gộp. Muốn chắc chắn hơn thì cần speaker embedding (P2, trên máy).
3. **Cuộc họp lai dùng loa ngoài**: có người "ma" do tiếng vọng; giảm được bằng khử trùng văn bản.
4. **Proxy công ty với WebSocket**.
5. **Chi phí STT** cho cuộc họp dài với 2 phía. Cần con số thực từ spike.
6. **Ghi âm và xin phép**: app chỉ nhắc người dùng; trách nhiệm xin phép thuộc về người dùng.
7. **Câu hỏi cho chủ dự án**:
   - (a) Đồng ý hướng "giao thức mở trước" không: tuyến chính là adapter Deepgram protocol cùng OpenAI Realtime, Soniox chỉ là tuỳ chọn? Đổi lại, cloud ban đầu đắt hơn (Deepgram ≈ $0.41/giờ mỗi phía so với Soniox $0.12/giờ).
   - (d) Self-hosted sẽ chạy ở đâu: **GPU server chung của công ty**, hay **trên máy từng người** (Mac Apple Silicon)? Hai lựa chọn này cần model khác nhau.
   - (b) Gợi ý tên của Claude: mặc định hỏi lại người dùng (an toàn) hay tự áp dụng khi chắc chắn?
   - (c) Có cần lưu lịch sử transcript ngay ở P0 không?

## 8. Khảo sát giải pháp tương tự cho người dùng Việt Nam (2026-12-19)

Nguồn chủ yếu là trang của chính các nhà cung cấp và blog tổng hợp, nên các con số đều là tự công bố.

| Sản phẩm | Cách hoạt động | Điểm đáng chú ý |
|---|---|---|
| **Soniox App** | App phiên âm real-time, không bot, không plugin | Có tiếng Việt, nhận diện người nói, tự nhận ngôn ngữ kể cả khi chuyển ngôn ngữ giữa câu, dịch sang 60+ ngôn ngữ, tóm tắt. Đây là đối thủ gần nhất, và cũng là engine STT được đề xuất ở §3.2. |
| **NoteMeeting** | Extension Chrome cho Meet / Zoom / Teams, "ưu tiên tiếng Việt" | Dịch giọng nói hai chiều Việt–Anh, **đọc bản dịch bằng TTS** (tự công bố dưới 2 s), tự công bố WER 5,4% với giọng vùng miền, gói từ khoảng $8/tháng |
| **Mantis Tech: AI Meeting Notes** (xhuman.vn) | Ghi âm, phiên âm, phân vai người nói, xuất biên bản | Biên bản tiếng Việt trong khoảng 3 phút; **có bản self-host** cho doanh nghiệp |
| **Doraverse** | Họp Việt–Nhật | Ngách các team outsourcing làm cho khách Nhật |
| Tactiq, JotMe, AI Live Translator, Transync | Extension hoặc overlay phụ đề dịch cho Meet / Zoom / Teams | Hiển thị phụ đề dịch (Anh → Việt). JotMe gắn tên người nói. |
| Lark Minutes, Zoom AI Companion, Teams Copilot | Tính năng có sẵn trong nền tảng họp | Có biên bản và tóm tắt tiếng Việt (một nguồn nói Lark phải sửa lại tay), nhưng **chỉ dùng được trong nền tảng đó**. Theo kết quả tìm kiếm (chưa đối chiếu trang chính thức), Teams Interpreter và Zoom voice translation chưa có tiếng Việt. |
| Fireflies, Notta, HappyScribe, Plaud (máy ghi âm) | Bot họp, app, hoặc thiết bị phần cứng | Có tiếng Việt ở các mức khác nhau. Plaud phục vụ họp trực tiếp. |
| FPT.AI, VNPT SmartVoice, Viettel AI | API STT trong nước | Mạnh về giọng vùng miền (theo quảng cáo), nhưng giá khoảng 600–700 đ/phút và chưa thấy diarization trong docs |

**Bài học cho qTranslate:**
1. **"Không bot" là điểm bán.** qTranslate thu âm thanh ngay trên máy, nên chạy được với mọi ứng dụng họp và cả họp trực tiếp, không phụ thuộc nền tảng. UI và README nên nói rõ điều này.
2. **Ngách Nhật–Việt (offshore, BrSE) là trọng tâm (D4).** Đối thủ chuyên ngách này (Doraverse) cho thấy có nhu cầu. Điểm khác biệt của qTranslate: không bot, dịch Nhật → Việt có ngữ cảnh và bảng thuật ngữ, gợi ý sắc thái cho cách nói gián tiếp, và xuất 議事録 tiếng Nhật.
3. **Nói lẫn Việt–Anh** (thuật ngữ IT chen vào câu tiếng Việt) là chuyện bình thường. STT phải chịu được, và prompt dịch phải giữ nguyên thuật ngữ. Đây là tiêu chí số 1 khi spike.
4. **Biên bản theo mẫu doanh nghiệp Việt Nam**: tóm tắt (§3.5) nên có mẫu "Biên bản họp" gồm thời gian, thành phần tham dự, nội dung, kết luận, phân công, hạn chót. Có thể xuất ra .docx (P2).
5. **Phân vai và tên người nói** là tính năng ai cũng quảng cáo. Danh sách người dự + gợi ý tên của Claude (§3.3) là đúng hướng.
6. **Riêng tư cho doanh nghiệp.** Có sản phẩm phải làm bản self-host. Câu trả lời của qTranslate: dùng key của chính người dùng (BYOK), không có server trung gian, không lưu audio, Soniox không giữ dữ liệu phiên real-time. Sau này có thể thêm chế độ không cần mạng (P2).
7. **Đọc bản dịch bằng giọng nói** (NoteMeeting có) đang ngoài phạm vi, nhưng đáng xem xét sau P1 cho trường hợp người dùng không muốn vừa nghe vừa đọc.
8. **Giá**: đối thủ bán gói tháng, còn qTranslate BYOK tốn khoảng $0.3–0.55 mỗi giờ họp nhóm. Settings nên hiện ước tính chi phí của buổi họp.

Nguồn đã tham khảo:
- [Soniox pricing](https://soniox.com/pricing), [Soniox docs](https://docs.soniox.com/), [Soniox Vietnamese meeting transcription](https://soniox.com/soniox-app/use-cases/vietnamese-meeting-transcription)
- [Deepgram pricing](https://deepgram.com/pricing), [OpenAI pricing](https://developers.openai.com/api/docs/pricing)
- [FPT.AI STT pricing](https://docs.fpt.ai/docs/vi/speech/documentation/stt-pricing/), [VNPT SmartVoice pricing](https://vnptai.io/smartvoice/en/service-packages?service=speech-to-text), [Viettel AI price list](https://viettel-idc.com.vn/index.php/tin-tuc/tin-cong-nghe/bang-gia-dich-vu-viettel-ai-text-to-speech-speech-to-text-viettel-ai-61.html)
- [NoteMeeting](https://notemeeting.com/en), [Doraverse](https://doraverse.com/usecase/japan-vietnam), [Tactiq](https://tactiq.io/translate/vietnamese-translate), [JotMe](https://www.jotme.io/vi/tool/ai-meeting-notes/vietnamese)
- [Top AI ghi biên bản tiếng Việt (SEONGON)](https://seongon.com/blog/ai/ai-ghi-bien-ban-cuoc-hop.html), [Lark AI Meeting Note (Vinagroup)](https://vinagroup.com.vn/kien-thuc-lark-suite/ai-meeting-note-lark-suite.html), [Vinalink](https://vinalink.vn/cam-nang-ai/cong-cu-ai-ghi-chu-va-tom-tat-cuoc-hop.html)
- [Teams Interpreter](https://support.microsoft.com/en-us/topic/c7efe2bb-535d-42ab-a5c4-d2d91619b46d), [Zoom voice translation](https://www.zoom.com/en/blog/voice-translation-zoom/)

## 9. Lộ trình self-hosted (khảo sát 2026-12-19)

Mục tiêu (D5): mọi thành phần chạy được trên hạ tầng của mình, **không đổi code app**, chỉ đổi profile endpoint.

**Bộ tham chiếu** (`deploy/live-server/compose.yaml`, P2): một máy GPU NVIDIA cho cả team, hoặc Mac Apple Silicon cho một người.

| Thành phần | Ứng viên mở | Giao thức app dùng | Ghi chú |
|---|---|---|---|
| STT streaming + diarization | **WhisperLiveKit** (Apache-2.0). Backend: faster-whisper / mlx-whisper / Voxtral / Qwen3-ASR (qua vLLM) / Canary… Diarization bằng **Sortformer** (NeMo, hoặc MLX trên Apple Silicon). | Deepgram protocol, hoặc OpenAI Realtime `/v1/realtime` | Chạy được trên CPU, CUDA và Apple Silicon. Sortformer tối đa 4 người. Cần xem kỹ license từng checkpoint (một số checkpoint Sortformer là CC-BY-4.0 hoặc NVIDIA Open Model License). |
| STT streaming dùng vLLM | **vLLM** `/v1/realtime` với `Voxtral-Mini-4B-Realtime` hoặc `Qwen3-ASR` | OpenAI Realtime (biến thể của vLLM) | Không có diarization trong realtime, nên cần Diarizer riêng (lớp 2b) |
| Model ASR tiếng Nhật | Qwen3-ASR (1.7B tốt nhất trên bài test hội thoại và thuật ngữ IT tiếng Nhật của Neosophie, 2026; nguồn blog, chưa kiểm chứng độc lập), ReazonSpeech, Parakeet-TDT-0.6B-v3 (rất nhanh), Whisper large-v3 | qua server ở trên | Chưa tìm thấy benchmark cho tiếng Việt, hay cho tiếng Nhật và tiếng Việt nói lẫn: **bắt buộc đo bằng `--live-eval`**. Ứng viên riêng cho tiếng Việt: PhoWhisper (VinAI), Whisper. |
| Diarization sau buổi họp | pyannote (pipeline Community-1, MIT, model có gating trên Hugging Face), Sortformer | bước batch của Diarizer | Dùng để làm biên bản chính xác hơn |
| LLM dịch, advisor, tóm tắt | vLLM / SGLang (server), Ollama / LM Studio (máy cá nhân) với model mở mạnh ở cả tiếng Nhật và tiếng Việt (ví dụ họ Qwen) | OpenAI-compatible chat (đã có trong app) | Prefix caching tự động của vLLM tận dụng được ngữ cảnh append-only. Structured output dùng `response_format: json_schema`. Chất lượng ja→vi so với Claude phải được chấm bằng cùng bộ eval. |

**Trên máy một người (Apple Silicon):** có thể chạy WhisperLiveKit với backend mlx cùng Sortformer MLX, và Ollama hoặc LM Studio cho LLM, trên `localhost`. Đây chính là chế độ không cần mạng (P2): vẫn chỉ là một profile endpoint, nên app không cần thêm crate native.

**Các bước chuyển dần:**
1. Cloud (P0), nhưng đã nói chuyện qua giao thức mở.
2. LLM tự host trước (đơn giản nhất, app đã hỗ trợ OpenAI-compatible) và so chất lượng với Claude bằng eval.
3. STT tự host (WhisperLiveKit hoặc vLLM).
4. Diarizer riêng và diarization lại sau buổi họp.
5. Gỡ hẳn cloud nếu số đo chấp nhận được.

Mỗi bước đều quay lại được bằng cách đổi profile.

Nguồn đã tham khảo cho phần self-hosted:
- [WhisperLiveKit](https://github.com/QuentinFuxa/WhisperLiveKit), [vLLM speech-to-text / Realtime API](https://docs.vllm.ai/en/latest/serving/online_serving/speech_to_text/), [speaches](https://github.com/speaches-ai/speaches), [LocalAI Realtime API](https://localai.io/docs/api/openai-realtime/), [openai-speech-server](https://github.com/kcosr/openai-speech-server)
- [Benchmark ASR tiếng Nhật (Neosophie)](https://neosophie.com/en/blog/20260226-japanese-asr-benchmark), [Benchmark ASR thuật ngữ IT tiếng Nhật (Neosophie)](https://neosophie.com/en/blog/20260414-it-asr-benchmark)
- [Thư viện diarization 2026 (AssemblyAI)](https://www.assemblyai.com/blog/top-speaker-diarization-libraries-and-apis), [So sánh diarization (Fora Soft)](https://www.forasoft.com/blog/article/speaker-diarization-api-comparison), [FluidAudio](https://github.com/FluidInference/FluidAudio), [sherpa-onnx Sortformer PR](https://github.com/k2-fsa/sherpa-onnx/pull/4119)
- [Deepgram self-hosted](https://deepgram.com/self-hosted), [Deepgram on-prem docs](https://developers.deepgram.com/docs/self-hosted-deployment-environments), [Speechmatics vs Soniox](https://www.speechmatics.com/how-we-compare/soniox-alternative)
- [Self-hosted STT 2026 (Pinggy)](https://pinggy.io/blog/best_open_source_self_hosted_speech_to_text_models/)
