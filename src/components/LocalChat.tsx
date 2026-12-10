// Pieces of the AI built into the app (the C++ module, llama.cpp + whisper.cpp): the Dictate button used in the
// assistant and in progress notes, and what the assistant says when the models folder has no chat model. The
// assistant itself (both modes) is components/Assistant.tsx; on this computer it runs lib/deviceAssistant.ts.
import { useEffect, useState } from "react";
import { FolderOpen, Mic, Square } from "lucide-react";
import { useApp } from "../lib/ctx";
import { isErr } from "../lib/api";
import { cancelDictation, chooseModelsFolder, finishDictation, getModel, startDictation, stopTranscribing } from "../lib/localAi";
import type { LocalStatus } from "../lib/localAi";

/** Dictation into a text field, on this computer (Whisper large-v3): press to talk, press again to stop; the text is
 *  added to the field. Hidden when the app has no speech model. */
export function DictateButton({ status, onText, disabled }: { status: LocalStatus | null; onText: (t: string) => void; disabled?: boolean }) {
  const { L, lang, toast } = useApp();
  const [state, setState] = useState<"idle" | "listening" | "working">("idle");
  const [pct, setPct] = useState(0);
  const [secs, setSecs] = useState(0);
  useEffect(() => {
    if (state !== "listening") return;
    const t0 = Date.now();
    const t = setInterval(() => setSecs(Math.round((Date.now() - t0) / 1000)), 500);
    return () => clearInterval(t);
  }, [state]);
  useEffect(() => () => cancelDictation(), []);
  if (!status?.built) return null;
  // The speech model is still on its way (the app fetches it once by itself): a quiet, dimmed mic that says so.
  if (!status.stt_model) {
    const w = status.whisper;
    if (w.state !== "getting" && w.state !== "checking") return null;
    const pct = w.total ? Math.floor((w.done / w.total) * 100) : 0;
    const wait = w.state === "checking" ? L("O ditado fica pronto daqui a pouco.", "Dictation will be ready shortly.")
      : L(`A preparar o ditado neste computador (${pct}%). Fica pronto sozinho.`, `Getting dictation ready on this computer (${pct}%). It will be ready by itself.`);
    return <button type="button" className="btn dictate" disabled aria-label={wait} title={wait}><Mic size={15} /></button>;
  }

  const click = async () => {
    if (state === "working") { void stopTranscribing(); return; }
    if (state === "idle") {
      try { await startDictation(); setSecs(0); setState("listening"); }
      catch { toast(L("Não foi possível usar o microfone. Verifique se o PhysioPulse tem autorização (definições de privacidade do computador).", "Can’t use the microphone. Check PhysioPulse is allowed to use it (the computer’s privacy settings).")); }
      return;
    }
    setState("working"); setPct(0);
    try {
      const text = await finishDictation(lang, setPct);
      if (text) onText(text); else toast(L("Não se ouviu nada.", "Nothing was heard."));
    } catch (e) {
      const code = isErr(e) ? e.code : undefined;
      if (code !== "stopped") toast(code === "too_short" ? L("Gravação demasiado curta.", "Recording too short.")
        : code === "load_failed" ? L("Não foi possível carregar o modelo de voz. Feche outras apps e tente de novo.", "Couldn’t load the speech model. Close other apps and try again.")
        : L("Não foi possível passar a voz a texto. Tente de novo.", "Couldn’t turn the speech into text. Try again."));
    } finally { setState("idle"); }
  };
  const label = state === "listening" ? L(`A ouvir… ${secs} s. Carregue para terminar`, `Listening… ${secs} s. Press to finish`)
    : state === "working" ? L(`A passar a texto… ${pct}%. Carregue para parar`, `Transcribing… ${pct}%. Press to stop`)
    : L("Ditar", "Dictate");
  return (
    <button type="button" className={`btn dictate${state !== "idle" ? ` ${state}` : ""}`} onClick={() => void click()} disabled={disabled && state === "idle"}
      aria-pressed={state === "listening"} aria-busy={state === "working"} aria-label={label} title={label}>
      {state === "working" ? <span className="num small">{pct}%</span> : state === "listening" ? <Square size={13} /> : <Mic size={15} />}
    </button>
  );
}

/** No chat model in the folder: say so plainly and offer the two ways out (point to the folder that has one, or get
 *  the recommended one). (Speech needs nothing: it comes with the app.) */
export function MissingModel({ kind, status }: { kind: "chat"; status: LocalStatus }) {
  const { L, toast } = useApp();
  const choose = async () => { try { await chooseModelsFolder(); } catch (e) { toast(isErr(e) ? e.message : String(e)); } };
  return (
    <div className="msg bot" role="status">
      {status.dir_ok ? L("A pasta dos modelos não tem nenhum modelo de conversa (.gguf). Escolha a pasta onde os tem, por exemplo a do Lotus.", "The models folder has no chat model (.gguf). Choose the folder where you keep them, such as Lotus’s.")
        : L("Para conversar neste computador, escolha a pasta onde tem os modelos (.gguf), por exemplo a do Lotus.", "To chat on this computer, choose the folder where you keep your models (.gguf), such as Lotus’s.")}
      <div style={{ marginTop: 8, display: "flex", gap: 6, flexWrap: "wrap" }}>
        <button className="btn sm" onClick={() => void choose()}><FolderOpen size={13} /> {L("Escolher pasta…", "Choose Folder…")}</button>
        <button className="btn sm" onClick={() => void getModel(kind)}>{L("Obter o Gemma 4…", "Get Gemma 4…")}</button>
      </div>
    </div>
  );
}
