// The Anamnese view of a patient's file (redesign, 8 Dec 2026; proposal in /mnt/project-files/anamnese-forms/).
// It reads like a document: ten short sections in the order of a physiotherapy subjective assessment, each with
// Editar. Editar opens only that section in place (chips, Não/Sim and short fields instead of long text), with
// Cancelar and Guardar. Nothing is required. An adult and a child version: the child one asks about school,
// pregnancy and birth and motor development instead of occupation and lifestyle.
import { useEffect, useMemo, useRef, useState } from "react";
import { Check, ChevronDown, ChevronRight, Plus, TriangleAlert, X } from "lucide-react";
import { useApp, type Lang } from "../lib/ctx";
import { api, isErr } from "../lib/api";
import {
  fmtDate, ymd, REGIONS, SYMPTOMS, RED_FLAGS, WORSE, BETTER, CONDITIONS, PSYCHO, AN_CHOICES, regionLabel, symptomLabel, redFlagLabel, wordLabel,
  type AnDetails, type Anamnesis, type Region,
} from "../lib/data";
import { Field } from "./ui";
import { DictateButton } from "./LocalChat";
import { localStatus, type LocalStatus } from "../lib/localAi";
import { anamnesisDrafts } from "../lib/drafts";

type T2 = [string, string];
type Template = "adult" | "child";
type Form = {
  template: Template; main_complaint: string; history: string; medication: string; medical_history: string; goals: string;
  regions: Region[]; red_flags: string[]; details: AnDetails;
};
type SecId = "complaint" | "regions" | "behaviour" | "function" | "health" | "flags" | "psycho" | "life" | "care" | "impression";
type TextKey = Exclude<keyof AnDetails, "worse" | "better" | "conditions" | "psycho" | "flags_no">;
type ListKey = "worse" | "better" | "conditions" | "psycho";
type ChoiceKey = keyof typeof AN_CHOICES;

const EMPTY: Omit<Form, "template"> = { main_complaint: "", history: "", medication: "", medical_history: "", goals: "", regions: [], red_flags: [], details: {} };
const pick = (t: T2, lang: Lang) => (lang === "pt" ? t[0] : t[1]);
const filled = (x: unknown) => Array.isArray(x) ? x.length > 0 : typeof x === "number" ? true : !!(x as string | undefined)?.toString().trim();
/** Drop empty details so "nothing changed" compares equal and the server keeps a tidy object. */
const tidy = (d: AnDetails): AnDetails => Object.fromEntries(Object.entries(d).filter(([, x]) => filled(x))) as AnDetails;

/** A single choice that can be cleared again by clicking it (segmented look; nothing chosen = not asked). */
function Pick({ k, value, onChange, label }: { k: ChoiceKey; value: string | undefined; onChange: (v: string) => void; label: string }) {
  const { lang } = useApp();
  return (
    <div className="seg an-pick" role="group" aria-label={label}>
      {AN_CHOICES[k].map(([v, t]) => <button key={v} type="button" aria-pressed={value === v} onClick={() => onChange(value === v ? "" : v)}>{pick(t, lang)}</button>)}
    </div>
  );
}

/** Chips from a list, plus "Outro…" for the person's own words (kept as written, shown as chips too). */
function Chips({ list, value, onChange, label }: { list: [string, T2][]; value: string[]; onChange: (v: string[]) => void; label: string }) {
  const { L, lang } = useApp();
  const [adding, setAdding] = useState(false);
  const [text, setText] = useState("");
  const own = value.filter((x) => !list.some((y) => y[0] === x));
  const toggle = (k: string) => onChange(value.includes(k) ? value.filter((x) => x !== k) : [...value, k]);
  const add = () => { const t = text.trim(); if (t && !value.includes(t)) onChange([...value, t]); setText(""); setAdding(false); };
  return (
    <div className="chips an-chips" role="group" aria-label={label}>
      {list.map(([k, t]) => <button key={k} type="button" className="chip" aria-pressed={value.includes(k)} onClick={() => toggle(k)}>{pick(t, lang)}</button>)}
      {own.map((k) => <button key={k} type="button" className="chip" aria-pressed="true" onClick={() => toggle(k)} aria-label={L(`Tirar ${k}`, `Remove ${k}`)}>{k}</button>)}
      {adding ? (
        <input className="input an-other" autoFocus value={text} placeholder={L("Escreva e carregue em Enter", "Type and press Return")} aria-label={L("Outro", "Other")}
          onChange={(e) => setText(e.target.value)} onBlur={add}
          onKeyDown={(e) => { if (e.key === "Enter") { e.preventDefault(); add(); } if (e.key === "Escape") { e.stopPropagation(); setText(""); setAdding(false); } }} />
      ) : <button type="button" className="chip an-add" onClick={() => setAdding(true)}>{L("Outro…", "Other…")}</button>}
    </div>
  );
}

/** 0–10 as a small number field; empty = not asked. */
function Score({ label, value, onChange }: { label: string; value: number | null | undefined; onChange: (v: number | null) => void }) {
  return (
    <label className="an-score"><span>{label}</span>
      <input className="input num" type="number" min={0} max={10} step={1} inputMode="numeric" value={value ?? ""} placeholder="—"
        onChange={(e) => { const n = e.target.value === "" ? null : Math.max(0, Math.min(10, Math.round(Number(e.target.value)))); onChange(Number.isNaN(n) ? null : n); }} />
    </label>
  );
}

export function Anamnese({ pid, an, birth }: { pid: string; an: Anamnesis | null; birth: string | null }) {
  const { L, lang, toast } = useApp();
  const years = birth ? Math.floor((Date.now() - new Date(birth + "T12:00:00").getTime()) / (365.25 * 864e5)) : null;
  // A new anamnesis for someone under 16 starts as the child version (owner, 8 Dec 2026).
  const init: Form = useMemo(() => ({
    ...EMPTY, ...(an ? { main_complaint: an.main_complaint, history: an.history, medication: an.medication, medical_history: an.medical_history, goals: an.goals,
      regions: an.regions, red_flags: an.red_flags, details: tidy(an.details ?? {}) } : {}),
    template: an?.template ?? (years != null && years < 16 ? "child" : "adult"),
  }), [an]); // eslint-disable-line react-hooks/exhaustive-deps
  const kept = anamnesisDrafts.get(pid) as { v: Form; sec: SecId } | undefined;
  const [v, setVState] = useState<Form>(kept?.v ?? init);
  const [editing, setEditing] = useState<SecId | null>(kept?.sec ?? (an?.main_complaint ? null : "complaint"));
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState<string>();
  const [openReg, setOpenReg] = useState<string[]>([]);
  const [addingReg, setAddingReg] = useState(false);
  const [local, setLocal] = useState<LocalStatus | null>(null);
  const lastField = useRef<{ set: (t: string) => void } | null>(null);
  // Servers before 0.28.0 ignore the template and the new details (they'd be lost on saving): say so.
  const [oldServer, setOldServer] = useState(false);
  useEffect(() => {
    void localStatus().then(setLocal);
    api<{ version?: string }>("GET", "/status").then((r) => {
      const [a, b] = (r.version ?? "").split(".").map(Number);
      setOldServer(r.version != null && (a < 0 || (a === 0 && b < 28)));
    }).catch(() => undefined);
  }, []);
  const dirty = JSON.stringify({ ...v, details: tidy(v.details) }) !== JSON.stringify(init);
  const setV = (n: Form, sec = editing) => {
    setVState(n);
    if (sec && JSON.stringify({ ...n, details: tidy(n.details) }) !== JSON.stringify(init)) anamnesisDrafts.set(pid, { v: n, sec }); else anamnesisDrafts.delete(pid);
  };
  // A newer version from the server (after saving) replaces the view only if nothing is being typed.
  useEffect(() => { if (!anamnesisDrafts.has(pid)) setVState(init); }, [init]); // eslint-disable-line react-hooks/exhaustive-deps

  const d = v.details;
  const child = v.template === "child";
  const setD = (patch: AnDetails) => setV({ ...v, details: { ...d, ...patch } });
  const txt = (k: TextKey) => d[k] ?? "";
  const list = (k: ListKey) => d[k] ?? [];

  const save = async (n: Form = v) => {
    setBusy(true); setErr(undefined);
    try {
      await api("PUT", `/patients/${pid}/anamnesis`, { ...n, details: tidy(n.details) });
      anamnesisDrafts.delete(pid); setEditing(null); toast(L("Anamnese guardada", "Anamnesis saved"));
    } catch (e) { setErr(isErr(e) ? e.message : String(e)); } finally { setBusy(false); }
  };
  const cancel = () => { anamnesisDrafts.delete(pid); setVState(init); setErr(undefined); setEditing(null); };
  const startEdit = (sec: SecId) => {
    setEditing(sec); setErr(undefined);
    if (sec === "regions") setOpenReg(v.regions.map((r) => r.region));
    setTimeout(() => {
      const el = document.getElementById(`an-${sec}`);
      el?.scrollIntoView({ block: "start", behavior: "smooth" });
      el?.querySelector<HTMLElement>(".an-box textarea, .an-box input, .an-box button")?.focus({ preventScroll: true });
    }, 40);
  };
  const setTemplate = (t: Template) => {
    if (t === v.template) return;
    const n = { ...v, template: t };
    if (editing || !an) setV(n); else void save(n);
  };

  // A text field that dictation can fill: remembers itself as the last one focused in the open section.
  const text = (label: string, value: string, set: (t: string) => void, o: { rows?: number; ph?: string; wide?: boolean } = {}) => (
    <Field label={label}>
      {o.rows ? <textarea className="input" rows={o.rows} value={value} placeholder={o.ph} onChange={(e) => set(e.target.value)} onFocus={() => { lastField.current = { set: (t) => set(value.trim() ? `${value.trim()} ${t}` : t) }; }} />
        : <input className="input" value={value} placeholder={o.ph} onChange={(e) => set(e.target.value)} onFocus={() => { lastField.current = { set: (t) => set(value.trim() ? `${value.trim()} ${t}` : t) }; }} />}
    </Field>
  );
  const dT = (k: TextKey, label: string, o: { rows?: number; ph?: string } = {}) => text(label, txt(k), (t) => setD({ [k]: t }), o);
  const fT = (k: "main_complaint" | "history" | "medication" | "medical_history" | "goals", label: string, o: { rows?: number; ph?: string } = {}) =>
    text(label, v[k], (t) => setV({ ...v, [k]: t }), o);
  const lab = (t: string, hint?: string) => <div className="an-lab">{t}{hint && <span> · {hint}</span>}</div>;

  // ── what each section shows when read (label, value); empty values are left out ──
  const choice = (k: ChoiceKey, val: string | undefined) => val ? wordLabel(AN_CHOICES[k], val, lang) : "";
  const words = (l: [string, T2][], xs: string[] | undefined) => (xs ?? []).map((x) => wordLabel(l, x, lang)).join(", ");
  const rows = (sec: SecId): [string, string][] => {
    const r: [string, string][] = (() => { switch (sec) {
      case "complaint": return [
        [L("Queixa", "Complaint"), v.main_complaint], ...(child ? [[L("Encaminhado por", "Referred by"), txt("referred_by")], [L("Preocupação da família ou da escola", "Concern of the family or school"), txt("concern")]] as [string, string][] : []),
        [L("Início e história", "Onset and history"), v.history], [L("Evolução", "Course"), choice("course", d.course)], [L("Episódios anteriores", "Earlier episodes"), txt("previous")]];
      case "behaviour": return [
        [L("Piora com", "Worse with"), words(WORSE, d.worse)], [L("Alivia com", "Better with"), words(BETTER, d.better)],
        [L("Pior", "Worst"), choice("worst_time", d.worst_time)], [L("Irritabilidade", "Irritability"), choice("irritability", d.irritability)], [L("Notas", "Notes"), txt("behaviour_notes")]];
      case "function": return [
        [L("O que custa fazer", "What’s hard to do"), txt("limits")], [child ? L("Objetivos da família ou da escola", "Goals of the family or school") : L("Objetivos", "Goals"), v.goals],
        ...(child ? [[L("Escola ou instituição", "School or institution"), txt("school")]] as [string, string][]
          : [[L("Profissão", "Occupation"), txt("profession")], [L("Mão dominante", "Dominant hand"), choice("dominance", d.dominance)]] as [string, string][])];
      case "health": return [
        [L("Doenças", "Conditions"), words(CONDITIONS, d.conditions)], [L("Outros antecedentes", "Other medical history"), v.medical_history],
        [L("Cirurgias", "Surgery"), txt("surgeries")], [L("Medicação", "Medication"), v.medication], [L("Alergias", "Allergies"), txt("allergies")]];
      case "psycho": return [[L("Fatores", "Factors"), words(PSYCHO, d.psycho)], [L("Crenças e contexto", "Beliefs and context"), txt("psycho_notes")]];
      case "life": return child ? [[L("Gravidez e parto", "Pregnancy and birth"), txt("birth")], [L("Desenvolvimento motor", "Motor development"), txt("milestones")]]
        : [[L("Atividade física", "Physical activity"), txt("activity")], [L("Tabaco", "Smoking"), choice("smoking", d.smoking)], [L("Álcool", "Alcohol"), choice("alcohol", d.alcohol)]];
      case "care": return [[L("Exames", "Imaging and tests"), txt("imaging")], [L("Tratamentos anteriores", "Earlier treatment"), txt("previous_care")]];
      case "impression": return [[L("Hipótese", "Working hypothesis"), txt("impression")]];
      default: return [];
    } })();
    return r.filter(([, x]) => filled(x));
  };
  const asked = v.red_flags.length + (d.flags_no ?? []).length;
  const has = (sec: SecId) => sec === "regions" ? v.regions.length > 0 : sec === "flags" ? asked > 0 : rows(sec).length > 0;

  const sections: { id: SecId; title: string; empty: string }[] = [
    { id: "complaint", title: L("Queixa principal", "Main complaint"), empty: L("o motivo da consulta, como começou e como tem evoluído", "why they came, how it started and how it’s going") },
    { id: "regions", title: L("Regiões e sintomas", "Regions and symptoms"), empty: L("onde dói, como é e quanto (0 a 10)", "where it hurts, what it feels like and how much (0–10)") },
    { id: "behaviour", title: L("Comportamento dos sintomas", "Behaviour of symptoms"), empty: L("o que piora e alivia, e como varia ao longo do dia", "what makes it worse or better, and how it changes during the day") },
    { id: "function", title: child ? L("Função, objetivos e escola", "Function, goals and school") : L("Função e objetivos", "Function and goals"), empty: child ? L("o que custa fazer, os objetivos e a escola", "what’s hard to do, the goals and school") : L("o que custa fazer, os objetivos e a profissão", "what’s hard to do, goals and occupation") },
    { id: "health", title: L("Saúde", "Health"), empty: L("doenças, cirurgias, medicação e alergias", "conditions, surgery, medication and allergies") },
    { id: "flags", title: L("Sinais de alerta", "Red flags"), empty: L(`${RED_FLAGS.length} perguntas de rastreio, com Não ou Sim`, `${RED_FLAGS.length} screening questions, answered No or Yes`) },
    { id: "psycho", title: L("Fatores psicossociais", "Psychosocial factors"), empty: L("sono, stress, humor e o que pensa da dor", "sleep, stress, mood and beliefs about the pain") },
    { id: "life", title: child ? L("Desenvolvimento", "Development") : L("Estilo de vida", "Lifestyle"), empty: child ? L("gravidez e parto, e desenvolvimento motor", "pregnancy and birth, and motor development") : L("atividade física, tabaco e álcool", "physical activity, smoking and alcohol") },
    { id: "care", title: L("Exames e tratamentos anteriores", "Tests and earlier treatment"), empty: L("exames, injeções ou fisioterapia anterior", "imaging, injections or earlier physiotherapy") },
    { id: "impression", title: L("Impressão clínica", "Clinical impression"), empty: L("a hipótese de trabalho, que aparece no Resumo", "the working hypothesis, shown on Summary") },
  ];
  const done = sections.filter((s) => has(s.id)).length;
  const savedBy = an?.updated_by_name ? L(`atualizada por ${an.updated_by_name}, ${fmtDate(an.updated_at, lang, { day: "numeric", month: "numeric" })}`, `updated by ${an.updated_by_name}, ${fmtDate(an.updated_at, lang, { day: "numeric", month: "numeric" })}`) : "";

  // ── the editor of each section ──
  const setRegion = (k: string, ch: Partial<Region>) => setV({ ...v, regions: v.regions.map((r) => r.region === k ? { ...r, ...ch } : r) });
  const used = v.regions.map((x) => x.region);
  const flagAnswer = (k: string) => v.red_flags.includes(k) ? "yes" : (d.flags_no ?? []).includes(k) ? "no" : "";
  const answerFlag = (k: string, a: "yes" | "no" | "") => {
    const yes = v.red_flags.filter((x) => x !== k), no = (d.flags_no ?? []).filter((x) => x !== k);
    if (a === "yes") yes.push(k); if (a === "no") no.push(k);
    setV({ ...v, red_flags: yes, details: { ...d, flags_no: no, flags_on: ymd(new Date()) } });
  };
  const editor = (sec: SecId) => { switch (sec) {
    case "complaint": return <>
      {fT("main_complaint", L("Queixa", "Complaint"), { rows: 2, ph: child ? L("Ex.: anda em pontas dos pés", "E.g. walks on tiptoe") : L("Ex.: dor cervical à direita há 3 meses", "E.g. right-sided neck pain for 3 months") })}
      {child && <div className="grid2">{dT("referred_by", L("Encaminhado por", "Referred by"), { ph: L("Ex.: pediatra, escola, instituição", "E.g. paediatrician, school, institution") })}{dT("concern", L("Preocupação da família ou da escola", "Concern of the family or school"))}</div>}
      {fT("history", L("Início e história", "Onset and history"), { rows: 2, ph: L("Quando e como começou, de repente ou aos poucos, porquê", "When and how it started, suddenly or gradually, and why") })}
      {lab(L("Evolução", "Course"))}<Pick k="course" value={d.course} onChange={(x) => setD({ course: x })} label={L("Evolução", "Course")} />
      {dT("previous", L("Episódios anteriores", "Earlier episodes"), { ph: L("Ex.: um em 2024, passou em 2 semanas", "E.g. one in 2024, gone in 2 weeks") })}
    </>;
    case "regions": return <>
      {v.regions.length === 0 && <p className="small muted an-hint">{L("Escolha onde dói em “Adicionar região”.", "Choose where it hurts with “Add Region”.")}</p>}
      {v.regions.map((reg) => {
        const isOpen = openReg.includes(reg.region);
        return (
          <div key={reg.region} className="region">
            <div className="region-head">
              <button type="button" className="iconbtn" aria-expanded={isOpen} aria-label={isOpen ? L("Recolher", "Collapse") : L("Expandir", "Expand")}
                onClick={() => setOpenReg(isOpen ? openReg.filter((x) => x !== reg.region) : [...openReg, reg.region])}>{isOpen ? <ChevronDown /> : <ChevronRight />}</button>
              <span className="grow">{regionLabel(reg.region, lang)}</span>
              {!isOpen && <span className="small muted">{reg.symptoms.map((s) => symptomLabel(s, lang)).join(", ") || L("Sem sintomas", "No symptoms")}</span>}
              <button type="button" className="iconbtn" aria-label={L(`Remover ${regionLabel(reg.region, "pt").toLowerCase()}`, `Remove ${regionLabel(reg.region, "en").toLowerCase()}`)} onClick={() => setV({ ...v, regions: v.regions.filter((r) => r.region !== reg.region) })}><X /></button>
            </div>
            {isOpen && (
              <div className="region-body">
                <div>{lab(L("Como é", "What it feels like"))}
                  <div className="chips an-chips">{SYMPTOMS.map(([s]) => <button key={s} type="button" className="chip" aria-pressed={reg.symptoms.includes(s)}
                    onClick={() => setRegion(reg.region, { symptoms: reg.symptoms.includes(s) ? reg.symptoms.filter((y) => y !== s) : [...reg.symptoms, s] })}>{symptomLabel(s, lang)}</button>)}</div></div>
                <div className="an-row">
                  <div>{lab(L("Dor (0 a 10)", "Pain (0–10)"))}<div className="an-scores">
                    <Score label={L("Agora", "Now")} value={reg.pain_now} onChange={(x) => setRegion(reg.region, { pain_now: x })} />
                    <Score label={L("Pior", "Worst")} value={reg.pain_worst} onChange={(x) => setRegion(reg.region, { pain_worst: x })} />
                    <Score label={L("Melhor", "Best")} value={reg.pain_best} onChange={(x) => setRegion(reg.region, { pain_best: x })} /></div></div>
                  <div>{lab(L("Frequência", "How often"))}<Pick k="pattern" value={reg.pattern} onChange={(x) => setRegion(reg.region, { pattern: x as Region["pattern"] })} label={L("Frequência", "How often")} /></div>
                </div>
                <div className="grid2">
                  {text(L("Irradia para", "Spreads to"), reg.spreads ?? "", (t) => setRegion(reg.region, { spreads: t }), { ph: L("Ex.: omoplata, não passa do cotovelo", "E.g. shoulder blade, not past the elbow") })}
                  {text(L("Notas", "Notes"), reg.notes, (t) => setRegion(reg.region, { notes: t }))}
                </div>
              </div>
            )}
          </div>
        );
      })}
    </>;
    case "behaviour": return <>
      {lab(L("Piora com", "Worse with"))}<Chips list={WORSE} value={list("worse")} onChange={(x) => setD({ worse: x })} label={L("Piora com", "Worse with")} />
      {lab(L("Alivia com", "Better with"))}<Chips list={BETTER} value={list("better")} onChange={(x) => setD({ better: x })} label={L("Alivia com", "Better with")} />
      <div className="an-row">
        <div>{lab(L("Pior", "Worst"))}<Pick k="worst_time" value={d.worst_time} onChange={(x) => setD({ worst_time: x })} label={L("Pior", "Worst")} /></div>
        <div>{lab(L("Irritabilidade", "Irritability"), L("quanto custa a acalmar", "how long it takes to settle"))}<Pick k="irritability" value={d.irritability} onChange={(x) => setD({ irritability: x })} label={L("Irritabilidade", "Irritability")} /></div>
      </div>
      {dT("behaviour_notes", L("Notas", "Notes"), { rows: 2, ph: L("Ex.: rigidez de manhã durante 10 min; acorda ao virar-se", "E.g. 10 min of morning stiffness; wakes when turning over") })}
    </>;
    case "function": return <>
      {dT("limits", L("O que custa fazer", "What’s hard to do"), { rows: 2, ph: L("Com números: “aguenta 1 hora sentada”", "With numbers: “can sit for 1 hour”") })}
      {fT("goals", child ? L("Objetivos da família ou da escola", "Goals of the family or school") : L("Objetivos", "Goals"), { rows: 2, ph: child ? L("Ex.: correr no recreio com os colegas", "E.g. run at break time with friends") : L("Ex.: trabalhar 8 horas sem dor", "E.g. work 8 hours without pain") })}
      {child ? dT("school", L("Escola ou instituição", "School or institution"), { ph: L("Nome, ano e apoios que tem", "Name, year and support there") }) : <>
        {dT("profession", L("Profissão", "Occupation"), { ph: L("Ex.: contabilista, teletrabalho", "E.g. accountant, works from home") })}
        {lab(L("Mão dominante", "Dominant hand"))}<Pick k="dominance" value={d.dominance} onChange={(x) => setD({ dominance: x })} label={L("Mão dominante", "Dominant hand")} />
      </>}
    </>;
    case "health": return <>
      {lab(L("Doenças", "Conditions"))}<Chips list={CONDITIONS} value={list("conditions")} onChange={(x) => setD({ conditions: x })} label={L("Doenças", "Conditions")} />
      <div className="grid2">
        {fT("medical_history", L("Outros antecedentes", "Other medical history"), { rows: 2 })}
        {dT("surgeries", L("Cirurgias", "Surgery"), { rows: 2 })}
        {fT("medication", L("Medicação", "Medication"), { rows: 2 })}
        {dT("allergies", L("Alergias", "Allergies"), { rows: 2 })}
      </div>
    </>;
    case "flags": return <>
      {RED_FLAGS.map(([k, t, hint]) => (
        <div key={k} className="an-yn">
          <div>{pick(t, lang)}{hint && <small>{pick(hint, lang)}</small>}</div>
          <div className="seg" role="group" aria-label={pick(t, lang)}>
            <button type="button" aria-pressed={flagAnswer(k) === "no"} onClick={() => answerFlag(k, flagAnswer(k) === "no" ? "" : "no")}>{L("Não", "No")}</button>
            <button type="button" className="yes" aria-pressed={flagAnswer(k) === "yes"} onClick={() => answerFlag(k, flagAnswer(k) === "yes" ? "" : "yes")}>{L("Sim", "Yes")}</button>
          </div>
        </div>
      ))}
    </>;
    case "psycho": return <>
      {lab(L("Fatores", "Factors"))}<Chips list={PSYCHO} value={list("psycho")} onChange={(x) => setD({ psycho: x })} label={L("Fatores psicossociais", "Psychosocial factors")} />
      {dT("psycho_notes", L("Crenças e contexto", "Beliefs and context"), { rows: 2, ph: L("Ex.: tem medo de que seja uma hérnia", "E.g. afraid it’s a slipped disc") })}
    </>;
    case "life": return child ? <>
      {dT("birth", L("Gravidez e parto", "Pregnancy and birth"), { rows: 2, ph: L("Semanas, tipo de parto, complicações", "Weeks, type of birth, complications") })}
      {dT("milestones", L("Desenvolvimento motor", "Motor development"), { rows: 2, ph: L("Ex.: sentou aos 7 meses, andou aos 14", "E.g. sat at 7 months, walked at 14") })}
    </> : <>
      {dT("activity", L("Atividade física", "Physical activity"), { ph: L("Ex.: natação 2 vezes por semana", "E.g. swimming twice a week") })}
      <div className="an-row">
        <div>{lab(L("Tabaco", "Smoking"))}<Pick k="smoking" value={d.smoking} onChange={(x) => setD({ smoking: x })} label={L("Tabaco", "Smoking")} /></div>
        <div>{lab(L("Álcool", "Alcohol"))}<Pick k="alcohol" value={d.alcohol} onChange={(x) => setD({ alcohol: x })} label={L("Álcool", "Alcohol")} /></div>
      </div>
    </>;
    case "care": return <div className="grid2">
      {dT("imaging", L("Exames", "Imaging and tests"), { rows: 2, ph: L("Ex.: RM lombar 10/2026, protrusão L4–L5", "E.g. lumbar MRI 10/2026, L4–L5 bulge") })}
      {dT("previous_care", L("Tratamentos anteriores", "Earlier treatment"), { rows: 2, ph: L("Fisioterapia, injeções, o que ajudou", "Physiotherapy, injections, what helped") })}
    </div>;
    case "impression": return dT("impression", L("Hipótese de trabalho", "Working hypothesis"), { rows: 2 });
  } };

  const readView = (sec: SecId) => {
    if (sec === "regions") return v.regions.map((r) => {
      const pain = ([["pain_now", L("agora", "now")], ["pain_worst", L("pior", "worst")], ["pain_best", L("melhor", "best")]] as const)
        .filter(([k]) => r[k] != null).map(([k, t]) => <span key={k}>{t} <b>{r[k]}</b></span>);
      const desc = [r.symptoms.map((x, i) => i ? symptomLabel(x, lang).toLowerCase() : symptomLabel(x, lang)).join(", "), r.pattern ? wordLabel(AN_CHOICES.pattern, r.pattern, lang).toLowerCase() : "",
        r.spreads ? L(`irradia para ${r.spreads}`, `spreads to ${r.spreads}`) : ""].filter(Boolean).join(" · ");
      return (
        <div key={r.region} className="an-reg">
          <div className="an-reg-t"><b>{regionLabel(r.region, lang)}</b>{pain.length > 0 && <span className="an-pain num">{pain}</span>}</div>
          {(desc || r.notes) && <div className="an-reg-d">{desc}{desc && r.notes ? ". " : ""}{r.notes}</div>}
        </div>
      );
    });
    if (sec === "flags") {
      if (v.red_flags.length) return <ul className="an-flags">{v.red_flags.map((k) => <li key={k}><TriangleAlert size={14} aria-hidden="true" />{redFlagLabel(k, lang)}</li>)}</ul>;
      const left = RED_FLAGS.length - asked;
      return <p className="an-ok"><span className="an-tick"><Check size={11} /></span>{d.flags_on ? L(`Rastreio a ${fmtDate(d.flags_on, lang, { day: "numeric", month: "numeric" })}: `, `Screened on ${fmtDate(d.flags_on, lang, { day: "numeric", month: "numeric" })}: `) : ""}
        {L(`${asked} perguntas, nenhuma positiva`, `${asked} questions, none positive`)}{left > 0 ? L(` · faltam ${left}`, ` · ${left} not asked`) : ""}</p>;
    }
    return <dl className="an-dl">{rows(sec).map(([k, x]) => <div key={k}><dt>{k}</dt><dd>{x}</dd></div>)}</dl>;
  };

  return (
    <div className="an-read an2">
      <div className="an-top">
        <p className="foco-sub">{[child ? L("Anamnese de criança", "Child anamnesis") : L("Anamnese de adulto", "Adult anamnesis"), L(`${done} de ${sections.length} secções`, `${done} of ${sections.length} sections`), savedBy].filter(Boolean).join(" · ")}</p>
        <div className="seg an-tpl" role="group" aria-label={L("Modelo da anamnese", "Anamnesis template")}>
          <button type="button" aria-pressed={!child} onClick={() => setTemplate("adult")} disabled={busy}>{L("Adulto", "Adult")}</button>
          <button type="button" aria-pressed={child} onClick={() => setTemplate("child")} disabled={busy}>{L("Criança", "Child")}</button>
        </div>
      </div>
      {oldServer && <div className="notices"><div className="notice info" role="note"><TriangleAlert />{L("O servidor da clínica ainda não guarda as secções novas. Até ser atualizado para a versão 0.28.0, só ficam guardadas a queixa, a história, as regiões, os objetivos, a medicação, os antecedentes e os sinais positivos.", "The clinic server doesn’t keep the new sections yet. Until it’s updated to 0.28.0, only the complaint, history, regions, goals, medication, medical history and positive red flags are saved.")}</div></div>}
      <nav className="an-jump" aria-label={L("Secções da anamnese", "Anamnesis sections")}>
        {sections.map((s) => <button key={s.id} type="button" className={has(s.id) ? "" : "todo"} disabled={!!editing && editing !== s.id}
          onClick={() => has(s.id) ? document.getElementById(`an-${s.id}`)?.scrollIntoView({ block: "start", behavior: "smooth" }) : startEdit(s.id)}>{has(s.id) ? "" : "+ "}{s.title}</button>)}
      </nav>
      {sections.map((s) => (
        <section key={s.id} id={`an-${s.id}`} aria-labelledby={`an-${s.id}-h`}>
          <div className="foco-h">
            <h2 id={`an-${s.id}-h`} className={s.id === "flags" && v.red_flags.length && editing !== s.id ? "bad" : undefined}>{s.title}</h2>
            {editing === s.id ? (s.id === "regions" ? (
              <div style={{ position: "relative" }}>
                <button type="button" className="btn sm" onClick={() => setAddingReg(!addingReg)} aria-expanded={addingReg} aria-haspopup="menu"><Plus />{L("Adicionar região", "Add Region")}</button>
                {addingReg && (
                  <div className="menu frosted right" role="menu" style={{ maxHeight: 320, overflow: "auto" }}>
                    {REGIONS.map(([k]) => (
                      <button key={k} type="button" className="mi" role="menuitem" disabled={used.includes(k)} onClick={() => { setV({ ...v, regions: [...v.regions, { region: k, symptoms: [], notes: "" }] }); setOpenReg([...openReg, k]); setAddingReg(false); }}>
                        <span className="chk">{used.includes(k) && <Check size={13} />}</span>{regionLabel(k, lang)}
                      </button>
                    ))}
                  </div>
                )}
              </div>
            ) : s.id === "flags" ? <button type="button" className="btn sm" onClick={() => setV({ ...v, red_flags: v.red_flags, details: { ...d, flags_no: RED_FLAGS.map((x) => x[0]).filter((k) => !v.red_flags.includes(k)), flags_on: ymd(new Date()) } })}>{L("Restantes: Não", "Rest: No")}</button>
              : <span />) : has(s.id) && <button type="button" className="linkbtn" disabled={!!editing} onClick={() => startEdit(s.id)} aria-label={L(`Editar ${s.title.toLowerCase()}`, `Edit ${s.title.toLowerCase()}`)}>{L("Editar", "Edit")}</button>}
          </div>
          {editing === s.id ? (
            <div className="an-box">
              {editor(s.id)}
              <div className="an-foot">
                <span className="small muted grow" role="status">{s.id === "flags" && v.red_flags.length ? <span className="bad-text">{L(`${v.red_flags.length} positivo${v.red_flags.length > 1 ? "s" : ""}: fica em vermelho no Resumo e na ficha.`, `${v.red_flags.length} positive: shown in red on Summary and in the file.`)}</span>
                  : dirty ? L("Alterações por guardar. Ficam aqui se mudar de página.", "Unsaved changes. They stay here if you switch pages.") : L("Clique no que se aplica. Nada é obrigatório.", "Click what applies. Nothing is required.")}</span>
                <DictateButton status={local} disabled={busy} onText={(t) => lastField.current?.set(t)} />
                <button type="button" className="btn" onClick={cancel} disabled={busy}>{L("Cancelar", "Cancel")}</button>
                <button type="button" className="btn pri" onClick={() => void save()} disabled={!dirty || busy}>{L("Guardar", "Save")}</button>
              </div>
              {err && <div className="err" role="alert">{err}</div>}
            </div>
          ) : has(s.id) ? readView(s.id) : (
            <p className="an-empty">{L("Ainda nada. ", "Nothing yet. ")}<button type="button" className="linkbtn" disabled={!!editing} onClick={() => startEdit(s.id)}>{L("Adicionar", "Add")}</button> {s.empty}.</p>
          )}
        </section>
      ))}
    </div>
  );
}
