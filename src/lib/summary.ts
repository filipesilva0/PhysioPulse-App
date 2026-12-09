// Hoje's up-next card: two short lines on who the person is and what they have (owner, 8 Dec 2026: "a quick ai
// summary … it doesnt have to be generated all the time, you can make the app bundle that after a session note is
// done"). This computer's model writes it from the file (the same text the assistant reads) after a note is signed,
// or when the card has none or an out-of-date one; the server keeps it and Hoje only reads it back.
// Clinical roles only (the server checks); the model runs here, the text goes only to the clinic server.
import { api } from "./api";
import { isTauri } from "./platform";
import { localChat, localStatus } from "./localAi";
import type { Lang } from "./ctx";

export interface Summary { text: string | null; updated_at?: string; stale: boolean }

const PROMPT = {
  pt: "Escreves para um fisioterapeuta, que o lê antes de receber o utente. Em uma ou duas frases curtas (no máximo 220 caracteres), em português de Portugal: quem é a pessoa (idade e contexto, se constarem) e o que tem, e em que ponto está o tratamento. Usa só o que está na ficha e não inventes. Sem o nome, sem listas, sem títulos.",
  en: "You write for a physiotherapist, who reads it before seeing the patient. In one or two short sentences (at most 220 characters), in British English: who the person is (age and context, if given), what they have, and where the treatment stands. Use only what is in the file and invent nothing. No name, no lists, no headings.",
};

const running = new Set<string>();
const tried = new Set<string>();

/** Writes and saves the summary of one patient, in the background. Quiet: on any problem it just doesn't. */
export async function writeSummary(pid: string, lang: Lang): Promise<boolean> {
  if (!isTauri || running.has(pid)) return false;
  const st = await localStatus();
  if (!st?.built || !st.chat_model) return false;
  running.add(pid);
  try {
    const src = await api<{ text?: string; note_id?: string | null; error?: string }>("POST", `/patients/${pid}/summary/source`, { lang }, { quiet: true });
    if (!src.text) return false;
    const r = await localChat([{ role: "system", content: PROMPT[lang] }, { role: "user", content: src.text }], () => {});
    const text = r.text.replace(/\s+/g, " ").trim();
    if (!text || r.stopped) return false;
    await api("PUT", `/patients/${pid}/summary`, { text, note_id: src.note_id ?? null }, { quiet: true });
    return true;
  } catch {
    return false;
  } finally {
    running.delete(pid);
  }
}

/** Hoje: writes it when the card has none, or an out-of-date one — once per patient while the app is open. */
export async function writeSummaryIfDue(pid: string, s: Summary | null, lang: Lang): Promise<boolean> {
  if (!s || (s.text && !s.stale) || tried.has(pid)) return false;
  tried.add(pid);
  return writeSummary(pid, lang);
}
