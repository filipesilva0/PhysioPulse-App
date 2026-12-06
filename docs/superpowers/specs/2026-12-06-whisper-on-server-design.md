# Whisper on the clinic server (short design)

Approved by the owner on 6 Dec 2026 ("go").

## Intent
Session recordings are made mostly on the iPhone, and sometimes on the Mac and the Windows PCs. Until now, a separate whisper-server program on the AI PC (192.168.1.66:8178) turned them into text. The owner wants Whisper to be part of PhysioPulse and not an external tool, and asked for "the best model". Asked where the transcription should run, the owner answered "on the server".

## Goals
- The clinic server transcribes every session recording itself with whisper.cpp, whichever device recorded it.
- Model: Whisper large-v3, q5_0 (`ggml-large-v3-q5_0.bin`, 1.1 GiB, SHA-1 `e6e2ed78495d403bef4b7cff42ef4aaadcfea8de`). It uses beam search 5 and the same pt-PT/EN prompts as the Mac's dictation (`src-tauri/src/local_ai.rs`).
- Recordings queue and run one at a time, as they do today. The note draft still comes from the AI (Lotus).
- Settings › Local AI shows "Transcrição: neste servidor" with a state of ready, missing model, or transcribing with a percentage. It also shows the last speed measured (audio minutes ÷ minutes taken). The owner sees real numbers after the first session.

## Non-goals
- Transcription on the phone or on the desktops.
- GPU builds.
- Choosing another model in the app.

## Anti-goals
- Nothing leaves the clinic server. This includes audio, text and logs: whisper.cpp's own logging is silenced.
- The server must never fetch anything from the internet. The installer downloads the model (curl plus a SHA-1 check), not the server.
- A missing model must not lose recordings. They stay queued, and the screens say why.

## Approaches
1. **whisper.cpp linked into the server** through the `whisper-rs` crate, run on a blocking thread. **Chosen**: it is "bundled, not an external tool", and the image is built on the server itself, so native CPU flags (AVX2) are right.
2. A whisper-server container in docker-compose. It is still a separate program the owner must keep alive, just hidden.
3. Transcribing on each device. Rejected by the owner ("on the server").

## Decided by the owner
- On the server, large-v3 (the "best model"), quality over speed, design approved.

## Claude's calls
- `WHISPER_URL` (env only, not in the app) still sends the audio to an external whisper-server if set. It is kept for tests and as an escape hatch (for example a GPU machine later). The in-app address field and `clinic.stt_url` are no longer used.
- The model loads per recording and is dropped afterwards, so about 2 GB of RAM is used only while transcribing.
- Threads: all cores. Server requests are light, and the worker runs alone.
- Model path `/data/models/ggml-large-v3-q5_0.bin`, mounted read-only from `${DATA_DIR}/models`; `WHISPER_MODEL` overrides it.
- Versions: server 0.27.0, app 0.23.0 (the Settings change).
