//! The clinic's local AI: a chat server that speaks the OpenAI protocol (`/v1/chat/completions`, `/v1/models`) on a
//! clinic computer — llama.cpp's `llama-server` (shared by Lotus on the owner's PC), Ollama's `/v1`, LM Studio…
//! (owner, 5 Dec 2026: "i no longer use ollama. make it so i can use a llama.cpp connection").
//!
//! Where it is, which model and the key are set by the owner in the app (Settings › Local AI, stored in
//! `clinic.ai_url` / `clinic.ai_model` / `clinic.ai_key`, the key sealed with SECRET_KEY); until then the server's
//! AI_URL / AI_MODEL / AI_API_KEY (or the older OLLAMA_URL / OLLAMA_MODEL) are used. Nothing set = offline.
//!
//! Health data never leaves the clinic: the address must be this machine or a private network address over plain
//! HTTP, never the internet. Prompts, answers and the key are never logged.
//! A minimal HTTP/1.1 client (no extra dependencies): one request, streamed, read to the end.

use serde_json::{json, Value};
use sqlx::PgPool;
use std::sync::RwLock;
use std::time::Duration;
use tokio::io::{AsyncReadExt, AsyncWriteExt};

pub enum AiError {
    /// The AI server isn't running or isn't reachable, or the address isn't a local one (or none is set).
    Offline,
    /// The chosen model isn't the one the server has.
    NoModel,
    /// It took too long or answered something unreadable.
    Failed,
    /// A picture was sent but the model can't read pictures (no vision file).
    NoVision,
    /// The server refused the key (401).
    BadKey,
    /// The server is loading or paused (503), e.g. Lotus making images.
    Busy,
    /// The text is longer than the server's context.
    TooLong,
}

/// What the app shows when the AI couldn't do a job. `failed` is the job-specific sentence. The app translates by code
/// (`src/lib/api.ts`); these English texts are for logs of the HTTP exchange and old apps.
pub fn app_error(e: AiError, failed: &'static str) -> crate::error::AppError {
    use crate::error::AppError::ConflictWith;
    match e {
        AiError::Offline => ConflictWith("ai_offline", "Can’t reach the AI computer. Check it’s on, the AI server is running, and its address in Settings › Local AI.", json!({ "url": url() })),
        AiError::NoModel => ConflictWith("ai_no_model", "The AI computer doesn’t have the chosen model. Choose the one it has in Settings › Local AI.", json!({ "model": model() })),
        AiError::NoVision => ConflictWith("ai_no_vision", "The AI model can’t read pictures. Use a model with its vision file, or type the details.", json!({ "model": model() })),
        AiError::BadKey => ConflictWith("ai_bad_key", "The AI computer refused the key. Check the key in Settings › Local AI.", Value::Null),
        AiError::Busy => ConflictWith("ai_busy", "The AI computer is busy. Try again in a moment.", Value::Null),
        AiError::TooLong => ConflictWith("ai_too_long", "This is too long for the AI’s context. Raise the context on the AI computer (32K or more).", Value::Null),
        AiError::Failed => ConflictWith("ai_failed", failed, Value::Null),
    }
}

/// What the owner chose in the app (None = use the server's environment): address, model.
static CHOSEN: RwLock<(Option<String>, Option<String>)> = RwLock::new((None, None));
/// The key chosen in the app (plain, in memory only). None = AI_API_KEY.
static KEY: RwLock<Option<String>> = RwLock::new(None);

/// The port added when none is typed: Lotus's "Share with my network" default.
pub const DEFAULT_PORT: u16 = 8081;

fn env_get(k: &str) -> Option<String> {
    std::env::var(k).ok().filter(|v| !v.trim().is_empty())
}
/// AI_URL, else OLLAMA_URL, normalised; "" when neither is a usable local address.
pub(crate) fn env_url_from(get: impl Fn(&str) -> Option<String>) -> String {
    get("AI_URL").or_else(|| get("OLLAMA_URL")).and_then(|u| normalise(&u)).unwrap_or_default()
}
pub(crate) fn env_model_from(get: impl Fn(&str) -> Option<String>) -> String {
    get("AI_MODEL").or_else(|| get("OLLAMA_MODEL")).filter(|m| model_ok(m.trim())).map(|m| m.trim().to_string()).unwrap_or_default()
}
pub fn env_url() -> String {
    env_url_from(env_get)
}
pub fn env_model() -> String {
    env_model_from(env_get)
}
pub fn env_key() -> Option<String> {
    env_get("AI_API_KEY").map(|k| k.trim().to_string())
}

/// The address in use: the app's choice, else the environment's ("" = not set up).
pub fn url() -> String {
    CHOSEN.read().unwrap().0.clone().unwrap_or_else(env_url)
}
/// The model in use ("" = whatever the server has loaded).
pub fn model() -> String {
    CHOSEN.read().unwrap().1.clone().unwrap_or_else(env_model)
}
/// The key in use, if any.
pub fn key() -> Option<String> {
    KEY.read().unwrap().clone().or_else(env_key)
}
pub fn key_set() -> bool {
    KEY.read().unwrap().is_some()
}
/// Was the address / model chosen in the app (true) or does it come from the server's settings (false)?
pub fn chosen_in_app() -> (bool, bool) {
    let c = CHOSEN.read().unwrap();
    (c.0.is_some(), c.1.is_some())
}

pub fn set_chosen(url: Option<String>, model: Option<String>) {
    *CHOSEN.write().unwrap() = (url, model);
}
pub fn set_key(k: Option<String>) {
    *KEY.write().unwrap() = k;
}

/// At start-up: read what the owner chose in the app. An address that is no longer accepted (the old
/// `http://ollama:11434` container) counts as not set; a key that can't be opened is dropped with a warning.
pub async fn load(pool: &PgPool) {
    match sqlx::query_as::<_, (Option<String>, Option<String>, Option<String>)>("SELECT ai_url, ai_model, ai_key FROM clinic WHERE id = 1").fetch_optional(pool).await {
        Ok(Some((u, m, k))) => {
            set_chosen(u.filter(|u| parse(u).is_some()), m.filter(|m| model_ok(m)));
            set_key(k.and_then(|k| match crate::secret::open(&k) {
                Ok(k) => Some(k),
                Err(_) => {
                    tracing::warn!("the saved AI key could not be opened (SECRET_KEY changed?); set it again in Settings › Local AI");
                    None
                }
            }));
        }
        Ok(None) => {}
        Err(e) => tracing::warn!("could not read the AI settings: {e}"),
    }
}

/// What people type ("192.168.1.66", "192.168.1.66:8081", "http://192.168.1.66:8081/") → "http://host:port",
/// only if the host is local or private. None otherwise.
pub fn normalise(input: &str) -> Option<String> {
    normalise_port(input, DEFAULT_PORT)
}

/// The same, with another default port (the speech-to-text server's is 8178).
pub fn normalise_port(input: &str, default_port: u16) -> Option<String> {
    let t = input.trim().trim_end_matches('/');
    let rest = t.strip_prefix("http://").unwrap_or(t);
    if rest.is_empty() || rest.contains("://") {
        return None;
    }
    let with_port = if rest.rsplit_once(':').is_some_and(|(_, p)| p.chars().all(|c| c.is_ascii_digit()) && !p.is_empty()) { rest.to_string() } else { format!("{rest}:{default_port}") };
    let url = format!("http://{with_port}");
    parse(&url).map(|_| url)
}

/// `http://host:port` → (host, port), only if the host is local or private.
pub(crate) fn parse(url: &str) -> Option<(String, u16)> {
    let rest = url.strip_prefix("http://")?.trim_end_matches('/');
    if rest.contains('/') || rest.contains('@') || rest.contains('?') || rest.contains(char::is_whitespace) {
        return None;
    }
    let (host, port) = match rest.rsplit_once(':') {
        Some((h, p)) => (h.to_string(), p.parse().ok()?),
        None => (rest.to_string(), 80),
    };
    (port != 0 && is_local(&host)).then_some((host, port))
}

/// A model name like "gemma-4-e4b", "gemma3:12b" or "unsloth/gemma-4-E4B-it-GGUF:Q4_K_M" (letters, digits and . _ - : /).
pub fn model_ok(m: &str) -> bool {
    !m.is_empty() && m.len() <= 100 && m.chars().all(|c| c.is_ascii_alphanumeric() || "._-:/".contains(c))
}

/// localhost, or a private / Tailscale (100.64.0.0/10) IPv4 address.
/// Never a public address or a name that DNS could send outside the clinic.
fn is_local(host: &str) -> bool {
    if host == "localhost" {
        return true;
    }
    let Ok(ip) = host.parse::<std::net::Ipv4Addr>() else { return false };
    let o = ip.octets();
    ip.is_loopback() || ip.is_private() || (o[0] == 100 && (64..128).contains(&o[1]))
}

/// One HTTP/1.1 request (`Connection: close`), read to the end. `key` goes as a bearer token. The answer's status and
/// body: JSON, or a streamed answer joined by `join_sse`.
async fn request(url: &str, method: &str, path: &str, body: Option<&Value>, key: Option<&str>, timeout: Duration) -> Result<(u16, Value), AiError> {
    let (host, port) = parse(url).ok_or(AiError::Offline)?;
    let payload = body.map(|b| b.to_string()).unwrap_or_default();
    let run = async {
        let mut sock = tokio::time::timeout(Duration::from_secs(5), tokio::net::TcpStream::connect((host.as_str(), port)))
            .await.map_err(|_| AiError::Offline)?.map_err(|_| AiError::Offline)?;
        let mut req = format!("{method} {path} HTTP/1.1\r\nHost: {host}:{port}\r\nConnection: close\r\nAccept: application/json, text/event-stream\r\n");
        if let Some(k) = key.filter(|k| !k.is_empty()) {
            req.push_str(&format!("Authorization: Bearer {k}\r\n"));
        }
        if body.is_some() {
            req.push_str(&format!("Content-Type: application/json\r\nContent-Length: {}\r\n", payload.len()));
        }
        req.push_str("\r\n");
        sock.write_all(req.as_bytes()).await.map_err(|_| AiError::Offline)?;
        sock.write_all(payload.as_bytes()).await.map_err(|_| AiError::Offline)?;
        let mut buf = Vec::new();
        sock.read_to_end(&mut buf).await.map_err(|_| AiError::Failed)?;
        Ok::<_, AiError>(buf)
    };
    let buf = tokio::time::timeout(timeout, run).await.map_err(|_| AiError::Failed)??;
    let split = buf.windows(4).position(|w| w == b"\r\n\r\n").ok_or(AiError::Failed)?;
    let head = String::from_utf8_lossy(&buf[..split]).to_ascii_lowercase();
    let raw = &buf[split + 4..];
    let status: u16 = head.split_whitespace().nth(1).and_then(|s| s.parse().ok()).ok_or(AiError::Failed)?;
    let chunked = head.lines().any(|l| l.starts_with("transfer-encoding:") && l.contains("chunked"));
    // Chunk sizes count bytes: undo the chunking on the bytes, then decode (a character can be split across chunks).
    let body = if chunked { dechunk(raw) } else { raw.to_vec() };
    Ok((status, join_sse(&String::from_utf8_lossy(&body))))
}

/// A `Transfer-Encoding: chunked` body → the plain body (bytes).
fn dechunk(body: &[u8]) -> Vec<u8> {
    let mut out = Vec::new();
    let mut rest = body;
    loop {
        let Some(eol) = rest.windows(2).position(|w| w == b"\r\n") else { break };
        let size_line = String::from_utf8_lossy(&rest[..eol]);
        let Ok(n) = usize::from_str_radix(size_line.split(';').next().unwrap_or("").trim(), 16) else { break };
        let after = &rest[eol + 2..];
        if n == 0 {
            break;
        }
        if after.len() < n {
            out.extend_from_slice(after);
            break;
        }
        out.extend_from_slice(&after[..n]);
        rest = after[n..].strip_prefix(b"\r\n").unwrap_or(&after[n..]);
    }
    out
}

/// A streamed chat answer (Server-Sent Events: `data: {…}` lines, then `data: [DONE]`) joined into
/// `{content, tool_calls: [{id, type, function: {name, arguments}}], finish_reason}`. Tool-call pieces are joined by
/// their `index`; thinking (`reasoning_content`) is dropped. An `error` object wins. A body that isn't a stream
/// (`/v1/models`, an error page) comes back parsed as it is (Null if it isn't JSON).
fn join_sse(body: &str) -> Value {
    let t = body.trim();
    if !t.starts_with("data:") && !t.starts_with("error:") {
        return serde_json::from_str(t).unwrap_or(Value::Null);
    }
    let mut content = String::new();
    let mut calls: Vec<Value> = Vec::new();
    let mut finish = Value::Null;
    for line in t.lines() {
        let line = line.trim();
        // Older llama-server builds send a failure mid-stream as an `error:` line.
        if let Some(e) = line.strip_prefix("error:") {
            let e: Value = serde_json::from_str(e.trim()).unwrap_or_else(|_| json!(e.trim()));
            return if e.get("error").is_some() { e } else { json!({ "error": e }) };
        }
        let Some(d) = line.strip_prefix("data:") else { continue };
        let d = d.trim();
        if d == "[DONE]" {
            break;
        }
        let Ok(v) = serde_json::from_str::<Value>(d) else { continue };
        if v.get("error").is_some() {
            return v;
        }
        let Some(ch) = v["choices"].get(0) else { continue };
        let delta = &ch["delta"];
        if let Some(c) = delta["content"].as_str() {
            content.push_str(c);
        }
        for tc in delta["tool_calls"].as_array().into_iter().flatten() {
            let i = tc["index"].as_u64().unwrap_or(calls.len().saturating_sub(1) as u64) as usize;
            while calls.len() <= i {
                calls.push(json!({ "id": "", "type": "function", "function": { "name": "", "arguments": "" } }));
            }
            let c = &mut calls[i];
            if let Some(id) = tc["id"].as_str() { c["id"] = json!(id); }
            if let Some(n) = tc["function"]["name"].as_str() {
                let name = format!("{}{n}", c["function"]["name"].as_str().unwrap_or(""));
                c["function"]["name"] = json!(name);
            }
            match &tc["function"]["arguments"] {
                Value::String(a) => {
                    let args = format!("{}{a}", c["function"]["arguments"].as_str().unwrap_or(""));
                    c["function"]["arguments"] = json!(args);
                }
                Value::Object(_) => c["function"]["arguments"] = json!(tc["function"]["arguments"].to_string()),
                _ => {}
            }
        }
        if !ch["finish_reason"].is_null() {
            finish = ch["finish_reason"].clone();
        }
    }
    json!({ "content": content, "tool_calls": calls, "finish_reason": finish })
}

/// One answer from the model for a system instruction and a prompt. Low temperature: facts, not flourish.
pub async fn generate(system: &str, prompt: &str) -> Result<String, AiError> {
    ask(system, prompt, &[], None, Long::No).await
}

/// How much text goes in: a session transcript needs a bigger context and more time than a note.
#[derive(Clone, Copy)]
pub enum Long {
    No,
    /// Context size in tokens (8192–32768) a long prompt such as a session transcript needs. The server's context
    /// is fixed when it starts, so today this only means "wait longer"; kept so callers say what they need.
    #[allow(dead_code)]
    Ctx(u32),
}

/// `generate` for a long prompt (a session transcript): bigger context, up to 10 minutes.
pub async fn generate_long(system: &str, prompt: &str, ctx: u32) -> Result<String, AiError> {
    ask(system, prompt, &[], None, Long::Ctx(ctx)).await
}

/// `generate_json` for a long prompt.
pub async fn generate_json_long(system: &str, prompt: &str, schema: &Value, ctx: u32) -> Result<Value, AiError> {
    let out = ask(system, prompt, &[], Some(schema), Long::Ctx(ctx)).await?;
    json_object(&out)
}

fn json_object(out: &str) -> Result<Value, AiError> {
    let t = out.trim().trim_start_matches("```json").trim_start_matches("```").trim_end_matches("```").trim();
    let v: Value = serde_json::from_str(t).map_err(|_| AiError::Failed)?;
    if v.is_object() { Ok(v) } else { Err(AiError::Failed) }
}

/// An answer that must follow a JSON schema (Ollama's structured outputs). Returns the parsed object.
pub async fn generate_json(system: &str, prompt: &str, images: &[String], schema: &Value) -> Result<Value, AiError> {
    let out = ask(system, prompt, images, Some(schema), Long::No).await?;
    // Some models wrap JSON in ``` fences even when asked not to.
    json_object(&out)
}

/// The MIME type of a base64 picture, from its first bytes (JPEG unless it looks like PNG or WebP).
fn image_mime(b64: &str) -> &'static str {
    if b64.starts_with("iVBOR") { "image/png" } else if b64.starts_with("UklGR") { "image/webp" } else { "image/jpeg" }
}

/// Thinking off: Gemma 4 / Qwen 3 think first (slowly) when left on and, asked for JSON, can think without end.
/// Off, the assistant answered in 3 s on the AI PC (9 Nov 2026). Templates without the switch ignore it.
fn no_thinking() -> Value {
    json!({ "enable_thinking": false })
}

/// The request for one answer: system + user message (with pictures as data URLs), a JSON schema if given.
/// max_tokens caps the length (a structured answer can otherwise run on forever). Streamed, so that if we stop
/// waiting (timeout) the connection closes and the server stops generating at once (9 Nov 2026).
fn ask_body(system: &str, prompt: &str, images: &[String], schema: Option<&Value>, _long: Long) -> Value {
    let user = if images.is_empty() {
        json!(prompt)
    } else {
        let mut parts = vec![json!({ "type": "text", "text": prompt })];
        parts.extend(images.iter().map(|i| json!({ "type": "image_url", "image_url": { "url": format!("data:{};base64,{i}", image_mime(i)) } })));
        Value::Array(parts)
    };
    let mut body = json!({
        "messages": [{ "role": "system", "content": system }, { "role": "user", "content": user }],
        "stream": true,
        "temperature": if schema.is_some() { 0.0 } else { 0.3 },
        "max_tokens": if schema.is_some() { 700 } else { 2500 },
        "chat_template_kwargs": no_thinking(),
    });
    let m = model();
    if !m.is_empty() {
        body["model"] = json!(m);
    }
    if let Some(f) = schema {
        body["response_format"] = json!({ "type": "json_schema", "json_schema": { "name": "answer", "schema": f, "strict": true } });
    }
    body
}

fn err_text(v: &Value) -> String {
    let e = &v["error"];
    let t = e.as_str().map(str::to_string).unwrap_or_else(|| format!("{} {}", e["type"].as_str().unwrap_or(""), e["message"].as_str().unwrap_or("")));
    t.to_lowercase()
}

/// A failed answer → what went wrong. `images`: pictures were sent (so "not supported" means no vision).
fn classify(status: u16, v: &Value, images: bool) -> AiError {
    let e = err_text(v);
    match status {
        401 | 403 => AiError::BadKey,
        503 => AiError::Busy,
        404 if e.contains("model") => AiError::NoModel,
        _ if e.contains("context") && (e.contains("exceed") || e.contains("too long") || e.contains("length")) => AiError::TooLong,
        _ if images && (e.contains("image") || e.contains("vision") || e.contains("mmproj") || e.contains("multimodal")) => AiError::NoVision,
        _ => AiError::Failed,
    }
}

/// `images`: base64 JPEG/PNG/WebP, for models that read pictures (receipts).
async fn ask(system: &str, prompt: &str, images: &[String], schema: Option<&Value>, long: Long) -> Result<String, AiError> {
    // The server's context is fixed when it starts; a long job only waits longer. A computer without a GPU can take
    // a few minutes for a one-page letter.
    let wait = match long { Long::No => 300, Long::Ctx(_) => 600 };
    let body = ask_body(system, prompt, images, schema, long);
    let (status, v) = request(&url(), "POST", "/v1/chat/completions", Some(&body), key().as_deref(), Duration::from_secs(wait)).await?;
    if status != 200 || v.get("error").is_some() {
        return Err(classify(status, &v, !images.is_empty()));
    }
    answer_text(&v)
}

/// The text of a joined answer. Cut off for length (the server's context or max_tokens ran out) = TooLong, never a
/// silently shortened draft. Some models think out loud between <think> tags first: keep only the answer.
fn answer_text(v: &Value) -> Result<String, AiError> {
    let finish = v["finish_reason"].as_str().or_else(|| v["choices"][0]["finish_reason"].as_str());
    if finish == Some("length") {
        return Err(AiError::TooLong);
    }
    let out = v["content"].as_str().or_else(|| v["choices"][0]["message"]["content"].as_str()).ok_or(AiError::Failed)?;
    let out = match out.rfind("</think>") { Some(i) => &out[i + 8..], None => out };
    let out = out.trim();
    if out.is_empty() { Err(AiError::Failed) } else { Ok(out.to_string()) }
}


// ───────── chat with tools (the assistant, 13 Nov 2026) ─────────

/// What the model said in one chat step: text, and/or the tools it wants to call (name, arguments).
#[derive(Debug, Default)]
pub struct ChatOut { pub content: String, pub calls: Vec<(String, Value)> }

pub enum ChatError {
    Ai(AiError),
    /// The server can't use tools (llama-server without --jinja, or a template without tools).
    NoTools,
}

/// The assistant's messages (Ollama's shape, as `routes/agent.rs` builds them: assistant `tool_calls` with object
/// arguments, `{role: "tool", content, tool_name}`) → OpenAI's: each call gets an id (`call_<n>`, counted across the
/// conversation) and string arguments; each tool answer, in order, points back to its call's id.
fn openai_messages(messages: &[Value]) -> Vec<Value> {
    let mut n = 0usize;
    let mut waiting: std::collections::VecDeque<String> = Default::default();
    messages.iter().map(|m| match m["role"].as_str() {
        Some("assistant") if m["tool_calls"].as_array().is_some_and(|a| !a.is_empty()) => {
            let calls: Vec<Value> = m["tool_calls"].as_array().unwrap().iter().map(|c| {
                let id = format!("call_{n}");
                n += 1;
                waiting.push_back(id.clone());
                let args = match &c["function"]["arguments"] { Value::String(s) => s.clone(), Value::Null => "{}".into(), a => a.to_string() };
                json!({ "id": id, "type": "function", "function": { "name": c["function"]["name"], "arguments": args } })
            }).collect();
            json!({ "role": "assistant", "content": m["content"].as_str().unwrap_or(""), "tool_calls": calls })
        }
        Some("tool") => {
            let id = waiting.pop_front().unwrap_or_else(|| { let id = format!("call_{n}"); n += 1; id });
            json!({ "role": "tool", "tool_call_id": id, "content": m["content"] })
        }
        Some("assistant") => json!({ "role": "assistant", "content": m["content"] }),
        _ => m.clone(),
    }).collect()
}

/// One step of a conversation with tools (`/v1/chat/completions` with `tools`). `messages` as `openai_messages`
/// takes them, `tools` in the OpenAI function format. Temperature 0: the assistant looks things up and fills in
/// details, it doesn't write prose. `_ctx` is what the step needs; the server's context is fixed (too small = TooLong).
pub async fn chat(model: &str, messages: &[Value], tools: &Value, _ctx: u32) -> Result<ChatOut, ChatError> {
    let mut body = json!({
        "messages": openai_messages(messages), "tools": tools, "stream": true,
        "temperature": 0.0, "max_tokens": 900, "chat_template_kwargs": no_thinking(),
    });
    if !model.is_empty() {
        body["model"] = json!(model);
    }
    let (status, v) = request(&url(), "POST", "/v1/chat/completions", Some(&body), key().as_deref(), Duration::from_secs(240)).await.map_err(ChatError::Ai)?;
    if status != 200 || v.get("error").is_some() {
        let e = err_text(&v);
        if status != 401 && status != 503 && (e.contains("tools") || e.contains("jinja") || e.contains("tool call")) {
            return Err(ChatError::NoTools);
        }
        return Err(ChatError::Ai(classify(status, &v, false)));
    }
    let out = chat_out(&v);
    if out.calls.is_empty() && v["finish_reason"].as_str() == Some("length") {
        return Err(ChatError::Ai(AiError::TooLong));
    }
    Ok(out)
}

/// The text and tool calls of a joined answer (`join_sse`). Some models write the call as JSON text instead of a
/// real tool call ("{"name": "agenda", "arguments": {…}}", sometimes inside <tool_call> tags): that counts too.
fn chat_out(v: &Value) -> ChatOut {
    let mut calls: Vec<(String, Value)> = v["tool_calls"].as_array().map(|a| a.iter().filter_map(|c| {
        let f = &c["function"];
        let name = f["name"].as_str()?.trim().to_string();
        if name.is_empty() { return None; }
        let args = match &f["arguments"] { Value::String(s) => serde_json::from_str(s).unwrap_or(json!({})), Value::Object(_) => f["arguments"].clone(), _ => json!({}) };
        Some((name, args))
    }).collect()).unwrap_or_default();
    let raw = v["content"].as_str().unwrap_or("");
    let raw = match raw.rfind("</think>") { Some(i) => &raw[i + 8..], None => raw };
    let mut content = raw.trim().to_string();
    if calls.is_empty() {
        let t = content.trim_start_matches("<tool_call>").trim_end_matches("</tool_call>").trim()
            .trim_start_matches("```json").trim_start_matches("```").trim_end_matches("```").trim();
        if let Ok(j) = serde_json::from_str::<Value>(t) {
            if let (Some(n), Some(a)) = (j["name"].as_str(), j.get("arguments").or(j.get("parameters"))) {
                calls.push((n.to_string(), if a.is_object() { a.clone() } else { json!({}) }));
                content.clear();
            }
        }
    }
    ChatOut { content, calls }
}

/// Is the AI server reachable at `url`, does it take `key`, and which models does it have? (For the picker.)
/// `{available, url, model, models, reason?, vision?, tools?}` — reason: not_local | offline | bad_key | busy |
/// no_model | error. `deep` (Test Connection): also whether the model reads pictures (`/props`; null = unknown) and
/// whether it calls tools (one tiny request).
pub async fn check(url: &str, model: &str, key: Option<&str>, deep: bool) -> Value {
    let fail = |reason: &str, models: &[String]| json!({ "available": false, "reason": reason, "url": url, "model": model, "models": models });
    if parse(url).is_none() {
        return fail(if url.is_empty() { "offline" } else { "not_local" }, &[]);
    }
    let t = Duration::from_secs(5);
    let models: Vec<String> = match request(url, "GET", "/v1/models", None, key, t).await {
        Ok((200, v)) => v["data"].as_array().map(|a| a.iter().filter_map(|m| m["id"].as_str().map(str::to_string)).collect()).unwrap_or_default(),
        Ok((401 | 403, _)) => return fail("bad_key", &[]),
        Ok((503, _)) => return fail("busy", &[]),
        Ok(_) => return fail("error", &[]),
        Err(AiError::Offline) => return fail("offline", &[]),
        Err(_) => return fail("error", &[]),
    };
    // llama-server answers /v1/models (and /health) without a key, so the key is checked on /props, which it
    // protects. Servers without /props (Ollama, LM Studio: 404) are judged by /v1/models alone.
    let props = match request(url, "GET", "/props", None, key, t).await {
        Ok((401 | 403, _)) => return fail("bad_key", &[]),
        Ok((503, _)) => return fail("busy", &[]),
        Ok((200, v)) => Some(v),
        _ => None,
    };
    if !model.is_empty() && !models.iter().any(|m| m == model) {
        return fail("no_model", &models);
    }
    let mut out = json!({ "available": true, "url": url, "model": model, "models": models });
    if deep {
        out["vision"] = props.as_ref().and_then(|v| v["modalities"]["vision"].as_bool()).map(Value::Bool).unwrap_or(Value::Null);
        let mut body = json!({
            "messages": [{ "role": "user", "content": "Call the ping tool." }],
            "tools": [{ "type": "function", "function": { "name": "ping", "description": "Answers pong.", "parameters": { "type": "object", "properties": {} } } }],
            "stream": true, "temperature": 0.0, "max_tokens": 60, "chat_template_kwargs": no_thinking(),
        });
        let use_model = if model.is_empty() { models.first().cloned().unwrap_or_default() } else { model.to_string() };
        if !use_model.is_empty() {
            body["model"] = json!(use_model);
        }
        out["tools"] = match request(url, "POST", "/v1/chat/completions", Some(&body), key, Duration::from_secs(60)).await {
            Ok((401 | 403, _)) => return fail("bad_key", &[]),
            Ok((200, v)) if v.get("error").is_none() => json!(chat_out(&v).calls.iter().any(|(n, _)| n == "ping")),
            _ => json!(false),
        };
    }
    out
}

/// Is the AI in use reachable, and is the model there? (For Settings and the letter sheet.)
pub async fn status() -> Value {
    check(&url(), &model(), key().as_deref(), false).await
}

#[cfg(test)]
mod tests {
    use super::{is_local, model_ok, normalise};
    use serde_json::json;
    #[test]
    fn only_local_addresses() {
        for ok in ["localhost", "127.0.0.1", "192.168.1.64", "10.0.0.2", "172.18.0.5", "100.68.180.126"] {
            assert!(is_local(ok), "{ok}");
        }
        for bad in ["ollama", "api.openai.com", "8.8.8.8", "100.128.0.1", "example.com", "1.1.1.1", "pc-ia", "12345"] {
            assert!(!is_local(bad), "{bad}");
        }
    }
    #[test]
    fn typed_addresses() {
        assert_eq!(normalise("100.86.97.21").as_deref(), Some("http://100.86.97.21:8081"));
        assert_eq!(normalise(" 100.86.97.21:11434 ").as_deref(), Some("http://100.86.97.21:11434"));
        assert_eq!(normalise("http://100.86.97.21:11434/").as_deref(), Some("http://100.86.97.21:11434"));
        assert_eq!(normalise("http://ollama"), None); // the old container name is no longer special
        assert_eq!(normalise("192.168.1.20:8000").as_deref(), Some("http://192.168.1.20:8000"));
        assert_eq!(normalise("pc-ia"), None);
        assert_eq!(normalise("https://100.86.97.21"), None);
        assert_eq!(normalise("8.8.8.8"), None);
        assert_eq!(normalise("http://api.openai.com"), None);
        assert_eq!(normalise("100.86.97.21/api"), None);
        assert_eq!(normalise(""), None);
    }
    #[test]
    fn sse_text_is_joined() {
        let b = "data: {\"choices\":[{\"delta\":{\"content\":\"Ol\"}}]}\n\ndata: {\"choices\":[{\"delta\":{\"reasoning_content\":\"hmm\"}}]}\n\ndata: {\"choices\":[{\"delta\":{\"content\":\"á\"},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n";
        let v = super::join_sse(b);
        assert_eq!(v["content"], "Olá");
        assert_eq!(v["finish_reason"], "stop");
    }
    #[test]
    fn sse_tool_call_fragments_are_joined() {
        let b = concat!(
            "data: {\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1\",\"function\":{\"name\":\"agenda\",\"arguments\":\"{\\\"fr\"}}]}}]}\n\n",
            "data: {\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"function\":{\"arguments\":\"om\\\":\\\"2026-12-05\\\"}\"}}]}}]}\n\n",
            "data: {\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":1,\"id\":\"c2\",\"function\":{\"name\":\"x\",\"arguments\":\"{}\"}}]},\"finish_reason\":\"tool_calls\"}]}\n\n",
            "data: [DONE]\n\n");
        let v = super::join_sse(b);
        assert_eq!(v["tool_calls"][0]["function"]["arguments"], "{\"from\":\"2026-12-05\"}");
        assert_eq!(v["tool_calls"][0]["id"], "c1");
        assert_eq!(v["tool_calls"][1]["function"]["name"], "x");
        assert_eq!(v["finish_reason"], "tool_calls");
    }
    #[test]
    fn sse_error_wins() {
        assert!(super::join_sse("{\"error\":{\"code\":503,\"message\":\"Loading model\"}}")["error"].is_object());
        assert!(super::join_sse("data: {\"choices\":[{\"delta\":{\"content\":\"x\"}}]}\n\ndata: {\"error\":{\"message\":\"boom\"}}\n\n")["error"].is_object());
        assert_eq!(super::join_sse("{\"data\":[{\"id\":\"m\"}]}")["data"][0]["id"], "m");
    }
    #[test]
    fn chunked_bodies_are_decoded() {
        assert_eq!(super::dechunk(b"5\r\nhello\r\n0\r\n\r\n"), b"hello");
        assert_eq!(super::dechunk(b"3;x=1\r\nabc\r\n2\r\nde\r\n0\r\n\r\n"), b"abcde");
    }
    #[test]
    fn default_port_is_8081() {
        assert_eq!(normalise("192.168.1.66").as_deref(), Some("http://192.168.1.66:8081"));
        assert_eq!(normalise("http://ollama"), None);
    }
    #[test]
    fn env_fallbacks() {
        let get = |k: &str| match k { "OLLAMA_URL" => Some("http://127.0.0.1:11434".to_string()), _ => None };
        assert_eq!(super::env_url_from(get), "http://127.0.0.1:11434");
        let get = |k: &str| match k { "AI_URL" => Some("192.168.1.66".to_string()), "OLLAMA_URL" => Some("http://127.0.0.1:11434".to_string()), _ => None };
        assert_eq!(super::env_url_from(get), "http://192.168.1.66:8081");
        assert_eq!(super::env_url_from(|_| None), "");
        assert_eq!(super::env_url_from(|k| (k == "OLLAMA_URL").then(|| "http://ollama:11434".to_string())), "");
        assert_eq!(super::env_model_from(|k| (k == "OLLAMA_MODEL").then(|| "gemma3:12b".to_string())), "gemma3:12b");
        assert_eq!(super::env_model_from(|_| None), "");
    }
    #[test]
    fn ask_body_json_and_images() {
        let b = super::ask_body("S", "P", &["QUJD".into(), "iVBORw0".into()], Some(&json!({"type":"object"})), super::Long::No);
        assert_eq!(b["messages"][0], json!({"role":"system","content":"S"}));
        assert_eq!(b["messages"][1]["content"][0], json!({"type":"text","text":"P"}));
        assert_eq!(b["messages"][1]["content"][1]["image_url"]["url"], "data:image/jpeg;base64,QUJD");
        assert_eq!(b["messages"][1]["content"][2]["image_url"]["url"], "data:image/png;base64,iVBORw0");
        assert_eq!(b["response_format"]["type"], "json_schema");
        assert_eq!(b["response_format"]["json_schema"]["schema"], json!({"type":"object"}));
        assert_eq!(b["max_tokens"], 700);
        assert_eq!(b["temperature"], 0.0);
        assert_eq!(b["stream"], true);
        assert_eq!(b["chat_template_kwargs"]["enable_thinking"], false);
    }
    #[test]
    fn ask_body_text() {
        let b = super::ask_body("S", "P", &[], None, super::Long::Ctx(20000));
        assert_eq!(b["max_tokens"], 2500);
        assert_eq!(b["temperature"], 0.3);
        assert_eq!(b["messages"][1]["content"], "P");
        assert!(b.get("response_format").is_none());
    }
    #[test]
    fn errors_map() {
        use super::{classify, AiError};
        assert!(matches!(classify(401, &json!({}), false), AiError::BadKey));
        assert!(matches!(classify(503, &json!({"error":{"message":"Loading model"}}), false), AiError::Busy));
        assert!(matches!(classify(400, &json!({"error":{"type":"exceed_context_size_error","message":"the request exceeds the available context size"}}), false), AiError::TooLong));
        assert!(matches!(classify(500, &json!({"error":{"message":"image input is not supported - hint: if this is unexpected, you may need to provide the mmproj"}}), true), AiError::NoVision));
        assert!(matches!(classify(500, &json!({"error":{"message":"image input is not supported"}}), false), AiError::Failed));
        assert!(matches!(classify(404, &json!({"error":{"message":"model \"x\" not found"}}), false), AiError::NoModel));
        assert!(matches!(classify(500, &json!({}), false), AiError::Failed));
    }
    #[test]
    fn messages_get_tool_ids() {
        let m = vec![json!({"role":"user","content":"q"}),
            json!({"role":"assistant","content":"","tool_calls":[{"function":{"name":"agenda","arguments":{"from":"2026-12-05"}}},{"function":{"name":"x","arguments":{}}}]}),
            json!({"role":"tool","tool_name":"agenda","name":"agenda","content":"ok"}),
            json!({"role":"tool","tool_name":"x","name":"x","content":"ok2"}),
            json!({"role":"assistant","content":"","tool_calls":[{"function":{"name":"agenda","arguments":{}}}]}),
            json!({"role":"tool","tool_name":"agenda","name":"agenda","content":"ok3"})];
        let o = super::openai_messages(&m);
        assert_eq!(o[0], json!({"role":"user","content":"q"}));
        assert_eq!(o[1]["tool_calls"][0]["id"], "call_0");
        assert_eq!(o[1]["tool_calls"][0]["type"], "function");
        assert_eq!(o[1]["tool_calls"][0]["function"]["arguments"], "{\"from\":\"2026-12-05\"}");
        assert_eq!(o[2], json!({"role":"tool","tool_call_id":"call_0","content":"ok"}));
        assert_eq!(o[3], json!({"role":"tool","tool_call_id":"call_1","content":"ok2"}));
        assert_eq!(o[4]["tool_calls"][0]["id"], "call_2");
        assert_eq!(o[5]["tool_call_id"], "call_2");
    }
    #[test]
    fn chat_out_reads_joined_sse() {
        let v = json!({"content":"","tool_calls":[{"id":"c1","function":{"name":"agenda","arguments":"{\"a\":1}"}}]});
        assert_eq!(super::chat_out(&v).calls, vec![("agenda".to_string(), json!({"a":1}))]);
        let v = json!({"content":"<tool_call>{\"name\":\"search_patients\",\"arguments\":{\"query\":\"C\"}}</tool_call>","tool_calls":[]});
        let out = super::chat_out(&v);
        assert_eq!(out.calls[0].0, "search_patients");
        assert!(out.content.is_empty());
        let v = json!({"content":"<think>x</think> Olá","tool_calls":[]});
        assert_eq!(super::chat_out(&v).content, "Olá");
    }
    #[test]
    fn sse_error_lines_and_length() {
        // Older llama-server builds send stream errors as an `error:` line.
        let b = "data: {\"choices\":[{\"delta\":{\"content\":\"x\"}}]}\n\nerror: {\"code\":400,\"message\":\"the request exceeds the available context size\",\"type\":\"exceed_context_size_error\"}\n\n";
        let v = super::join_sse(b);
        assert!(v["error"].is_object());
        assert!(matches!(super::classify(200, &v, false), super::AiError::TooLong));
        let v = super::join_sse("data: {\"choices\":[{\"delta\":{\"content\":\"cut\"},\"finish_reason\":\"length\"}]}\n\ndata: [DONE]\n\n");
        assert!(matches!(super::answer_text(&v), Err(super::AiError::TooLong)));
        let v = super::join_sse("data: {\"choices\":[{\"delta\":{\"content\":\"<think>a</think> ok\"},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n");
        assert_eq!(super::answer_text(&v).ok().as_deref(), Some("ok"));
    }
    #[test]
    fn chunked_bytes_keep_split_characters() {
        // "á" is two bytes, split across two chunks.
        let raw: &[u8] = b"2\r\nO\xc3\r\n2\r\n\xa1!\r\n0\r\n\r\n";
        assert_eq!(super::dechunk(raw), "Oá!".as_bytes());
    }
    #[test]
    fn model_names() {
        assert!(model_ok("gemma4:12b") && model_ok("qwen2.5vl:7b") && model_ok("library/llama3.1:8b"));
        assert!(!model_ok("") && !model_ok("a b") && !model_ok("x;rm"));
    }
}
