# Clinic AI over llama.cpp (PhysioPulse side) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** The clinic server talks to any OpenAI-compatible chat server (llama.cpp's `llama-server`, Lotus's shared server, Ollama's `/v1`) with an optional key, instead of Ollama's native protocol.

**Architecture:** `server/src/ai.rs` keeps its public functions (`generate`, `generate_long`, `generate_json`, `generate_json_long`, `chat`, `check`, `status`) and swaps their insides to `/v1/chat/completions` and `/v1/models`, streamed as Server-Sent Events. Callers keep passing Ollama-shaped messages; `ai.rs` converts them. Settings gain a sealed key; the assistant-model setting goes away.

**Tech Stack:** Rust (axum, sqlx, tokio raw sockets), PostgreSQL migrations, Python e2e tests with `http.server` stand-ins, React/TypeScript (Tauri desktop app).

**Spec:** `docs/superpowers/specs/2026-12-05-llamacpp-connection-design.md`

**Scope:** PhysioPulse only. The Lotus "Share with my network" half gets its own plan, written in the Lotus repo on the owner's PC after this ships (the spec: "PhysioPulse first").

## Global Constraints

- Addresses stay local-only (`ai::is_local`: `localhost`, loopback, private IPv4, Tailscale 100.64.0.0/10), plain `http://` only. The `ollama` host name is no longer special.
- Default port when none is typed: **8081** (Lotus's shared default). Speech-to-text (`stt.rs`, port 8178) is unchanged.
- Context: long jobs ask for up to **32768** tokens; normal jobs 8192. Caps: `max_tokens` **700** for JSON answers, **2500** for text, **900** for assistant steps. Temperatures: 0.0 for JSON and assistant, 0.3 for text. Timeouts: 300 s normal, 600 s long, 240 s per assistant step, 5 s for checks.
- The key is never logged, never returned by any route, never in the desktop app after saving; stored with `secret::seal`, read with `secret::open`. Env fallback `AI_API_KEY`.
- Env names `AI_URL`, `AI_MODEL`, `AI_API_KEY`; `OLLAMA_URL` / `OLLAMA_MODEL` read as fallbacks. No default address: unset = offline.
- No prompt, answer or patient data in any log (CLAUDE.md rule 4). Only the owner reads or changes AI settings (rule 3).
- Every user-facing string through `L("Português", "English")`; pt-PT default; English buttons in Title Case. Foco look, Apple HIG (rule 1).
- Done means: `cargo test`, `cargo clippy` clean, `npx tsc --noEmit`, the AI e2e files pass, light and dark screenshots, `claude/STATUS.md` + `DECISIONS.md` updated, release (rule 9).

## Review Focus

1. **Tool-call arguments split across many SSE chunks** (llama-server streams them in fragments keyed by `index`): the joined call must equal the unsplit one. Pinned in Task 2.
2. **A key that is wrong or missing** while the address is right: the owner must see "the key was refused", not "can't reach". Pinned in Task 4 (`bad_key`) and Task 5 (e2e).
3. **Server busy or loading** (llama-server answers 503 while loading; Lotus paused for images): "The AI computer is busy", not "offline". Pinned in Task 3 and Task 5.
4. **A transcript longer than the server's context** (`-c` too small): a clear "context too small" message, not "the AI failed". Pinned in Task 3.
5. **An existing install with `ai_url` = `http://ollama:11434` or a saved assistant model**: start-up must not crash and must treat the old address as invalid (offline), and the assistant must use the main model. Pinned in Task 1.

---

### Task 1: Settings storage, key and env fallbacks

**Files:**
- Create: `server/migrations/0025_ai_key.sql`
- Modify: `server/src/ai.rs` (state, `env_*`, `load`, `normalise`, `is_local`, tests)
- Modify: `server/docker-compose.yml` (remove `ollama` service; env `AI_URL`, `AI_MODEL`, `AI_API_KEY`), `server/make-installer.sh` (same names in the `.env` template, if it writes AI lines)

**Interfaces:**
- Produces: `ai::url() -> String` ("" when unset), `ai::model() -> String` ("" = first served model), `ai::key() -> Option<String>`, `ai::set_chosen(url: Option<String>, model: Option<String>)`, `ai::set_key(k: Option<String>)`, `ai::key_set() -> bool`, `ai::normalise(input) -> Option<String>` (default port 8081). Removed: `assistant_model`, `assistant_model_chosen`, `set_assistant_model`.

- [ ] **Step 1: Write failing unit tests in `ai.rs`**

```rust
#[test] fn default_port_is_8081() {
    assert_eq!(normalise("192.168.1.66").as_deref(), Some("http://192.168.1.66:8081"));
    assert_eq!(normalise("http://ollama"), None); // no longer special
}
#[test] fn env_fallbacks() { // run with env set in-test via a helper that takes a lookup fn
    let get = |k: &str| match k { "OLLAMA_URL" => Some("http://127.0.0.1:11434".into()), _ => None };
    assert_eq!(env_url_from(get), "http://127.0.0.1:11434");
    let get = |k: &str| match k { "AI_URL" => Some("192.168.1.66".into()), "OLLAMA_URL" => Some("http://127.0.0.1:11434".into()), _ => None };
    assert_eq!(env_url_from(get), "http://192.168.1.66:8081");
    assert_eq!(env_url_from(|_| None), "");
}
```

- [ ] **Step 2: Run** `cd server && cargo test --lib ai::` — Expected: FAIL (`env_url_from` missing, port 11434).
- [ ] **Step 3: Implement.** `env_url_from(get: impl Fn(&str) -> Option<String>) -> String` (AI_URL, else OLLAMA_URL, normalised, else ""); same shape for model (AI_MODEL, else OLLAMA_MODEL, else ""). Migration: `ALTER TABLE clinic ADD COLUMN ai_key text;` (sealed value). `load` reads `ai_url, ai_model, ai_key`; drops invalid URLs (so `http://ollama:11434` becomes unset) and keys that fail `secret::open` (warn without the value). Remove `ASSISTANT` state and the `ollama` host case in `is_local`.
- [ ] **Step 4: Run** `cargo test --lib ai::` — Expected: PASS. `cargo build` fails at the removed assistant-model callers: leave those for Task 4/5 by temporarily making callers use `ai::model()` (agent.rs line ~913).
- [ ] **Step 5: Commit** `git commit -m "AI settings: key, AI_* env names, no Ollama defaults"`

### Task 2: OpenAI-style streaming client

**Files:**
- Modify: `server/src/ai.rs` (`request`, replace `merge_stream` with `join_sse`)

**Interfaces:**
- Produces: `async fn request(url: &str, method: &str, path: &str, body: Option<&Value>, timeout: Duration) -> Result<(u16, Value), AiError>` — sends `HTTP/1.1` with `Connection: close`, `Authorization: Bearer <key>` when `ai::key()` is set (an explicit `key: Option<&str>` parameter is added for tests of unsaved settings); handles `Transfer-Encoding: chunked`. `fn join_sse(body: &str) -> Value` → `{ "content": String, "tool_calls": [{id, function:{name, arguments(String)}}], "finish_reason": String }`, or the JSON error object if the body is one (`{"error":{…}}`), or the parsed body if it isn't SSE (`/v1/models`).

- [ ] **Step 1: Write failing tests**

```rust
#[test] fn sse_text_is_joined() {
    let b = "data: {\"choices\":[{\"delta\":{\"content\":\"Ol\"}}]}\n\ndata: {\"choices\":[{\"delta\":{\"content\":\"á\"},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n";
    let v = join_sse(b); assert_eq!(v["content"], "Olá"); assert_eq!(v["finish_reason"], "stop");
}
#[test] fn sse_tool_call_fragments_are_joined() {
    let b = concat!(
      "data: {\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1\",\"function\":{\"name\":\"agenda\",\"arguments\":\"{\\\"fr\"}}]}}]}\n\n",
      "data: {\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"function\":{\"arguments\":\"om\\\":\\\"2026-12-05\\\"}\"}}]}}]}\n\n",
      "data: {\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":1,\"id\":\"c2\",\"function\":{\"name\":\"x\",\"arguments\":\"{}\"}}]},\"finish_reason\":\"tool_calls\"}]}\n\n",
      "data: [DONE]\n\n");
    let v = join_sse(b);
    assert_eq!(v["tool_calls"][0]["function"]["arguments"], "{\"from\":\"2026-12-05\"}");
    assert_eq!(v["tool_calls"][0]["id"], "c1"); assert_eq!(v["tool_calls"][1]["function"]["name"], "x");
}
#[test] fn sse_error_wins() { assert!(join_sse("{\"error\":{\"code\":503,\"message\":\"Loading model\"}}")["error"].is_object()); }
#[test] fn chunked_bodies_are_decoded() { assert_eq!(dechunk("5\r\nhello\r\n0\r\n\r\n"), "hello"); }
```

- [ ] **Step 2: Run** `cargo test --lib ai::` — Expected: FAIL.
- [ ] **Step 3: Implement** `join_sse`, `dechunk(body: &str) -> String`, and the HTTP/1.1 request. `reasoning_content` deltas are ignored.
- [ ] **Step 4: Run** — Expected: PASS.
- [ ] **Step 5: Commit** `"AI client: HTTP/1.1, bearer key, SSE joining"`

### Task 3: Plain and JSON answers over `/v1/chat/completions`

**Files:**
- Modify: `server/src/ai.rs` (`ask`, `AiError`, new `app_error`)
- Modify: `server/src/routes/assist.rs:35-42`, `server/src/routes/assistant.rs:47-53`, `server/src/routes/letters.rs:616-622` (use `ai::app_error`)
- Modify: `src/lib/api.ts:60-61` (+ new codes)

**Interfaces:**
- Produces: `AiError::{Offline, NoModel, Failed, NoVision, BadKey, Busy, TooLong}`; `pub fn app_error(e: AiError, failed: &'static str) -> AppError` with codes `ai_offline`, `ai_no_model`, `ai_failed`, `ai_no_vision`, `ai_bad_key`, `ai_busy`, `ai_too_long`; `fn ask_body(system, prompt, images, schema, long) -> Value` (pure, for tests).

- [ ] **Step 1: Write failing tests**

```rust
#[test] fn ask_body_json_and_images() {
    let b = ask_body("S", "P", &["QUJD".into()], Some(&json!({"type":"object"})), Long::No);
    assert_eq!(b["messages"][0], json!({"role":"system","content":"S"}));
    assert_eq!(b["messages"][1]["content"][1]["image_url"]["url"], "data:image/jpeg;base64,QUJD");
    assert_eq!(b["response_format"]["type"], "json_schema");
    assert_eq!(b["response_format"]["json_schema"]["schema"], json!({"type":"object"}));
    assert_eq!(b["max_tokens"], 700); assert_eq!(b["temperature"], 0.0); assert_eq!(b["stream"], true);
    assert_eq!(b["chat_template_kwargs"]["enable_thinking"], false);
}
#[test] fn ask_body_text() { let b = ask_body("S","P",&[],None,Long::Ctx(20000)); assert_eq!(b["max_tokens"], 2500); assert_eq!(b["messages"][1]["content"], "P"); assert!(b.get("response_format").is_none()); }
#[test] fn errors_map() {
    assert!(matches!(classify(401, &json!({})), AiError::BadKey));
    assert!(matches!(classify(503, &json!({"error":{"message":"Loading model"}})), AiError::Busy));
    assert!(matches!(classify(400, &json!({"error":{"type":"exceed_context_size_error","message":"the request exceeds the available context size"}})), AiError::TooLong));
    assert!(matches!(classify_images(500, &json!({"error":{"message":"image input is not supported - hint: if this is unexpected, you may need to provide the mmproj"}})), AiError::NoVision));
    assert!(matches!(classify(404, &json!({"error":{"message":"model not found"}})), AiError::NoModel));
}
```

- [ ] **Step 2: Run** — Expected: FAIL.
- [ ] **Step 3: Implement.** `model` field = `ai::model()` when set, else omitted (llama-server ignores it; Ollama needs it, so Test Connection fills it from `/v1/models`). Image MIME from the base64 prefix (`/9j/` jpeg, `iVBOR` png, `UklGR` webp). The `Long::Ctx` value no longer goes in the body (server's context is fixed); it only sets the timeout. Keep stripping `</think>` and the fenced-JSON tolerance. `app_error` messages (English, server side): offline "Can’t reach the AI computer. Check it’s on, the AI server is running, and its address in Settings › Local AI."; bad key "The AI computer refused the key. Check the key in Settings › Local AI."; busy "The AI computer is busy. Try again in a moment."; too long "This is too long for the AI’s context. Raise the context on the AI computer (32K or more)."; no vision "The AI model can’t read pictures. Use a model with its vision file, or type the details." `api.ts` gets the pt/en pairs for all seven codes, with "Ollama" removed.
- [ ] **Step 4: Run** `cargo test --lib` — Expected: PASS.
- [ ] **Step 5: Commit** `"AI: answers over /v1/chat/completions, clearer errors"`

### Task 4: Assistant tool calls and the connection check

**Files:**
- Modify: `server/src/ai.rs` (`chat`, `chat_out`, `check`, `status`)
- Modify: `server/src/routes/agent.rs:913-930` (use `ai::model()`; drop `ChatError::NoTools` special case only if unused)

**Interfaces:**
- Consumes: `request`, `join_sse` (Task 2), `classify` (Task 3).
- Produces: `fn openai_messages(m: &[Value]) -> Vec<Value>` — assistant `tool_calls` get ids `call_<n>` (n counts across the conversation) and `arguments` serialised to a string; each following `{role:"tool", tool_name, content}` becomes `{role:"tool", tool_call_id:"call_<n>", content}` in order. `pub async fn check(url: &str, model: &str, key: Option<&str>, deep: bool) -> Value` → `{available, url, model, models, reason?, vision?, tools?}`; reasons `not_local | offline | bad_key | busy | no_model | error`. `deep` (Test Connection only) also reads `GET /props` → `modalities.vision` (absent = `null`) and sends one tiny tool request (`tools:[{type:"function",function:{name:"ping",parameters:{type:"object",properties:{}}}}]`, user "Call ping.") → `tools: true` if a call to `ping` comes back.

- [ ] **Step 1: Write failing tests**

```rust
#[test] fn messages_get_tool_ids() {
    let m = vec![json!({"role":"user","content":"q"}),
      json!({"role":"assistant","content":"","tool_calls":[{"function":{"name":"agenda","arguments":{"from":"2026-12-05"}}}]}),
      json!({"role":"tool","tool_name":"agenda","name":"agenda","content":"ok"})];
    let o = openai_messages(&m);
    assert_eq!(o[1]["tool_calls"][0]["id"], "call_0"); assert_eq!(o[1]["tool_calls"][0]["type"], "function");
    assert_eq!(o[1]["tool_calls"][0]["function"]["arguments"], "{\"from\":\"2026-12-05\"}");
    assert_eq!(o[2], json!({"role":"tool","tool_call_id":"call_0","content":"ok"}));
}
#[test] fn chat_out_reads_joined_sse() {
    let v = json!({"content":"","tool_calls":[{"id":"c1","function":{"name":"agenda","arguments":"{\"a\":1}"}}]});
    assert_eq!(chat_out(&v).calls, vec![("agenda".to_string(), json!({"a":1}))]);
    let v = json!({"content":"<tool_call>{\"name\":\"search_patients\",\"arguments\":{\"query\":\"C\"}}</tool_call>","tool_calls":[]});
    assert_eq!(chat_out(&v).calls[0].0, "search_patients");
}
```

Keep the existing `model_names`, `only_local_addresses` tests (updated for no `ollama`); delete the Ollama-shaped `streamed_answers_are_joined` / `chat_answers_are_joined`.

- [ ] **Step 2: Run** — Expected: FAIL.
- [ ] **Step 3: Implement** `chat` (body: `messages: openai_messages(..)`, `tools`, `stream`, temperature 0.0, `max_tokens` 900, thinking off), `chat_out`, `check` (`GET /v1/models` → `data[].id`; 401 → `bad_key`; 503 → `busy`; a chosen model not in the list → `no_model`), `status()` = `check(&url(), &model(), key().as_deref(), false)`.
- [ ] **Step 4: Run** `cargo test --lib && cargo clippy -- -D warnings` — Expected: PASS, no warnings.
- [ ] **Step 5: Commit** `"AI: assistant tools and connection check over the OpenAI protocol"`

### Task 5: Settings routes and the AI e2e tests

**Files:**
- Create: `server/tests/fake_llama.py` — one OpenAI-compatible stand-in: `start(port, models, script, key=None, vision=True, status=200) -> Fake` (`.seen`: list of `(method, path, body)`; `.headers`: list of lower-cased header dicts) serving `/v1/models`, `/props`, `/v1/chat/completions` (SSE; `script(body)` returns `{"content": …}` or `{"tool_calls": […]}`; answers 401 when `key` is set and the bearer differs; answers `status` (e.g. 503) when set).
- Modify: `server/src/routes/letters.rs:625-745` (`ai_status`, `ai_settings`, `AiSettingsReq`, `ai_test`, `put_ai_settings`; remove `assistant_status`)
- Modify: `server/tests/e2e_ai.py`, `e2e_agent.py`, `e2e_agent_docs.py`, `e2e_agent_money.py`, `e2e_agenda.py`, `e2e_letters.py`, `e2e_phase4.py` (use `fake_llama`; servers started with `AI_URL=…` instead of `OLLAMA_URL`)

**Interfaces:**
- Consumes: `check` (Task 4), `set_key`/`key_set` (Task 1).
- Produces: `GET /ai/settings` → `{url, model, key_set, url_in_app, model_in_app, server_url, server_model, server_key_set, speech_url, speech_url_in_app, server_speech_url}` (never the key). `PUT /ai/settings` body `{url?, model?, key?, speech_url?}`: `key` absent = unchanged, `""` = remove, otherwise sealed and saved; returns `status` + `speech`. `POST /ai/test` body `{url?, model?, key?}` → `check(.., deep=true)`; `key` absent = the saved key. Audit detail stays `"<url> · <model>"` plus `" · key changed"` when a key was sent: never the key.

- [ ] **Step 1: Write the failing e2e checks** in `e2e_ai.py` (keep its role and bad-address checks, retargeted to `fake_llama` on 11999/11998):

```python
on_pc = fake_llama.start(11998, ['gemma-4-e4b'], lambda b: {'content': 'Rascunho do PC da IA.'}, key='s3cret')
t = call('POST','/ai/test',owner,{'url':'127.0.0.1:11998'}).json(); ok(t['reason']=='bad_key','a missing key is told apart from offline')
t = call('POST','/ai/test',owner,{'url':'127.0.0.1:11998','key':'s3cret'}).json(); ok(t['available'] and t['models']==['gemma-4-e4b'] and t['vision'] is True and t['tools'] is True,'test reports model, vision and tools')
r = call('PUT','/ai/settings',owner,{'url':'127.0.0.1:11998','key':'s3cret'}); ok(r.status_code==200 and call('GET','/ai/settings',owner).json()['key_set'],'key saved')
ok('s3cret' not in call('GET','/ai/settings',owner).text and 's3cret' not in r.text,'no route returns the key')
ok(any(h.get('authorization')=='Bearer s3cret' for h in on_pc.headers),'the key is sent as a bearer token')
if PSQL: ok('s3cret' not in sql("SELECT coalesce(ai_key,'') FROM clinic") and sql("SELECT ai_key FROM clinic").startswith('v1:'),'stored sealed')
if PSQL: ok(sql("SELECT count(*) FROM access_log WHERE detail LIKE '%s3cret%'")=='0','key never in the access log')
busy = fake_llama.start(11996, ['m'], lambda b: {'content':'x'}, status=503)
ok(call('POST','/ai/test',owner,{'url':'127.0.0.1:11996'}).json()['reason']=='busy','busy is told apart from offline')
```

(Use the access-log table and column names the file already uses.) `on_pc.seen` replaces the old `seen` lists. Then a letter draft through the saved settings returns "Rascunho do PC da IA." with `<think>` stripped, and a receipt read against `fake_llama.start(…, vision=False)` that answers the mmproj error returns `ai_no_vision`.

- [ ] **Step 2: Run** with the server started as in the file's header (`AI_URL=http://127.0.0.1:11999`, empty DB): `PSQL_URL=… python3 server/tests/e2e_ai.py` — Expected: FAIL lines for the new checks.
- [ ] **Step 3: Implement** the routes (key via `secret::seal`; `server_key_set` = `AI_API_KEY` present).
- [ ] **Step 4: Port the other six e2e files** to `fake_llama` (their scripted answers stay the same; tool calls become OpenAI-shaped; assistant-model checks in `e2e_agent.py:263-272` are removed). Run each — Expected: no FAIL lines. Also run `server/tests/e2e.py`.
- [ ] **Step 5: Commit** `"AI settings: key, deep test; e2e on an OpenAI-compatible stand-in"`

### Task 6: Settings › Local AI in the desktop app

**Files:**
- Modify: `src/pages/Settings.tsx:905-1100` (AI section: remove the assistant-model card at ~913-945; rewrite the address card at ~1013-1080)
- Modify: `src/lib/preview.ts:~520-560` (browser-preview stand-in for `/ai/settings`, `/ai/test`: key_set, bad_key, vision/tools)
- Modify: `src/components/Recording.tsx:116` and the speech card copy at `Settings.tsx:~999` (no "Ollama")

**Interfaces:**
- Consumes: the Task 5 routes and fields.

- [ ] **Step 1: Build the card.** Fields: **Endereço / Address** (placeholder `192.168.1.66:8081`), **Chave / Key** (`type="password"`, `autoComplete="off"`; when `key_set`, show "Definida / Set" with a **Alterar / Change** button and **Remover / Remove**), **Modelo / Model** (optional select filled from the test's `models`, first option "O que estiver carregado / Whatever Is Loaded"), buttons **Testar ligação / Test Connection** and **Guardar / Save**. Intro copy: "A IA corre num computador da clínica: llama.cpp, Lotus, Ollama ou outro servidor compatível com OpenAI. Nada sai da clínica." / "The AI runs on a computer in the clinic: llama.cpp, Lotus, Ollama or another OpenAI-compatible server. Nothing leaves the clinic." Result lines for each reason (offline, bad_key, busy, no_model, not_local, error), plus warnings when `vision === false` ("Este modelo não lê imagens: a leitura de recibos não vai funcionar." / "This model can’t read pictures: reading receipts won’t work.") and `tools === false` ("Este modelo não usa ferramentas: o assistente não vai funcionar." / "This model can’t use tools: the assistant won’t work.").
- [ ] **Step 2: Run** `npx tsc --noEmit` — Expected: no errors.
- [ ] **Step 3: Screenshot** Settings › Local AI in the browser preview, light and dark, in each state (not set up, key set + available, bad key, no vision). Check against `claude/DESIGN.md` and the Foco style (grouped inset list, native controls, no colour blocks).
- [ ] **Step 4: Commit** `"Settings › Local AI: llama.cpp/OpenAI-compatible server with a key"`

### Task 7: Docs and release

**Files:**
- Modify: `claude/ARCHITECTURE.md` (diagram line 13 and env list ~498), `claude/SECURITY.md` (the key: sealed, LAN-only plain HTTP, bearer), `claude/DECISIONS.md` (5 Dec 2026: llama.cpp via Lotus, clinic first, one model, Ollama native dropped), `claude/STATUS.md`, `claude/LOCAL_AI.md` (one line: the clinic AI is now OpenAI-protocol), server `.env` docs
- Create: `claude/releases/v0.22.0.md`

- [ ] **Step 1: Update the docs** listed above.
- [ ] **Step 2: Full check** `cd server && cargo test && cargo clippy -- -D warnings`, `npx tsc --noEmit`, `npm run build`, the AI e2e files — Expected: all pass.
- [ ] **Step 3: Release** v0.22.0 (minor: new connection type, settings change) following `claude/RELEASING.md`, and rebuild the server installer (`server/make-installer.sh`) so the ZimaOS server gets the new `ai.rs`. Tell the owner the server needs updating before the app's new settings card works.
- [ ] **Step 4: Commit** `"Docs and release notes: clinic AI over llama.cpp"`
