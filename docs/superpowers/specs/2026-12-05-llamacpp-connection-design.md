# Clinic AI over llama.cpp, served by Lotus — design

Date: 5 Dec 2026. Status: waiting for the owner's approval.

## Intent

The clinic server sends every AI job (letters and notes, receipt reading, monthly reports, the assistant with tools) to **Ollama** today. The owner no longer uses Ollama. They run **Lotus** (their own local-AI desktop app, `C:\Users\Filipe\Desktop\Lotus Studio\Lotus`, on the same Windows PC that is the clinic's AI computer), which runs **llama.cpp's `llama-server`** itself. The owner wants PhysioPulse to use that llama.cpp instead.

The owner first asked to run the AI on the ZimaOS server itself. That was dropped (owner: "thats fair") because the server has no usable GPU: i5-8500T, 6 cores, 16 GB DDR4 shared with the database, Intel UHD 630. A 4B model would be slow and the assistant's long prompts would take a minute or more to read.

## Goals

1. PhysioPulse's server talks to an **OpenAI-compatible** chat server (`/v1/chat/completions`, `/v1/models`), the protocol `llama-server` speaks. Owner: "make it so i can use a llama.cpp connection".
2. The protocol choice also covers the owner's "llama.cpp or ollama, etc.": Ollama, LM Studio and vLLM all serve the same `/v1` protocol.
3. **Lotus can share its llama.cpp with the clinic network**: a setting in Lotus that runs `llama-server` on a fixed port, reachable on the home network, protected by a key. (Approach 1, chosen by the owner.)
4. Every AI feature that works today keeps working: plain answers, JSON-schema answers, pictures (receipts), the assistant's tool calls, long transcripts (up to 32 K tokens), stopping when PhysioPulse gives up waiting.

## Non-goals

- Running a model on the ZimaOS server. The compose file's `ollama` service (profile `ai`) is removed.
- Keeping Ollama's native protocol (`/api/generate`, `/api/chat`, `/api/tags`, `/api/show`). One protocol only; Ollama still works through its `/v1`.
- Speech-to-text. It stays on the whisper-server address it has today (`stt.rs`). Lotus's Whisper uses a websocket protocol, which is a separate project if wanted.
- The Mac app's on-device AI ("Neste Mac"): unchanged.
- Model downloads from PhysioPulse. Lotus picks and downloads models.

## Anti-goals (would make this a failure even if it works)

- Patient data leaving the clinic, or being logged anywhere: not in PhysioPulse's logs, not in Lotus's `server.log`, not in Lotus's chat history (CLAUDE.md rule 4).
- The shared llama.cpp being reachable from the internet, or without the key.
- The key appearing in the desktop app, in API responses, in backups or in the public repo.
- Lotus's own use (chat, images on the GPU) silently breaking the clinic's AI, or the other way round, without any message saying why.

## Constraints

- Server addresses stay local-only (`ai::is_local`: loopback, private ranges, Tailscale 100.64/10), plain HTTP. HTTPS stays refused for now (no certificates on the LAN).
- Roles enforced on the server: only the owner sees and changes AI settings (rule 3).
- `llama-server` serves **one model** with a **fixed context** chosen at start (`-c`), and serves requests one at a time with `-np 1`. It can't change context per request the way Ollama's `num_ctx` did.
- Lotus starts `llama-server` today with `--host 127.0.0.1`, a random port, `-c` 8 K–64 K, `-np 1`, `--alias <model id>`, `--jinja`, `--mmproj` when the model has one, `--reasoning-format deepseek` when available (`core/src/engines/manager.ts`, `startChat`).
- The Windows firewall must allow the chosen port from the LAN.
- The desktop app change ends in a release (rule 9); the server change ships through the server installer; Lotus has its own release process.

## Approaches considered

1. **Lotus shares its llama.cpp on the network (chosen by the owner).** PhysioPulse speaks the OpenAI protocol; Lotus gains "Share with my network". One model on the GPU, used by Lotus and the clinic. Lotus must be running (it can start with Windows). Changing Lotus's chat model affects the clinic unless the shared model is pinned.
2. **A separate `llama-server` just for the clinic**, started at Windows login, reusing Lotus's model files. No Lotus change, but two models compete for the graphics card's memory when Lotus is also chatting.
3. **Talk to Lotus's background core (lotusd).** Ruled out: it listens only on 127.0.0.1 and answers only Lotus's windows, with a new random key each run.

## Design

### PhysioPulse server (`server/src/ai.rs` and callers)

- Replace the Ollama calls with OpenAI-protocol calls:
  - `ask` → `POST /v1/chat/completions` with `messages: [system, user]`, `temperature`, `max_tokens` (today's `num_predict` caps: 700 for JSON, 2500 for text), `stream: true` (so closing the connection on timeout stops generation, as today).
  - JSON answers → `response_format: { type: "json_schema", json_schema: { name, schema, strict: true } }`.
  - Pictures → user content parts `{ type: "image_url", image_url: { url: "data:image/…;base64,…" } }`. A model without a vision projector → `NoVision`.
  - Thinking off (today's `think: false`) → `chat_template_kwargs: { enable_thinking: false }`; keep stripping `</think>` and ignore `reasoning_content`.
  - `chat` (assistant) → same endpoint with `tools` (OpenAI function format; today's format is already that shape). Messages need converting: assistant `tool_calls` get an `id` and `arguments` as a JSON string; tool results use `{role: "tool", tool_call_id, content}` instead of `tool_name`. Keep the "call written as text" fallback.
  - Streaming answers arrive as Server-Sent Events (`data: {…}` lines, `data: [DONE]`). `merge_stream` joins `choices[0].delta.content` and `delta.tool_calls` pieces (tool-call arguments arrive in fragments keyed by `index`).
  - `check` → `GET /v1/models`: reachable, key accepted (401 → new reason `bad_key`), and which model is loaded. There is no "model not downloaded" state any more: the model is whatever the server has loaded.
- **Key**: optional bearer key sent as `Authorization: Bearer …`. Stored in `clinic` encrypted with `SECRET_KEY` (same as the two-step secrets, `secret.rs`); env fallback `AI_API_KEY`. Never returned by any route; settings return only `key_set: true/false`.
- **Model setting**: becomes optional. Empty = use the first model `/v1/models` lists (llama-server lists one). The separate "assistant model" setting is dropped (one server, one model); the column stays unused rather than migrated away.
- **Context**: PhysioPulse can't choose it. Long jobs ask for up to 32 K; if the server's context is smaller, llama-server answers an error that becomes a clear message ("the AI's context is too small for this transcript; raise it in Lotus").
- Env names: `AI_URL`, `AI_MODEL`, `AI_API_KEY`; `OLLAMA_URL` / `OLLAMA_MODEL` still read as fallbacks so an existing `.env` keeps working. The default address goes away (no `ollama` container): not set up = AI offline.
- Error messages that say "Ollama" now say "the AI computer" (both languages, through `i18n.rs` / `L()`).

### PhysioPulse desktop app (Settings › Local AI)

- Fields: **Address** (e.g. `192.168.1.66:8081`), **Key** (secure field; shows "Set" with a Change button once saved), **Model** (optional, picker filled from `/v1/models`), **Test Connection**. The assistant-model picker goes. Copy says "llama.cpp, Lotus, Ollama or any OpenAI-compatible server on the clinic network".
- Foco look and Apple HIG (rule 1), bilingual (rule 2). Light and dark screenshots before release.

### Lotus ("Share with my network")

- Settings → Engines (or wherever the chat engine lives): a switch **Share chat with my network**, with:
  - the **model to share** (default: the current chat model),
  - **port** (default 8081),
  - **key**: generated once (32 random bytes, shown with Copy, can be regenerated),
  - **context** (default 32 K, the most PhysioPulse asks for).
- While on, Lotus keeps `llama-server` running with that model: `--host 0.0.0.0 --port <port> --api-key <key>` plus today's flags. It starts when lotusd starts (so "Start with Windows" covers the clinic) and restarts if it exits.
- Lotus's own Chat uses the same running server when its model is the shared one.
- **When Lotus wants a different chat model, or needs the GPU for images: see "Decided by the owner" below.**
- No prompt content in `server.log`: never pass `--verbose` / `-lv` high, and check what default llama-server logging prints.
- Firewall: Lotus explains that Windows will ask to allow the port, or adds the rule (needs admin once).

## Decided by the owner: the clinic comes first

When Lotus needs the graphics card while sharing is on, the clinic wins (owner, 5 Dec 2026):
- While sharing is on, Lotus's Chat, Work and Tasks use **only the shared model**; other chat models can't be picked (shown with a note saying why) until sharing is turned off. A request that would restart `llama-server` with a bigger context than the shared one is capped at the shared context instead.
- **Making images asks first**: "This pauses the clinic's AI until the images are done." If the person agrees, Lotus stops the shared server, runs the image job, and starts the shared server again right after (also if the job fails or is cancelled). While paused, PhysioPulse shows "The AI computer is busy" (a new `busy` reason, told apart from `offline` by Lotus answering 503 on the shared port, or by the connection being refused while Lotus says paused; builder's choice).
- Nothing in Lotus stops the shared server silently.

## Calls Claude made (owner to check)

- **Both halves are in scope, PhysioPulse first.** The PhysioPulse change works with any `llama-server --api-key`, so it ships and is tested first; the Lotus change follows, built in the Lotus repo on the owner's PC (through Remote Control or the device folder), with Lotus's own release.
- **One model for every job.** The shared model must handle tools, JSON and pictures. Recommended: a Gemma 4 build with its vision projector (the clinic already uses Gemma 4 for letters and notes). Test Connection warns when the model has no vision (receipts) and when a tool-call test fails (assistant), instead of keeping a second model setting.
- **Requests queue, one at a time (`-np 1`, 32 K context).** PhysioPulse's timeouts include time spent waiting; clinic jobs don't jump ahead of Lotus's chat. If waiting becomes a problem in practice, revisit with `-np 2`.

## Left to the builder

- Whether the raw HTTP/1.0 client in `ai.rs` works with llama-server's streaming, or needs HTTP/1.1 with `Connection: close`.
- Exact Lotus settings placement and wording, following Lotus's own conventions.
- Tests: unit tests for SSE joining (text and fragmented tool calls), message conversion and key handling; `server/tests/e2e.py` against a stand-in OpenAI-compatible server; a real run against Lotus on the PC.
- Updating `claude/ARCHITECTURE.md`, `STATUS.md`, `DECISIONS.md`, `SECURITY.md` and the installer's `.env` template.
