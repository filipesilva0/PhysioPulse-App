# Whisper on the clinic server: implementation plan

> **For agentic workers:** REQUIRED SUB-SKILL: superpowers:executing-plans (the owner chose inline execution for this project).

**Goal:** The clinic server transcribes session recordings itself with whisper.cpp large-v3 q5_0.
**Architecture:** `server/src/stt.rs` gets a local engine (`whisper-rs`, blocking thread). The external whisper-server stays available only through `WHISPER_URL`. The installer fetches the model, and Settings shows the engine's state.
**Tech stack:** Rust (axum, whisper-rs 0.16 / whisper.cpp 1.8.3), Docker, sh installer, React/TS settings.
**Spec:** docs/superpowers/specs/2026-12-06-whisper-on-server-design.md

## Global constraints
- Never log audio or text. Call `whisper_rs::install_logging_hooks()` (without the log features this silences whisper.cpp).
- The server makes no internet requests. The model comes from the installer.
- Bilingual strings `L("pt","en")`. Settings stays owner-only.
- Model: `ggml-large-v3-q5_0.bin`, SHA-1 `e6e2ed78495d403bef4b7cff42ef4aaadcfea8de`, from `https://huggingface.co/ggerganov/whisper.cpp/resolve/main/`.

## Review focus
- A missing or corrupt model: recordings stay queued, or fail after 3 tries, and the status says `no_model` or `failed`.
- A restart in the middle of transcription: the worker re-queues the recording (this already happens).
- A WAV with an odd byte count or a short header: no panic.
- Status calls while a job runs must not block (they read statics only).
- `WHISPER_URL` set: behaviour is the same as before (e2e_recording).

### Task 1: Local engine in stt.rs
- `pub fn pcm_from_wav(bytes: &[u8]) -> Vec<f32>` skips the 44-byte header, i16 LE → f32/32768, and ignores an odd trailing byte. Tests: header-only → empty; two samples → exact values.
- `pub fn clean_lines(lines) -> Vec<String>` is shared by `answer_text` and the local engine (the filter already in `answer_text`).
- `pub fn model_path() -> PathBuf`: `WHISPER_MODEL`, else `/data/models/ggml-large-v3-q5_0.bin`.
- `pub enum Engine { Local(PathBuf), Remote(String) }` and `engine()`: Remote if `WHISPER_URL` is set (normalised), else Local.
- `status()` for Local is `{available, engine:"server", model:"large-v3", reason?:"no_model", busy, progress, last:{audio_s, took_s}?}`, where available = the file exists and is at least 100 MB. Remote keeps `check()` and adds `engine:"remote"`.
- `transcribe()` for Local runs in `spawn_blocking`: load the context, run the full parameters from the spec, write progress to an `AtomicU8`, set the BUSY flag, record LAST. A load error → `Failed`; no model → `Offline`.
- Remove `CHOSEN`, `load()` and `chosen_in_app()`. `main.rs` stops calling `stt::load`.
- Test: `transcribe` with the `for-tests` model (no weights) returns `Failed`, not a panic. It is ignored when the file is missing.

### Task 2: Routes and settings API
- `letters.rs`: `ai_settings` drops `speech_url*` and adds `speech: stt::status()`. `AiSettingsReq.speech_url` and `speech_test` are removed, together with their route in `routes/mod.rs`. `put_ai_settings` loses the speech branch.
- i18n: the removed message rows are dropped.
- e2e: `e2e_ai`/`e2e_recording` change any speech_url use to the `WHISPER_URL` env. A new e2e check: with no `WHISPER_URL` and no model, `/ai/status` has `speech.reason == "no_model"`, and a finished recording stays `queued`.

### Task 3: Docker, compose, installer
- Dockerfile build stage: `apt-get install -y cmake g++ libclang-dev`, `ENV WHISPER_DONT_GENERATE_BINDINGS=1`.
- compose: remove the `WHISPER_URL` comment default and keep it env-only. Add `WHISPER_MODEL` and the volume `${DATA_DIR}/models:/data/models:ro`.
- installer: before `docker compose up`, if the model is missing or its SHA-1 is wrong, curl it to `.part`, check the SHA-1, then move it into place. Print progress. If the download fails, warn and continue: the server runs, and recordings wait.
- `.env.example`: WHISPER_URL marked "optional, external".

### Task 4: Settings UI
- `src/pages/Settings.tsx`: the Transcrição row reads `ai_status.speech`. Server engine: "Neste servidor · Whisper large-v3" with a Dot. The detail is ready, "A transcrever… 42%", or "Falta o modelo: corra o instalador do servidor". Add the last speed when known ("Última: 45 min em 52 min"). Remove `SpeechSheet` and "Alterar…". Remote engine: "Noutro computador · <url>".
- `src/lib/preview.ts`: the stand-in returns the new speech shape.
- tsc, build, light/dark screenshots.

### Task 5: Docs, versions, release
- ARCHITECTURE, SECURITY, DEVELOPMENT, LOCAL_AI, DECISIONS, STATUS, releases v0.23.0. Server 0.27.0, app 0.23.0, installer at `project-files/server-installers/`.
