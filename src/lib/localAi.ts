// On-device AI (desktop app): chat and dictation that run on this computer, through the app's own C++ module
// (src-tauri/native, src-tauri/src/local_ai.rs). Nothing is sent to the server or anywhere else; nothing is saved.
import { useEffect, useState } from "react";
import { isTauri } from "./platform";
import type { Lang } from "./ctx";

export interface LocalStatus {
  /** The C++ module is in this build of the app. */
  built: boolean;
  /** The folder the models are read from (Settings › Local AI › Models folder). */
  models_dir: string;
  /** The person picked the folder (false: the app's own). */
  custom_dir: boolean;
  /** The folder is there and can be read. */
  dir_ok: boolean;
  /** The chat model in use, as a path inside the folder (null = none in the folder). */
  chat_model: string | null;
  chat_loaded: boolean;
  /** The speech model that comes with the app, once it's on this computer ("Whisper large-v3"); null until then. */
  stt_model: string | null;
  /** Getting it (the app fetches it once by itself; 10 Dec 2026: "make whisper come with the app"). */
  whisper: WhisperState;
  /** Every chat model found in the folder. */
  chat_models: string[];
  /** The chat model was picked by the person (false: automatic, best first). */
  chat_chosen: boolean;
  /** "metal": the Mac's graphics chip; "cpu": the processor (Windows). */
  engine: "metal" | "cpu";
}
export type ModelKind = "chat";
/** "missing": not asked for yet; "getting" / "checking": on its way (bytes done of total); "failed": why, and asking
 *  again carries on where it stopped. */
export interface WhisperState { state: "missing" | "getting" | "checking" | "ready" | "failed"; done: number; total: number; error?: "offline" | "damaged" | "disk" }
export interface LocalReply { text: string; tokens: number; model: string; seconds: number; stopped: boolean }
export interface LocalMsg { role: "system" | "user" | "assistant"; content: string }

async function core() { return import("@tauri-apps/api/core"); }

// Browser preview (no Rust): a stand-in so the UI can be clicked through. Nothing runs a model.
// `?models=empty` in the preview URL shows the first-run state (no folder chosen, nothing found).
// `?whisper=getting|failed` shows the speech model on its way / failed.
const previewEmpty = typeof location !== "undefined" && /[?&]models=empty/.test(location.search);
const previewWhisper = (typeof location !== "undefined" && location.search.match(/[?&]whisper=(\w+)/)?.[1]) || "ready";
const GB = 1024 ** 3;
const PREVIEW_WHISPER: WhisperState = previewWhisper === "getting" ? { state: "getting", done: 1.24 * GB, total: 2.88 * GB }
  : previewWhisper === "failed" ? { state: "failed", done: 0.4 * GB, total: 2.88 * GB, error: "offline" } : { state: "ready", done: 0, total: 0 };
let PREVIEW: LocalStatus = previewEmpty
  ? { built: true, models_dir: "~/Library/Application Support/app.physiopulse/models", custom_dir: false, dir_ok: false, chat_model: null, chat_loaded: false,
    stt_model: PREVIEW_WHISPER.state === "ready" ? "Whisper large-v3" : null, whisper: PREVIEW_WHISPER, chat_models: [], chat_chosen: false, engine: "metal" }
  : { built: true, models_dir: "/Users/filipe/Lotus/models", custom_dir: true, dir_ok: true, chat_model: "gemma-4-E4B-it-Q4_K_M.gguf", chat_loaded: false,
    stt_model: PREVIEW_WHISPER.state === "ready" ? "Whisper large-v3" : null, whisper: PREVIEW_WHISPER,
    chat_models: ["gemma-4-E4B-it-Q4_K_M.gguf", "qwen3.5-4b-instruct-Q4_K_M.gguf"], chat_chosen: false, engine: "metal" };
let previewStop = false;

// Everyone who shows the status (Settings, the assistant, the dictate buttons) hears about a change at once.
const watchers = new Set<(s: LocalStatus | null) => void>();
const told = (s: LocalStatus | null) => { watchers.forEach((f) => f(s)); return s; };
export function onLocalStatus(f: (s: LocalStatus | null) => void) { watchers.add(f); return () => { watchers.delete(f); }; }

export async function localStatus(): Promise<LocalStatus | null> {
  if (!isTauri) return PREVIEW;
  try { return await (await core()).invoke<LocalStatus>("local_ai_status"); } catch { return null; }
}

/** The status, kept up to date when Settings changes the folder or the models. null until known (or no module). */
export function useLocalStatus(): LocalStatus | null {
  const [s, set] = useState<LocalStatus | null>(null);
  useEffect(() => {
    let on = true;
    void localStatus().then((x) => { if (on) set(x); });
    const off = onLocalStatus(set);
    return () => { on = false; off(); };
  }, []);
  return s;
}

/** The system's folder picker; null if the person cancelled. Rejects with {code, message}. */
export async function chooseModelsFolder(): Promise<LocalStatus | null> {
  if (!isTauri) {
    PREVIEW = { ...PREVIEW, models_dir: "/Users/filipe/Lotus/models", custom_dir: true, dir_ok: true, chat_model: "gemma-4-E4B-it-Q4_K_M.gguf",
      chat_models: ["gemma-4-E4B-it-Q4_K_M.gguf", "qwen3.5-4b-instruct-Q4_K_M.gguf"] };
    return told(PREVIEW);
  }
  const s = await (await core()).invoke<LocalStatus | null>("local_ai_choose_folder");
  return s ? told(s) : null;
}

/** Back to the app's own models folder. */
export async function useDefaultModelsFolder(): Promise<LocalStatus | null> {
  if (!isTauri) { PREVIEW = { ...PREVIEW, models_dir: "~/Library/Application Support/app.physiopulse/models", custom_dir: false }; return told(PREVIEW); }
  return told(await (await core()).invoke<LocalStatus>("local_ai_default_folder"));
}

/** Which model to use; null = automatic (best first). */
export async function setLocalModel(kind: ModelKind, file: string | null): Promise<LocalStatus | null> {
  if (!isTauri) {
    PREVIEW = { ...PREVIEW, chat_model: file ?? PREVIEW.chat_models[0] ?? null, chat_chosen: !!file };
    return told(PREVIEW);
  }
  return told(await (await core()).invoke<LocalStatus>("local_ai_set_model", { kind, file }));
}

/** Opens the official download page of the recommended chat model in the browser. */
export async function getModel(kind: ModelKind) { if (isTauri) await (await core()).invoke("local_ai_get_model", { kind }); else window.open("https://huggingface.co/ggml-org/gemma-4-E4B-it-GGUF", "_blank"); }

/** Gets the speech model that comes with the app, in the background (copied from the models folder if it's there,
 *  else downloaded once and checked). Called when someone who can dictate signs in, and by Settings' Try Again.
 *  Everyone showing the status hears the progress. */
let whisperHeard = false;
export async function getWhisper(auto = false): Promise<void> {
  if (!isTauri) { if (!auto && PREVIEW.whisper.state !== "ready") { PREVIEW = { ...PREVIEW, whisper: { ...PREVIEW.whisper, state: "getting" } }; told(PREVIEW); } return; }
  if (!whisperHeard) {
    whisperHeard = true;
    const { listen } = await import("@tauri-apps/api/event");
    await listen("local-ai-whisper", () => { void localStatus().then(told); });
  }
  try { told(await (await core()).invoke<LocalStatus>("local_ai_whisper_get")); } catch { /* not in this build */ }
}

/** The file name without its folders or extension, for showing ("whisper/ggml-large-v3.bin" → "ggml-large-v3"). */
export const modelName = (path: string | null) => ((path ?? "").split("/").pop() ?? "").replace(/\.(gguf|bin)$/i, "");

/** Answers on this computer; `onPiece` gets the answer as it's written. Rejects with {code, message}. */
export async function localChat(messages: LocalMsg[], onPiece: (s: string) => void): Promise<LocalReply> {
  if (!isTauri) {
    const pt = /portugu/i.test(messages[0]?.content ?? "");
    const text = pt ? "(Pré-visualização) Aqui responderia o Gemma 4, a correr neste computador. A resposta aparece à medida que é escrita."
      : "(Preview) Gemma 4 would answer here, running on this computer. The answer appears as it is written.";
    previewStop = false;
    let out = "";
    for (const w of text.split(/(?<= )/)) { if (previewStop) break; await new Promise((r) => setTimeout(r, 60)); out += w; onPiece(w); }
    return { text: out, tokens: out.split(" ").length, model: "preview", seconds: 1, stopped: previewStop };
  }
  const { invoke, Channel } = await core();
  const ch = new Channel<string>();
  ch.onmessage = onPiece;
  return invoke<LocalReply>("local_chat", { messages, onPiece: ch });
}

export async function localChatStop() { if (isTauri) await (await core()).invoke("local_chat_stop"); else previewStop = true; }
export async function openModelsFolder() { if (isTauri) await (await core()).invoke("local_ai_open_folder"); }

// ───────── dictation: speech to text on this computer (whisper.cpp, Whisper large-v3) ─────────
// The microphone is read as 16 kHz mono float samples in memory, then given to the C++ module. Nothing is saved,
// nothing is sent anywhere.

const RATE = 16_000;
let mic: { ctx: AudioContext; stream: MediaStream; node: ScriptProcessorNode; chunks: Float32Array[] } | null = null;

export const dictating = () => mic !== null;

/** Starts listening. Throws if the microphone can't be used. */
export async function startDictation(): Promise<void> {
  if (mic) return;
  const stream = await navigator.mediaDevices.getUserMedia({ audio: { channelCount: 1, echoCancellation: true, noiseSuppression: true, autoGainControl: true } });
  const AC: typeof AudioContext = window.AudioContext ?? (window as unknown as { webkitAudioContext: typeof AudioContext }).webkitAudioContext;
  let ctx: AudioContext;
  try { ctx = new AC({ sampleRate: RATE }); } catch { ctx = new AC(); }
  const src = ctx.createMediaStreamSource(stream);
  const node = ctx.createScriptProcessor(4096, 1, 1);
  const chunks: Float32Array[] = [];
  node.onaudioprocess = (e) => { chunks.push(new Float32Array(e.inputBuffer.getChannelData(0))); };
  src.connect(node);
  const mute = ctx.createGain(); mute.gain.value = 0; node.connect(mute); mute.connect(ctx.destination);
  if (ctx.state === "suspended") await ctx.resume();
  mic = { ctx, stream, node, chunks };
}

/** Stops listening and throws the audio away. */
export function cancelDictation() {
  if (!mic) return;
  mic.node.disconnect(); mic.stream.getTracks().forEach((t) => t.stop()); void mic.ctx.close();
  mic = null;
}

/** Stops listening and transcribes what was said. `onProgress` gets 0–100. Rejects with {code, message}. */
export async function finishDictation(lang: Lang, onProgress: (pct: number) => void): Promise<string> {
  if (!mic) return "";
  const { chunks, ctx } = mic;
  const rate = ctx.sampleRate;
  cancelDictation();
  const n = chunks.reduce((a, c) => a + c.length, 0);
  let pcm = new Float32Array(n);
  let at = 0;
  for (const c of chunks) { pcm.set(c, at); at += c.length; }
  if (rate !== RATE) pcm = resample(pcm, rate, RATE);
  if (!isTauri) { // browser preview: a stand-in
    for (const p of [20, 60, 100]) { await new Promise((r) => setTimeout(r, 250)); onProgress(p); }
    return lang === "pt" ? "(Pré-visualização) O texto ditado aparece aqui." : "(Preview) The dictated text appears here.";
  }
  const { invoke } = await core();
  const { listen } = await import("@tauri-apps/api/event");
  const off = await listen<number>("local-stt-progress", (e) => onProgress(e.payload));
  try {
    return await invoke<string>("local_transcribe", new Uint8Array(pcm.buffer), { headers: { "x-lang": lang } });
  } finally { off(); }
}

export async function stopTranscribing() { if (isTauri) await (await core()).invoke("local_transcribe_stop"); }

/** Linear resampling (the microphone may refuse 16 kHz). Good enough for speech. */
function resample(x: Float32Array, from: number, to: number): Float32Array {
  const out = new Float32Array(Math.floor((x.length * to) / from));
  const step = from / to;
  for (let i = 0; i < out.length; i++) {
    const p = i * step, j = Math.floor(p), f = p - j;
    out[i] = (x[j] ?? 0) * (1 - f) + (x[j + 1] ?? x[j] ?? 0) * f;
  }
  return out;
}
