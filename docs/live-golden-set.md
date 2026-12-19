# Golden set cho tính năng Live: đặc tả thu thập, gán nhãn và đánh giá

> Trạng thái: bản nháp · 2026-12-19. Đi kèm `docs/live-design.md` (nguyên tắc 4: quyết định bằng số đo).

Golden set là bộ bản ghi họp **thật**, có nhãn chuẩn, dùng để:
- so các STT, diarizer và LLM (cloud và tự host) trên cùng một dữ liệu;
- phát hiện chất lượng bị tụt khi đổi prompt hoặc đổi model;
- quyết định khi nào chuyển sang tự host được.

Mọi định dạng ở đây là **định dạng mở hoặc chuẩn cộng đồng** (WAV/FLAC, RTTM, JSON, JSONL). Nhờ vậy, công cụ đo của bên thứ ba dùng được, và dữ liệu không bị khoá vào vendor nào, kể cả vào qTranslate.

## 1. Pháp lý và quyền riêng tư (làm trước khi thu)

- **Đồng ý bằng văn bản của mọi người tham dự**, kể cả phía khách Nhật, cho mục đích "đánh giá phần mềm nội bộ". Ghi rõ dữ liệu lưu ở đâu, ai được truy cập, lưu bao lâu, xoá theo yêu cầu thế nào. Họp với khách thường dính **NDA**, nên phải hỏi khách trước.
- Giọng nói và hình ảnh là dữ liệu cá nhân, có thể còn bị coi là dữ liệu nhạy cảm (sinh trắc học). Cần hỏi bộ phận pháp chế theo quy định bảo vệ dữ liệu cá nhân của Việt Nam, và của Nhật (APPI) nếu có người Nhật tham gia.
- **Không đưa dữ liệu thật vào git**, kể cả repo private. Lưu ở kho riêng có phân quyền (NAS hoặc bucket nội bộ), bật mã hoá. Trong repo chỉ có schema, validator, script, và một phiên mẫu nhỏ *tự thu, đã đồng ý* để chạy CI.
- Ẩn danh:
  - `speaker` dùng mã giả (`JP1`, `VN2`…); bảng ánh xạ sang tên thật để riêng, hạn chế người xem;
  - tên công ty, dự án và số tiền trong transcript có thể thay bằng placeholder nhất quán nếu cần chia sẻ rộng hơn.
- **Không gửi dữ liệu golden lên vendor nào** khi chưa có đồng ý, kể cả để gán nhãn sơ bộ (§4). Nếu gửi lên cloud thì ghi lại trong `meta.json`.

## 2. Cách thu âm

Nguyên tắc: **thu đúng như app sẽ nghe**, tức tách hai phía thành hai track riêng.

| Track | Nguồn | Bắt buộc |
|---|---|---|
| `room` | Micro trong phòng (laptop hoặc micro hội nghị, như khi dùng thật) | ✓ (trừ kịch bản chỉ có online) |
| `remote` | Âm thanh hệ thống, tức tiếng của người ở xa | ✓ (trừ họp trực tiếp) |
| `participants/*` | **Mỗi người ở xa một track**, nếu nền tảng cho phép | Rất nên có: dùng làm nhãn diarization gần như miễn phí |
| `video` | Ghi màn hình hoặc camera | Tuỳ chọn, **chỉ để hỗ trợ người gán nhãn** (nhìn ai đang nói, slide đang chiếu); không dùng làm input của eval |

Mẹo thu:
- **OBS** ghi được nhiều track âm thanh riêng: cho mic và desktop audio vào hai track khác nhau, xuất file MKV hoặc MP4 có nhiều track.
- **Zoom** (ghi cục bộ) có tuỳ chọn ghi một file audio riêng cho từng người nói. Với phía người ở xa, đây là nguồn nhãn "ai nói khi nào" rất tốt.
- Giữ nguyên âm thanh gốc (48 kHz, FLAC hoặc WAV). Bản 16 kHz mono do script tạo ra. **Không** bật noise suppression hay AGC ngoài những gì người dùng thật cũng có.
- Có thể đặt thêm một micro tham chiếu gần người nói trong phòng, nếu không làm phiền cuộc họp. Track này giúp gán nhãn phía phòng dễ hơn; chỉ dùng để gán nhãn.
- Khi app có `qtranslate --live-record` (đề xuất làm sớm ở P0), nên chuyển sang thu bằng chính app. Như vậy dữ liệu khớp đúng với những gì pipeline nhìn thấy: cùng cách thu, cùng resample.

**Ma trận kịch bản cần phủ** (mỗi ô ít nhất 1–2 phiên):

| Kịch bản | Biến số cần đa dạng |
|---|---|
| 1-1 online Nhật–Việt | Tai nghe so với loa ngoài |
| Nhóm online: 2–4 người Nhật ở xa (Zoom/Teams/Meet) | Số người Nhật, chất lượng mạng, nói chồng lên nhau |
| **Nhóm lai**: team Việt trong phòng, khách Nhật ở xa | **Loa ngoài (có tiếng vọng)** so với tai nghe; micro laptop so với micro hội nghị |
| Họp trực tiếp có người Nhật | Phòng vang hoặc phòng nhỏ |
| BrSE nói tiếng Nhật, team nói tiếng Việt, nói lẫn | Câu nói lẫn Nhật–Việt–Anh, thuật ngữ IT |
| Nội dung | Họp spec / báo giá (見積もり) / báo cáo tiến độ / xử lý sự cố (不具合): nhiều thuật ngữ, số liệu, ngày tháng |

Quy mô gợi ý cho đợt đầu là **khoảng 8–12 phiên × 30–60 phút, tức 6–10 giờ**. Chia sẵn:
- **dev** (khoảng 70%): dùng để chỉnh prompt và tham số;
- **test** (khoảng 30%, giữ kín): chỉ chạy để báo cáo, không nhìn vào để chỉnh.

Chia theo **phiên**, không chia theo đoạn, để không rò rỉ dữ liệu giữa dev và test.

## 3. Cấu trúc dữ liệu

```
golden/                         # ngoài repo; đường dẫn đặt qua QTRANSLATE_GOLDEN_DIR
  manifest.jsonl                # mỗi dòng một phiên: {id, split, scenario, duration_s, path, version}
  sessions/<id>/
    meta.json                   # §3.1
    audio/room.flac, audio/remote.flac          # gốc
    audio/room.16k.wav, audio/remote.16k.wav    # do script tạo
    audio/participants/<speaker>.flac           # nếu có
    video.mp4                                    # tuỳ chọn, chỉ để gán nhãn
    ref/segments.json           # §3.2: transcript chuẩn
    ref/diarization.rttm        # §3.3: chuẩn RTTM, mỗi phía một "file id"
    ref/translations.json       # §3.4: bản dịch tham chiếu ja→vi
    ref/minutes.json            # §3.5: biên bản chuẩn (quyết định, việc cần làm)
    context/attendees.json      # danh sách người dự đưa cho app (như người dùng thật sẽ nhập)
    context/notes.md            # ghi chú cuộc họp, thuật ngữ
```

### 3.1 `meta.json`

```json
{
  "id": "2026-12-jp-spec-review-01", "version": 1, "split": "dev",
  "scenario": "hybrid", "duration_s": 2710,
  "languages": ["ja", "vi"], "domain": "it-offshore/spec-review",
  "sides": {
    "room":   { "speakers": ["VN1", "VN2", "VN3"], "device": "Jabra Speak 510", "loudspeaker": true },
    "remote": { "speakers": ["JP1", "JP2"], "platform": "zoom", "per_participant_tracks": true }
  },
  "consent": { "ref": "CONSENT-2026-014", "expires": "2027-12-31", "cloud_upload_allowed": false },
  "labeling": { "prelabel_sources": ["whisper-large-v3 (self-hosted)"], "annotators": ["A1", "R1"], "status": "reviewed" }
}
```

### 3.2 `ref/segments.json`: transcript chuẩn

Mỗi đoạn là một câu hoặc một cụm ngắn của **một** người nói:

```json
{ "id": 42, "side": "remote", "speaker": "JP1", "start": 812.34, "end": 818.90,
  "lang": "ja", "type": "speech",
  "text": "えーと、{filler}その仕様書の第三章ですが、来週の水曜までに見直していただけますか。",
  "text_norm": "その仕様書の第三章ですが来週の水曜までに見直していただけますか",
  "overlap": false, "tags": ["request", "deadline"] }
```

- `type`: `speech` / `backchannel` (aizuchi: はい, ええ, なるほど; dạ, vâng…) / `noise`. Đoạn `backchannel` vẫn được gán nhãn vì cần cho DER, nhưng được tính riêng trong đánh giá dịch.
- `lang` gán theo đoạn. Đoạn nói lẫn dùng `"lang": "mixed"` và đánh dấu phần chen bằng `<en>…</en>` hoặc `<ja>…</ja>`, ví dụ `"bên mình sẽ <ja>修正</ja> trong sprint này"`.
- `text` ghi đúng lời nói, giữ cả từ đệm (đánh dấu `{filler}`) và tự sửa lời. `text_norm` là bản để tính CER/WER: bỏ dấu câu, NFKC, bỏ từ đệm, chuẩn hoá số (§5).
- Mốc thời gian chính xác khoảng ±0,2 s là đủ.
- Đoạn nói chồng lên nhau thì ghi `overlap: true` ở cả hai đoạn.

### 3.3 `ref/diarization.rttm`

Dùng định dạng **RTTM** chuẩn (`SPEAKER <file> 1 <start> <dur> <NA> <NA> <speaker> <NA> <NA>`), với `<file>` = `<id>_room` / `<id>_remote`. Đọc được bằng `pyannote.metrics`, `dscore`, `meeteval`. Sinh tự động từ `segments.json`, nên không phải gán nhãn hai lần.

### 3.4 `ref/translations.json`: bản dịch tham chiếu (ja→vi)

```json
{ "segment": 42,
  "vi": "Ờm, về chương 3 của tài liệu đặc tả, anh/chị có thể xem lại giúp trước thứ Tư tuần sau được không ạ?",
  "alternatives": ["…"],
  "register": "teineigo", "nuance": null,
  "terms": [{ "ja": "仕様書", "vi": "tài liệu đặc tả" }] }
```

- Do **BrSE hoặc người biết cả hai thứ tiếng** dịch, hoặc sửa lại từ một bản dịch máy. Nếu sửa từ bản máy thì ghi nguồn trong `meta.labeling`.
- `nuance` ghi chú cho các cách nói gián tiếp, ví dụ `検討します` → `"thường là từ chối khéo"`. Trường này dùng để chấm tính năng "Gợi ý sắc thái".
- `terms` dùng để chấm độ đúng thuật ngữ, và để xây bảng thuật ngữ IT Nhật–Việt có sẵn trong app.
- Chỉ cần dịch đoạn `ja` (và `mixed`) loại `speech`, vì mặc định app dịch một chiều.

### 3.5 `ref/minutes.json`: biên bản chuẩn

```json
{ "decisions": [{ "text": "Dời hạn nộp spec chương 3 sang thứ Tư 2026-12-23", "segments": [42, 45] }],
  "action_items": [{ "owner": "VN2", "task": "Sửa chương 3 tài liệu đặc tả", "due": "2026-12-23", "segments": [42, 47] }],
  "open_questions": [{ "text": "…", "segments": [] }] }
```

Dùng để chấm phần tóm tắt và 議事録 theo kiểu checklist (§5), không chấm theo độ giống chữ.

## 4. Quy trình gán nhãn

1. **Chuẩn bị**: script chuyển định dạng sang 16 kHz, tách track, tạo khung `meta.json`.
2. **Gán nhãn sơ bộ tự động**, để người chỉ cần *sửa* thay vì gõ từ đầu (rẻ hơn khoảng 3–5 lần):
   - Diarization phía người ở xa lấy từ track riêng của từng người (nếu có), bằng VAD đơn giản trên từng track. Phía phòng dùng diarizer tự host.
   - Transcript lấy từ một ASR **tự host** (Whisper large-v3 / Qwen3-ASR…), để không gửi dữ liệu ra ngoài khi chưa có đồng ý.
   - **Chống thiên vị**: nhãn sơ bộ tạo bởi hệ thống nào thì hệ thống đó sẽ được lợi khi so sánh. Luôn ghi `prelabel_sources`, và không dùng hệ thống sắp được so sánh làm nguồn nhãn sơ bộ duy nhất. Tốt nhất là gộp hai nguồn, hoặc người nghe lại toàn bộ.
3. **Người sửa** trong công cụ gán nhãn mã nguồn mở (ví dụ Label Studio có template phiên âm audio, hoặc ELAN cho đoạn chồng lời và nhiều tầng nhãn), xuất ra rồi chuyển về schema ở trên bằng script.
4. **Review**: người thứ hai nghe lại khoảng 20% số đoạn, chọn ngẫu nhiên kèm toàn bộ đoạn có `overlap` hoặc `mixed`, rồi ghi tỉ lệ bất đồng. Bản dịch tham chiếu được BrSE thứ hai đọc lại.
5. **Validator** (`qtranslate-golden validate`): kiểm tra schema, mốc thời gian tăng dần và nằm trong độ dài audio, speaker có trong `meta`, mỗi đoạn `ja` có bản dịch, RTTM khớp với segments. Validator chạy trong CI trên phiên mẫu.

Ước lượng công sức (ước tính thô, cần đo lại sau phiên đầu tiên):
- sửa transcript và người nói: khoảng **3–6 giờ công cho mỗi giờ audio**, nhiều hơn nếu nhiều người nói chồng lời;
- bản dịch tham chiếu: khoảng **2–4 giờ công cho mỗi giờ audio** của phần tiếng Nhật;
- biên bản chuẩn: khoảng 0,5 giờ cho mỗi phiên.

## 5. Chỉ số đánh giá (`qtranslate --live-eval`)

| Nhóm | Chỉ số | Ghi chú |
|---|---|---|
| ASR | **CER** cho `ja`, **WER theo âm tiết** cho `vi`, tính riêng phần nói lẫn; tính theo từng phía | Chuẩn hoá: NFKC, bỏ dấu câu và từ đệm, số viết bằng chữ và bằng số đưa về một dạng. Tiếng Việt giữ dấu, chữ thường. |
| Diarization | **DER**, JER (theo từng phía), số người nói ước lượng so với thật, số lần đổi nhãn sau khi kết nối lại | Dùng thư viện mở (`pyannote.metrics` / `meeteval`) trên RTTM |
| Transcript có người nói | **cpWER / tcpWER** (MeetEval) | Đo một lúc cả "nói gì" lẫn "ai nói", gần với trải nghiệm thật nhất |
| Độ trễ | p50/p90 từ lúc kết thúc đoạn (theo nhãn) tới partial đầu tiên, tới bản chốt, tới token dịch đầu tiên | Chạy lại audio theo đúng tốc độ thật (không chạy nhanh hơn), để đo được độ trễ thật |
| Dịch ja→vi | Chấm bởi người: thang 1–5 về **đúng nghĩa**, **tự nhiên**, **đúng kính ngữ**, **đúng thuật ngữ**; đếm lỗi nghiêm trọng (sai phủ định, sai số hoặc ngày, sai người) | Proxy tự động để chạy nhanh: chrF và COMET (model mở); LLM chấm thì chỉ để tham khảo. Đo cả dịch từ transcript chuẩn (tách lỗi dịch khỏi lỗi ASR) và dịch từ transcript ASR (đầu cuối). |
| Gợi ý sắc thái | Precision và recall trên các đoạn có `nuance` | |
| Gợi ý tên người nói | Tỉ lệ gợi ý đúng, gợi ý sai; thời gian tới khi đúng tên | |
| Tóm tắt / 議事録 | **Recall** các quyết định và việc cần làm (đúng người phụ trách, đúng hạn), số mục bịa ra | Chấm theo checklist từ `minutes.json` |
| Chi phí | Số phút STT, số token LLM, quy ra $ theo bảng giá của từng profile | |

Kết quả mỗi lần chạy là một file JSON (`eval-results/<date>-<profile>.json`) có tên profile, phiên bản model và commit của app. Script in bảng so sánh giữa các lần chạy. Giữ nguyên tắc: **chỉnh trên dev, báo cáo trên test**.

## 6. Việc cần làm trong repo (khi bắt đầu code)

- `docs/live-golden-set.md` (file này) cùng JSON Schema cho `meta`, `segments`, `translations`, `minutes`.
- `tools/golden/`: script chuyển định dạng, tạo RTTM, validator; gán nhãn sơ bộ bằng ASR tự host; chuyển dữ liệu xuất từ Label Studio / ELAN về schema.
- Một phiên mẫu nhỏ, tự thu, đã đồng ý, khoảng 2 phút, đặt trong `desktop/crates/qtranslate-core/tests/fixtures/live/` cho CI.
- `qtranslate --live-record` (P0, làm sớm) và `qtranslate --live-eval --golden <dir> --split dev --stt <profile> --llm <profile>`.
