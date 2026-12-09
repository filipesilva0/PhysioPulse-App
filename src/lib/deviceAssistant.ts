// The assistant with the model on this computer (8 Dec 2026). Owner: the app has llama.cpp built in, and "the
// assistant should be able to easily fetch any and all available info in this app". So it is the same assistant as
// the clinic's (server/src/routes/agent.rs): the same brief, the same tools, the same rules. Only the model runs
// here: the loop that `agent::ask` runs on the server runs in this file instead, and each tool the model picks runs
// on the server as this person (role checks, access log and Apply for changes all unchanged).
//
// Nothing the model writes is sent anywhere except the tool calls; nothing is saved on this computer.
import { api, isErr } from "./api";
import { isTauri } from "./platform";
import type { Lang } from "./ctx";

type Row = [string, string, string];
export interface Change { id: string; skill: string; rows: Row[]; warnings: string[]; status: "pending" | "applied" | "cancelled" | "undone"; undoable?: boolean }
export interface Item { id?: string; when: string; title: string; sub: string; status?: string; patient_id?: string | null }
export interface Choice { label: string; send: string }
/** Same shape as the clinic assistant's answer (POST /ai/assistant). */
export interface Reply { reply: string; change: Change | null; rows: Row[] | null; list?: Item[] | null; choices?: Choice[] | null; model: string; steps?: string[]; memo?: string }
export interface Turn { who: "me" | "bot"; text: string; memo: string }

interface ToolCall { name: string; arguments: string }
interface ModelOut { content: string; tool_calls: ToolCall[]; tokens: number; model: string; seconds: number; stopped: boolean }
type ToolOut =
  | { kind: "read"; text: string; step: string; list?: Item[] | null; memo: string }
  | { kind: "retry"; text: string }
  | { kind: "ask"; text: string; list?: Item[] | null; choices?: Choice[] | null }
  | { kind: "change"; change: Change; memo: string }
  | { kind: "done"; reply: Reply };

type Msg = Record<string, unknown>;

async function model(messages: Msg[], tools: unknown, onPiece: (s: string) => void, maxTokens?: number): Promise<ModelOut> {
  const { invoke, Channel } = await import("@tauri-apps/api/core");
  const ch = new Channel<string>();
  ch.onmessage = onPiece;
  return invoke<ModelOut>("local_chat_tools", { messages, tools, maxTokens: maxTokens ?? null, onPiece: ch });
}

let warmed = "";
/**
 * Reads the brief and the tools into the model while the person is still typing (opening the assistant), so the
 * first question doesn't wait for it: about 10 K tokens, half a minute on a Mac and longer on a Windows processor.
 * Once a day per person and language (the brief has today's calendar); quiet if anything is missing.
 */
export async function warmOnDevice(who: string, lang: Lang) {
  const key = `${who}|${lang}|${new Date().toLocaleDateString("sv-SE")}`;
  if (!isTauri || warmed === key) return;
  warmed = key;
  try {
    const brief = await api<{ system: string; tools: unknown[] }>("POST", "/ai/assistant/brief", { lang, warm: true }, { quiet: true });
    await model([{ role: "system", content: brief.system }, { role: "user", content: "." }], brief.tools, () => {}, 1);
  } catch { warmed = ""; }
}

const cut = (s: string, n: number) => (s.length > n ? `${s.slice(0, n)}…` : s);
const say = (lang: Lang, pt: string, en: string) => (lang === "en" ? en : pt);

/** The server has no tools for this computer's model yet (it is older than 0.28.0). */
export const OLD_SERVER = "old_server";

/**
 * One question to the assistant, answered by this computer's model with the clinic's tools.
 * `onLive` gets what to show while it works: the steps so far and the text being written. Rejects with {code} from
 * the model (no_model, load_failed, too_long, busy, failed) or OLD_SERVER.
 */
export async function askOnDevice(message: string, history: Turn[], lang: Lang, onLive: (steps: string[], text: string) => void): Promise<Reply> {
  if (!isTauri) throw { status: 0, code: OLD_SERVER, message: "preview" };
  let brief: { system: string; tools: unknown[]; max_rounds?: number };
  try {
    brief = await api("POST", "/ai/assistant/brief", { lang }, { quiet: true });
  } catch (e) {
    if (isErr(e) && (e.status === 404 || e.status === 405)) throw { status: 404, code: OLD_SERVER, message: e.message };
    throw e;
  }
  const messages: Msg[] = [{ role: "system", content: brief.system }];
  for (const t of history.slice(-8)) {
    messages.push({ role: t.who === "me" ? "user" : "assistant", content: cut(t.text, 600) });
    if (t.who === "bot" && t.memo.trim()) messages.push({ role: "system", content: `What you looked up for that answer:\n${cut(t.memo, 1500)}` });
  }
  messages.push({ role: "user", content: cut(message, 1000) });

  const steps: string[] = [];
  const memo: string[] = [];
  let list: Item[] | null = null;
  let fixes = 0;
  let last = "";
  let name = "";
  const done = (reply: string, extra: Partial<Reply> = {}): Reply =>
    ({ reply, change: null, rows: null, list, choices: null, model: name, steps, memo: cut(memo.join("\n"), 1500), ...extra });

  const rounds = brief.max_rounds ?? 8;
  for (let round = 0; round < rounds; round++) {
    let text = "";
    onLive([...steps], "");
    const out = await model(messages, brief.tools, (p) => { text += p; onLive([...steps], text); });
    name = out.model;
    const calls = (out.tool_calls ?? []).slice(0, 4);
    if (!calls.length || out.stopped) {
      const answer = out.content.trim();
      return done(answer || say(lang, "Não percebi. Pode dizer de outra forma?", "I didn’t understand. Could you say it another way?"));
    }
    const ids = calls.map((_, i) => `call_${round}_${i}`);
    messages.push({ role: "assistant", content: out.content, tool_calls: calls.map((c, i) => ({ type: "function", id: ids[i], function: { name: c.name, arguments: c.arguments || "{}" } })) });
    for (const [i, c] of calls.entries()) {
      const r = await api<ToolOut>("POST", "/ai/assistant/tool", { name: c.name, arguments: c.arguments || "{}", lang }, { quiet: true });
      let said: string;
      switch (r.kind) {
        case "read":
          steps.push(r.step);
          memo.push(r.memo);
          if (r.list) list = r.list;
          said = r.text;
          onLive([...steps], "");
          break;
        case "retry":
          fixes += 1;
          last = r.text;
          if (fixes > 3) return done(r.text || say(lang, "Não consegui. Pode dar mais detalhes?", "I couldn’t do that. Could you give more details?"));
          said = `Couldn't do that: ${r.text}`;
          break;
        case "ask":
          return done(r.text, { list: r.list ?? list, choices: r.choices ?? null });
        case "change": {
          memo.push(r.memo);
          const t = out.content.trim();
          return done(t && !t.includes("{") ? cut(t, 400) : say(lang, "Preparei esta alteração. Veja e carregue em Aplicar.", "Here’s the change. Check it and press Apply."), { change: r.change, list: null });
        }
        case "done":
          return { ...r.reply, steps };
      }
      messages.push({ role: "tool", tool_call_id: ids[i], name: c.name, content: said });
    }
  }
  return done(last || say(lang, "Não consegui terminar. Pode dizer de outra forma ou por partes?", "I couldn’t finish that. Could you say it another way, or in parts?"));
}
