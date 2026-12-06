//! Speech-to-text for session recordings. Since server 0.27.0 (6 Dec 2026) this server does it itself:
//! whisper.cpp (Whisper large-v3, q5_0) is built into the program and runs on the CPU, one recording at a time.
//! The model file comes from the installer (`WHISPER_MODEL`, default `/data/models/ggml-large-v3-q5_0.bin`):
//! the server itself never downloads anything.
//!
//! `WHISPER_URL` (environment only) still sends the audio to an external whisper-server on a clinic computer
//! instead (the same local-address rule as the AI: `ai::parse`) — for tests, or a computer with a GPU later.
//! Nothing is logged: whisper.cpp's own log is silenced, and no audio or text is ever written to the log.

use serde_json::{json, Value};
use std::{
    path::{Path, PathBuf},
    sync::{
        atomic::{AtomicBool, AtomicU8, Ordering},
        RwLock,
    },
    time::{Duration, Instant},
};
use tokio::io::{AsyncReadExt, AsyncWriteExt};

pub const DEFAULT_PORT: u16 = 8178;
pub const DEFAULT_MODEL: &str = "/data/models/ggml-large-v3-q5_0.bin";
/// A real large-v3 q5_0 file is 1.1 GB; anything under this is an empty or cut-off file.
const MIN_MODEL_BYTES: u64 = 500_000;

/// Same words as the Mac's dictation (`src-tauri/src/local_ai.rs`): spelling follows pt-PT.
const PROMPT_PT: &str = "Consulta de fisioterapia, em português de Portugal. Utente, fisioterapeuta, sessão, joelho, ombro, coluna lombar, cervical, tornozelo, entorse, tendinite, ligamento, alongamentos, exercícios, dor.";
const PROMPT_EN: &str = "Physiotherapy appointment. Patient, physiotherapist, session, knee, shoulder, lower back, neck, ankle sprain, tendinitis, ligament, stretches, exercises, pain.";

pub enum SttError {
    /// Nothing to transcribe with yet: no model file (or the external server isn't answering). The recording waits.
    Offline,
    /// It ran, but no text came out (broken model, out of memory, wrong program, …).
    Failed,
}

/// Where recordings are transcribed.
#[derive(Debug, Clone, PartialEq)]
pub enum Engine {
    /// whisper.cpp in this server, with this model file.
    Local(PathBuf),
    /// An external whisper-server (`WHISPER_URL`).
    Remote(String),
}

pub fn engine_from(get: impl Fn(&str) -> Option<String>) -> Engine {
    let nonempty = |k: &str| get(k).map(|v| v.trim().to_string()).filter(|v| !v.is_empty());
    if let Some(url) = nonempty("WHISPER_URL").and_then(|u| crate::ai::normalise_port(&u, DEFAULT_PORT)) {
        return Engine::Remote(url);
    }
    Engine::Local(PathBuf::from(nonempty("WHISPER_MODEL").unwrap_or_else(|| DEFAULT_MODEL.to_string())))
}
pub fn engine() -> Engine {
    engine_from(|k| std::env::var(k).ok())
}

/// The model file's identity (size, modified time), to tell a replaced file from the one that failed to load.
fn file_id(path: &Path) -> Option<(u64, std::time::SystemTime)> {
    std::fs::metadata(path).ok().filter(|m| m.is_file()).map(|m| (m.len(), m.modified().unwrap_or(std::time::UNIX_EPOCH)))
}
/// A model file whisper.cpp couldn't load: recordings wait until the file changes (the installer replaces it).
static BAD_MODEL: RwLock<Option<(PathBuf, (u64, std::time::SystemTime))>> = RwLock::new(None);
fn known_bad(path: &Path) -> bool {
    matches!(&*BAD_MODEL.read().unwrap(), Some((p, id)) if p == path && file_id(path).as_ref() == Some(id))
}
/// Is a usable local model there? (a file of a believable size, not one that already failed to load)
fn model_ok(path: &Path) -> bool {
    file_id(path).is_some_and(|(len, _)| len >= MIN_MODEL_BYTES) && !known_bad(path)
}

// What the screens show while the local engine works (read without waiting on the job).
static BUSY: AtomicBool = AtomicBool::new(false);
static PROGRESS: AtomicU8 = AtomicU8::new(0);
/// The last local run: (seconds of audio, seconds it took).
static LAST_RUN: RwLock<Option<(u64, u64)>> = RwLock::new(None);

/// Opens a connection to `url` (local addresses only).
async fn connect(url: &str) -> Result<(tokio::net::TcpStream, String, u16), SttError> {
    let (host, port) = crate::ai::parse(url).ok_or(SttError::Offline)?;
    let sock = tokio::time::timeout(Duration::from_secs(5), tokio::net::TcpStream::connect((host.as_str(), port)))
        .await.map_err(|_| SttError::Offline)?.map_err(|_| SttError::Offline)?;
    Ok((sock, host, port))
}

async fn read_answer(sock: &mut tokio::net::TcpStream) -> Result<(u16, String), SttError> {
    let mut buf = Vec::new();
    sock.read_to_end(&mut buf).await.map_err(|_| SttError::Failed)?;
    let text = String::from_utf8_lossy(&buf).to_string();
    let (head, body) = text.split_once("\r\n\r\n").ok_or(SttError::Failed)?;
    let status: u16 = head.split_whitespace().nth(1).and_then(|s| s.parse().ok()).ok_or(SttError::Failed)?;
    Ok((status, body.to_string()))
}

/// Is an external whisper server answering at `url`? `{available, url, reason?}` — reason: not_set | not_local | offline.
pub async fn check(url: &str) -> Value {
    if url.is_empty() {
        return json!({ "available": false, "url": "", "reason": "not_set" });
    }
    if crate::ai::parse(url).is_none() {
        return json!({ "available": false, "url": url, "reason": "not_local" });
    }
    let run = async {
        let (mut sock, host, port) = connect(url).await?;
        sock.write_all(format!("GET / HTTP/1.0\r\nHost: {host}:{port}\r\n\r\n").as_bytes()).await.map_err(|_| SttError::Offline)?;
        read_answer(&mut sock).await
    };
    match tokio::time::timeout(Duration::from_secs(6), run).await {
        Ok(Ok((s, _))) if s < 500 => json!({ "available": true, "url": url }),
        _ => json!({ "available": false, "url": url, "reason": "offline" }),
    }
}

/// The local engine's state: `{available, engine:"server", model:"large-v3", reason?:"no_model", busy, progress, last?}`.
fn local_status(path: &Path) -> Value {
    let mut v = json!({ "available": model_ok(path), "engine": "server", "model": "large-v3", "url": "",
        "busy": BUSY.load(Ordering::Relaxed), "progress": PROGRESS.load(Ordering::Relaxed) });
    if known_bad(path) {
        v["reason"] = json!("bad_model");
    } else if !model_ok(path) {
        v["reason"] = json!("no_model");
    }
    if let Some((audio_s, took_s)) = *LAST_RUN.read().unwrap() {
        v["last"] = json!({ "audio_s": audio_s, "took_s": took_s });
    }
    v
}

/// The last answer of `status()` for an external server, so screens don't wait 5 s for a computer that's off.
static LAST: RwLock<Option<Value>> = RwLock::new(None);

pub async fn status() -> Value {
    match engine() {
        Engine::Local(p) => local_status(&p),
        Engine::Remote(url) => {
            let mut v = check(&url).await;
            v["engine"] = json!("remote");
            *LAST.write().unwrap() = Some(v.clone());
            v
        }
    }
}

/// The last known status (the worker refreshes it while recordings wait); asks now if never asked.
pub async fn cached_status() -> Value {
    match engine() {
        Engine::Local(p) => local_status(&p),
        Engine::Remote(url) => {
            let last = LAST.read().unwrap().clone();
            match last {
                Some(v) if v["url"] == json!(url) => v,
                _ => status().await,
            }
        }
    }
}

/// Segment texts → the transcript's lines: trimmed, without empty lines or whisper's markers for silence/noise.
pub fn clean_lines(lines: impl IntoIterator<Item = String>) -> Vec<String> {
    lines.into_iter().map(|l| l.trim().to_string())
        .filter(|l| !l.is_empty() && !matches!(l.as_str(), "[BLANK_AUDIO]" | "[ Silence ]" | "(silence)" | "[MUSIC]"))
        .collect()
}

/// The whisper server's answer → plain text, one line per segment (the pauses help the note model tell
/// who is speaking). Accepts `verbose_json` (segments) or plain `json` (`text`).
pub fn answer_text(body: &str) -> Option<String> {
    let v: Value = serde_json::from_str(body.trim()).ok()?;
    if v.get("error").is_some() {
        return None;
    }
    let lines: Vec<String> = match v.get("segments").and_then(Value::as_array) {
        Some(segs) if !segs.is_empty() => segs.iter().filter_map(|s| s.get("text").and_then(Value::as_str)).map(str::to_string).collect(),
        _ => v.get("text").and_then(Value::as_str).map(|t| t.lines().map(str::to_string).collect()).unwrap_or_default(),
    };
    Some(clean_lines(lines).join("\n"))
}

/// A 16 kHz mono 16-bit WAV file (as `routes::recordings` writes it) → samples for whisper.
pub fn pcm_from_wav(bytes: &[u8]) -> Vec<f32> {
    bytes.get(44..).unwrap_or(&[]).chunks_exact(2).map(|c| i16::from_le_bytes([c[0], c[1]]) as f32 / 32768.0).collect()
}

/// Transcribes a WAV file: with this server's whisper.cpp, or the external server if `WHISPER_URL` is set.
pub async fn transcribe(wav: &Path, lang: &str) -> Result<String, SttError> {
    match engine() {
        Engine::Local(model) => transcribe_local(&model, wav, lang).await,
        Engine::Remote(url) => transcribe_remote(&url, wav, lang).await,
    }
}

/// whisper.cpp in this process, on a blocking thread. The model is loaded for this recording and freed after
/// (about 2 GB of memory only while it works). Tuned for quality (owner): large-v3, beam search 5, pt-PT prompt.
pub async fn transcribe_local(model: &Path, wav: &Path, lang: &str) -> Result<String, SttError> {
    if !model_ok(model) {
        return Err(SttError::Offline);
    }
    let bytes = tokio::fs::read(wav).await.map_err(|_| SttError::Failed)?;
    let model = model.to_path_buf();
    let en = lang == "en";
    let audio_s = (bytes.len().saturating_sub(44) / 32_000) as u64;
    let started = Instant::now();
    BUSY.store(true, Ordering::Relaxed);
    PROGRESS.store(0, Ordering::Relaxed);
    let path = model.clone();
    let res = tokio::task::spawn_blocking(move || {
        let pcm = pcm_from_wav(&bytes);
        drop(bytes);
        run_whisper(&path, &pcm, en)
    }).await.unwrap_or(Err(Whisper::Failed));
    let res = match res {
        Ok(t) => Ok(t),
        Err(Whisper::NoLoad) => {
            if let Some(id) = file_id(&model) {
                *BAD_MODEL.write().unwrap() = Some((model.clone(), id));
            }
            Err(SttError::Offline)
        }
        Err(Whisper::Failed) => Err(SttError::Failed),
    };
    BUSY.store(false, Ordering::Relaxed);
    PROGRESS.store(0, Ordering::Relaxed);
    if res.is_ok() {
        *LAST_RUN.write().unwrap() = Some((audio_s, started.elapsed().as_secs()));
    }
    res
}

enum Whisper {
    /// The model file couldn't be loaded.
    NoLoad,
    Failed,
}

/// Threads for whisper: all cores but one (Postgres and the API stay responsive during clinic hours); `WHISPER_THREADS` overrides.
fn threads() -> i32 {
    let cores = std::thread::available_parallelism().map(|n| n.get()).unwrap_or(4);
    std::env::var("WHISPER_THREADS").ok().and_then(|v| v.parse::<usize>().ok()).unwrap_or(cores.saturating_sub(1)).clamp(1, 32) as i32
}

fn run_whisper(model: &Path, pcm: &[f32], en: bool) -> Result<String, Whisper> {
    use whisper_rs::{FullParams, SamplingStrategy, WhisperContext, WhisperContextParameters};
    // Silences whisper.cpp and ggml (they would write to stderr): nothing about a session reaches the log.
    whisper_rs::install_logging_hooks();
    if pcm.len() < 16_000 / 4 {
        return Ok(String::new()); // under a quarter of a second: nothing said
    }
    let path = model.to_str().ok_or(Whisper::NoLoad)?;
    let ctx = WhisperContext::new_with_params(path, WhisperContextParameters::default()).map_err(|_| Whisper::NoLoad)?;
    let mut state = ctx.create_state().map_err(|_| Whisper::Failed)?;
    let mut p = FullParams::new(SamplingStrategy::BeamSearch { beam_size: 5, patience: -1.0 });
    p.set_n_threads(threads());
    p.set_language(Some(if en { "en" } else { "pt" }));
    p.set_detect_language(false);
    p.set_translate(false);
    p.set_no_timestamps(true);
    p.set_print_special(false);
    p.set_print_progress(false);
    p.set_print_realtime(false);
    p.set_print_timestamps(false);
    p.set_suppress_blank(true);
    p.set_suppress_nst(true);
    p.set_initial_prompt(if en { PROMPT_EN } else { PROMPT_PT });
    p.set_progress_callback_safe(|pct: i32| PROGRESS.store(pct.clamp(0, 100) as u8, Ordering::Relaxed));
    state.full(p, pcm).map_err(|_| Whisper::Failed)?;
    let lines = state.as_iter().filter_map(|s| s.to_str_lossy().ok().map(|t| t.to_string()));
    Ok(clean_lines(lines).join("\n"))
}

/// Sends a WAV file to an external whisper server and returns the text. Long sessions take a while: up to 60 min.
async fn transcribe_remote(url: &str, wav: &Path, lang: &str) -> Result<String, SttError> {
    let size = tokio::fs::metadata(wav).await.map_err(|_| SttError::Failed)?.len();
    let boundary = format!("----physiopulse{}", uuid::Uuid::new_v4().simple());
    let field = |name: &str, value: &str| format!("--{boundary}\r\nContent-Disposition: form-data; name=\"{name}\"\r\n\r\n{value}\r\n");
    let mut head = String::new();
    head.push_str(&field("response_format", "verbose_json"));
    head.push_str(&field("language", if lang == "en" { "en" } else { "pt" }));
    head.push_str(&field("temperature", "0.0"));
    head.push_str(&format!("--{boundary}\r\nContent-Disposition: form-data; name=\"file\"; filename=\"audio.wav\"\r\nContent-Type: audio/wav\r\n\r\n"));
    let tail = format!("\r\n--{boundary}--\r\n");
    let len = head.len() as u64 + size + tail.len() as u64;
    let run = async {
        let (mut sock, host, port) = connect(url).await?;
        let req = format!("POST /inference HTTP/1.0\r\nHost: {host}:{port}\r\nContent-Type: multipart/form-data; boundary={boundary}\r\nContent-Length: {len}\r\n\r\n");
        sock.write_all(req.as_bytes()).await.map_err(|_| SttError::Offline)?;
        sock.write_all(head.as_bytes()).await.map_err(|_| SttError::Offline)?;
        let mut f = tokio::fs::File::open(wav).await.map_err(|_| SttError::Failed)?;
        tokio::io::copy(&mut f, &mut sock).await.map_err(|_| SttError::Offline)?;
        sock.write_all(tail.as_bytes()).await.map_err(|_| SttError::Offline)?;
        read_answer(&mut sock).await
    };
    let (status, body) = tokio::time::timeout(Duration::from_secs(3600), run).await.map_err(|_| SttError::Failed)??;
    if status != 200 {
        return Err(SttError::Failed);
    }
    answer_text(&body).ok_or(SttError::Failed)
}

/// A WAV header for 16-bit mono PCM at `rate` Hz with `data_len` bytes of samples.
pub fn wav_header(data_len: u32, rate: u32) -> [u8; 44] {
    let mut h = [0u8; 44];
    h[0..4].copy_from_slice(b"RIFF");
    h[4..8].copy_from_slice(&(36 + data_len).to_le_bytes());
    h[8..16].copy_from_slice(b"WAVEfmt ");
    h[16..20].copy_from_slice(&16u32.to_le_bytes());
    h[20..22].copy_from_slice(&1u16.to_le_bytes()); // PCM
    h[22..24].copy_from_slice(&1u16.to_le_bytes()); // mono
    h[24..28].copy_from_slice(&rate.to_le_bytes());
    h[28..32].copy_from_slice(&(rate * 2).to_le_bytes());
    h[32..34].copy_from_slice(&2u16.to_le_bytes());
    h[34..36].copy_from_slice(&16u16.to_le_bytes());
    h[36..40].copy_from_slice(b"data");
    h[40..44].copy_from_slice(&data_len.to_le_bytes());
    h
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn segments_become_lines() {
        let b = r#"{"text":"x","segments":[{"text":" Bom dia. "},{"text":"[BLANK_AUDIO]"},{"text":" Como está o ombro?"}]}"#;
        assert_eq!(answer_text(b).as_deref(), Some("Bom dia.\nComo está o ombro?"));
        assert_eq!(answer_text(r#"{"text":" Olá\n Tudo bem "}"#).as_deref(), Some("Olá\nTudo bem"));
        assert_eq!(answer_text(r#"{"error":"failed to read audio"}"#), None);
        assert_eq!(answer_text("<html>"), None);
    }
    #[test]
    fn header_is_a_wav() {
        let h = wav_header(32000, 16000);
        assert_eq!(&h[0..4], b"RIFF");
        assert_eq!(u32::from_le_bytes(h[4..8].try_into().unwrap()), 32036);
        assert_eq!(u32::from_le_bytes(h[24..28].try_into().unwrap()), 16000);
        assert_eq!(u32::from_le_bytes(h[28..32].try_into().unwrap()), 32000);
        assert_eq!(u32::from_le_bytes(h[40..44].try_into().unwrap()), 32000);
    }
    #[test]
    fn wav_bytes_become_samples() {
        let mut b = wav_header(4, 16000).to_vec();
        assert!(pcm_from_wav(&b).is_empty());
        b.extend_from_slice(&16384i16.to_le_bytes());
        b.extend_from_slice(&(-32768i16).to_le_bytes());
        b.push(7); // a stray byte at the end is ignored
        assert_eq!(pcm_from_wav(&b), vec![0.5, -1.0]);
        assert!(pcm_from_wav(&[1, 2, 3]).is_empty());
    }
    #[test]
    fn silence_markers_are_dropped() {
        let l = clean_lines([" Bom dia. ", "[BLANK_AUDIO]", "", " Dói aqui. "].into_iter().map(String::from));
        assert_eq!(l, vec!["Bom dia.", "Dói aqui."]);
    }
    #[test]
    fn engine_is_this_server_unless_whisper_url() {
        assert!(matches!(engine_from(|_| None), Engine::Local(p) if p == std::path::PathBuf::from(DEFAULT_MODEL)));
        assert!(matches!(engine_from(|k| (k == "WHISPER_MODEL").then(|| "/m/x.bin".into())), Engine::Local(p) if p == std::path::PathBuf::from("/m/x.bin")));
        assert!(matches!(engine_from(|k| (k == "WHISPER_URL").then(|| "192.168.1.66".into())), Engine::Remote(u) if u == "http://192.168.1.66:8178"));
        // An internet address is never used: back to this server.
        assert!(matches!(engine_from(|k| (k == "WHISPER_URL").then(|| "api.example.com".into())), Engine::Local(_)));
    }
    #[tokio::test]
    async fn local_engine_waits_or_runs() {
        let dir = std::env::temp_dir().join(format!("pp-stt-{}", uuid::Uuid::new_v4().simple()));
        std::fs::create_dir_all(&dir).unwrap();
        let wav = dir.join("a.wav");
        let mut b = wav_header(32000, 16000).to_vec();
        b.extend(std::iter::repeat(0u8).take(32000));
        std::fs::write(&wav, b).unwrap();
        // No file at all: offline (the recording waits for the model).
        assert!(matches!(transcribe_local(&dir.join("none.bin"), &wav, "pt").await, Err(SttError::Offline)));
        // A file that isn't a model: recordings wait (not fail one by one), and the status says why, until it changes.
        let bad = dir.join("bad.bin");
        std::fs::write(&bad, vec![7u8; 600_000]).unwrap();
        assert!(matches!(transcribe_local(&bad, &wav, "pt").await, Err(SttError::Offline)));
        assert_eq!(local_status(&bad)["reason"], "bad_model");
        assert_eq!(local_status(&bad)["available"], false);
        std::fs::write(&bad, vec![8u8; 600_001]).unwrap();
        assert_eq!(local_status(&bad)["available"], true, "a new file is tried again");
        // A real run through whisper.cpp with its own test model (tiny, dummy weights), if this machine has it
        // (`WHISPER_TEST_MODEL=…/whisper.cpp/models/for-tests-ggml-tiny.bin`): it finishes, and the speed is recorded.
        if let Ok(p) = std::env::var("WHISPER_TEST_MODEL") {
            let r = transcribe_local(std::path::Path::new(&p), &wav, "pt").await;
            assert!(r.is_ok(), "whisper.cpp ran");
            assert!(!BUSY.load(Ordering::Relaxed));
            assert_eq!(LAST_RUN.read().unwrap().map(|(a, _)| a), Some(1));
        }
        std::fs::remove_dir_all(dir).ok();
    }
    #[test]
    fn local_status_says_when_the_model_is_missing() {
        let v = local_status(std::path::Path::new("/nowhere/ggml-large-v3-q5_0.bin"));
        assert_eq!(v["available"], false);
        assert_eq!(v["engine"], "server");
        assert_eq!(v["reason"], "no_model");
        assert_eq!(v["model"], "large-v3");
    }
    #[test]
    fn whisper_addresses() {
        assert_eq!(crate::ai::normalise_port("192.168.1.66", DEFAULT_PORT).as_deref(), Some("http://192.168.1.66:8178"));
        assert_eq!(crate::ai::normalise_port("100.86.97.21:9000", DEFAULT_PORT).as_deref(), Some("http://100.86.97.21:9000"));
        assert_eq!(crate::ai::normalise_port("api.openai.com", DEFAULT_PORT), None);
    }
}
