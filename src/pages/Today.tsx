import { PenLine, ClipboardList, FileText, MoreHorizontal, CalendarPlus, Receipt, Sun, Users, Home, CircleCheck } from "lucide-react";
import { ks } from "../lib/platform";
import { useApp, eur } from "../lib/ctx";
import { c2e } from "../lib/money";
import { useAttention, type AttentionItem } from "../lib/attention";
import {
  useApi, addDays, sameDay, hm, range, fmtDay, toneFor, kindLabel, statusLabel, blockLabel,
  type Appointment, type Therapist,
} from "../lib/data";
import { Layout, Toolbar } from "../components/Layout";
import { Badge, SkelRows } from "../components/ui";
import { NewAppointment, RecordPayment } from "../components/Sheets";
import { apptItems, openMenu } from "../components/menus";
import { patientNav } from "./Patients";
import { useEffect } from "react";
import { writeSummaryIfDue, type Summary } from "../lib/summary";

export default function Today() {
  const app = useApp();
  const { L, lang, me, openSheet, openPatient, go } = app;
  const now = new Date();
  const day0 = new Date(now.getFullYear(), now.getMonth(), now.getDate());
  // Today and tomorrow (tomorrow fills the agenda tile's spare room; 23 Nov 2026 overhaul).
  const { data: week, error } = useApi<Appointment[]>(`/appointments?${range(day0, addDays(day0, 2))}`);
  const { items: todo, ready, alerts } = useAttention();
  const { data: ths } = useApi<Therapist[]>("/therapists");

  const today = (week ?? []).filter((x) => sameDay(new Date(x.starts_at), day0)).sort((a, b) => a.starts_at.localeCompare(b.starts_at));
  const sessions = today.filter((x) => x.kind !== "block");
  const day1 = addDays(day0, 1);
  const tomorrow = (week ?? []).filter((x) => x.kind !== "block" && x.status !== "cancelled" && sameDay(new Date(x.starts_at), day1)).sort((a, b) => a.starts_at.localeCompare(b.starts_at));
  const title = (x: Appointment) => x.kind === "class" ? x.title || kindLabel("class", lang) : x.kind === "block" ? blockLabel(x.title, lang) : x.patient_name ?? "—";
  const state = (x: Appointment) => x.status !== "booked" ? x.status : new Date(x.ends_at) <= now ? "past" : new Date(x.starts_at) <= now ? "now" : "next";

  /** Payment state of a done appointment: package, paid, or still owed. */
  const pay = (x: Appointment) => x.status !== "done" || x.kind === "class" || x.kind === "block" ? null
    : x.plan_id || x.charge_waived || !x.charge_cents || (x.paid_cents ?? 0) >= x.charge_cents ? null
      : <Badge tone="warn">{L("Por pagar", "Unpaid")}</Badge>;

  const n = (k: number, one: string, many: string) => `${k} ${k === 1 ? one : many}`;
  const classes = sessions.filter((x) => x.kind === "class");
  // "Sessões hoje" counts one-to-one sessions; group classes have their own figure (audit phase C: the class was counted twice).
  const single = sessions.filter((x) => x.kind !== "class");
  const done = single.filter((x) => x.status === "done").length;
  /** Clicking a session opens what you most likely want: the patient's file (classes and blocks open their menu). */
  const open = (x: Appointment, e: React.MouseEvent | React.KeyboardEvent) => x.patient_id ? openPatient(x.patient_id) : openMenu(app, e as React.MouseEvent, apptItems(app, x));
  const upNext = sessions.find((x) => x.status === "booked" && x.kind !== "block" && new Date(x.ends_at) > now);
  const later = sessions.filter((x) => x !== upNext && x.status !== "done" && x.status !== "cancelled" && new Date(x.ends_at) > now);
  const past = sessions.filter((x) => x !== upNext && !later.includes(x));
  const forNext = upNext?.patient_id ? todo.filter((t) => t.patientId === upNext.patient_id) : [];
  // Who they are and what they have, in two lines (8 Dec 2026): written by this computer's model after a note is
  // signed, or here when there's none yet or a newer note; clinical roles only.
  const clinicalRole = me.role === "owner" || me.role === "therapist";
  const canAi = me.role === "owner" || (me.role === "therapist" && !!me.ai_enabled);
  const sumPid = clinicalRole && upNext?.patient_id ? upNext.patient_id : null;
  const sum = useApi<Summary>(sumPid ? `/patients/${sumPid}/summary` : null);
  useEffect(() => {
    if (!sumPid || !canAi || !sum.data) return;
    void writeSummaryIfDue(sumPid, sum.data, lang).then((done) => { if (done) sum.reload(); });
  }, [sumPid, sum.data, canAi, lang]); // eslint-disable-line react-hooks/exhaustive-deps
  const mins = upNext ? Math.round((new Date(upNext.starts_at).getTime() - now.getTime()) / 60000) : 0;
  const when = !upNext ? "" : state(upNext) === "now" ? L(`Agora, até às ${hm(upNext.ends_at)}`, `Now, until ${hm(upNext.ends_at)}`)
    : mins < 60 ? L(`Daqui a ${mins} min`, `In ${mins} min`) : L(`Às ${hm(upNext.starts_at)}`, `At ${hm(upNext.starts_at)}`);
  const owed = alerts?.money?.owed_cents ? L(`${eur(c2e(alerts.money.owed_cents), "pt")} por receber`, `${eur(c2e(alerts.money.owed_cents), "en")} to collect`) : "";
  const subLine = [fmtDay(now, lang).replace(/^./, (c) => c.toUpperCase()),
    single.length ? L(`${n(single.length, "sessão", "sessões")}, ${done} feita${done === 1 ? "" : "s"}`, `${n(single.length, "session", "sessions")}, ${done} done`) : L("Nada marcado", "Nothing booked"),
    classes.length ? L(n(classes.length, "aula", "aulas"), n(classes.length, "class", "classes")) : "", owed].filter(Boolean).join(" · ");
  const TODO_MAX = 6;
  const Row = ({ x, dim }: { x: Appointment; dim?: boolean }) => {
    const st = state(x);
    const isClass = x.kind === "class";
    return (
      <div role="button" tabIndex={0} className={`frow ${dim ? "dim" : ""} ${st === "now" ? "is-now" : ""}`} onClick={(e) => open(x, e)}
        onKeyDown={(e) => { if (e.key === "Enter" || e.key === " ") { e.preventDefault(); open(x, e); } }}
        onContextMenu={(e) => openMenu(app, e, apptItems(app, x))}>
        <span className="f-time num">{hm(x.starts_at)}</span>
        <span className="f-main">
          {isClass ? <Users size={14} /> : x.kind === "home" ? <Home size={14} /> : null}{title(x)}
          <span className="f-detail">{isClass ? L(`${x.attendees?.length ?? 0} de ${x.capacity} inscritos`, `${x.attendees?.length ?? 0} of ${x.capacity} booked`) : kindLabel(x.kind, lang)}</span>
          {st === "done" && pay(x)}
          {st === "no_show" && <Badge tone="warn">{statusLabel("no_show", lang)}</Badge>}
          {st === "past" && <Badge>{L("Por fechar", "Not marked")}</Badge>}
        </span>
        <span className="f-who">{st === "done" && <span className="f-state">{statusLabel("done", lang)}</span>}<i style={{ background: toneFor(ths, x.therapist_id) }} aria-hidden="true" />{x.therapist_name}</span>
        <button className="btn icon sm more" aria-label={L(`Mais ações para ${title(x)}, ${hm(x.starts_at)}`, `More actions for ${title(x)}, ${hm(x.starts_at)}`)} aria-haspopup="menu" onClick={(e) => { e.stopPropagation(); openMenu(app, e, apptItems(app, x)); }}><MoreHorizontal /></button>
      </div>
    );
  };
  return (
    <Layout label={L("Hoje", "Today")}>
      <Toolbar actions={<>
            {/* One green action per page (Foco); payments stay one click away, and in File › Record Payment… (⇧⌘P). */}
            <button className="btn icon" title={`${L("Registar pagamento…", "Record Payment…")} (${ks("⇧⌘P", "Ctrl+Shift+P")})`} aria-label={L("Registar pagamento…", "Record Payment…")} onClick={() => openSheet(<RecordPayment />)}><Receipt /></button>
            <button className="btn pri" onClick={() => openSheet(<NewAppointment />)}><CalendarPlus />{L("Nova marcação…", "New Appointment…")}</button>
      </>} />
      <div className="wrap foco">
        <div className="foco-head">
          <h1><Sun className="foco-ic" aria-hidden="true" />{L("Hoje", "Today")}</h1>
        </div>
        <p className="foco-sub">{subLine}</p>

        {error && <p className="err">{error}</p>}
        {!week && !error && <SkelRows n={5} label={L("A carregar a agenda de hoje…", "Loading today’s schedule…")} />}

        {/* The one raised card: who comes next, and what to do before they come in (Foco, 29 Nov 2026). */}
        {upNext && (
          <section className="now-card" aria-label={L("A seguir", "Up next")}>
            {/* One grid: the time hangs on the left, everything else lines up under the name (8 Dec 2026: the summary
                had looked "thrown in"). */}
            <div className="nc-grid">
              <span className="nc-time num">{hm(upNext.starts_at)}</span>
              <div className="nc-who">
                <h2>{title(upNext)}</h2>
                <p>{[when, upNext.therapist_name ? L(`${kindLabel(upNext.kind, "pt")} com ${upNext.therapist_name}`, `${kindLabel(upNext.kind, "en")} with ${upNext.therapist_name}`) : kindLabel(upNext.kind, lang)].join(" · ")}</p>
              </div>
              {upNext.patient_id && (
                <div className="nc-actions">
                  <button className="btn" onClick={() => openPatient(upNext.patient_id!)}><FileText />{L("Abrir ficha", "Open File")}</button>
                  {me.role !== "reception" && (upNext.kind === "assessment"
                    ? <button className="btn pri" onClick={() => { patientNav.tab = "anamnese"; openPatient(upNext.patient_id!); }}><ClipboardList />{L("Começar avaliação", "Start Assessment")}</button>
                    : <button className="btn pri" onClick={() => { patientNav.tab = "notes"; openPatient(upNext.patient_id!); }}><PenLine />{L("Nota de evolução", "Progress Note")}</button>)}
                </div>
              )}
              {((sumPid && sum.data?.text) || forNext.length > 0) && (
                <div className="nc-body">
                  {sumPid && sum.data?.text && (
                    <div className="nc-sum" title={L("Escrito automaticamente a partir da ficha, depois da última nota assinada. Confirme na ficha.", "Written automatically from the file, after the last signed note. Check the file.")}>
                      <span className="nc-cap">{L("Resumo", "Summary")}</span>
                      <p>{sum.data.text}</p>
                    </div>
                  )}
                  {forNext.length > 0 && (
                    <ul className="nc-list" aria-label={L("Antes de começar", "Before you start")}>
                      {forNext.map((t) => <li key={t.key}><button onClick={t.act}><span className="trow-ic" aria-hidden="true">{t.icon}</span>{t.text}{t.detail && <span className="f-detail">{t.detail}</span>}</button></li>)}
                    </ul>
                  )}
                </div>
              )}
            </div>
          </section>
        )}

        {week && (
          <section aria-label={L("Agenda de hoje", "Today’s schedule")}>
            <div className="foco-h"><h2>{L("Agenda", "Schedule")}</h2><button className="linkbtn" onClick={() => go("schedule")}>{L("Ver agenda", "Show Schedule")}</button></div>
            {sessions.length === 0 ? <p className="foco-quiet">{L("Nada marcado para hoje.", "Nothing booked today.")}</p> : (
              <div className="frows">
                {/* One list in time order (HIG: predictable order); what has already happened is dimmed. */}
                {[...later, ...past].sort((a, b) => a.starts_at.localeCompare(b.starts_at)).map((x) => <Row key={x.id} x={x} dim={past.includes(x)} />)}
                {!later.length && !past.length && <p className="foco-quiet">{L("Mais nada marcado para hoje.", "Nothing else booked today.")}</p>}
              </div>
            )}
            {tomorrow.length > 0 && <p className="foco-quiet">{L(`Amanhã: ${n(tomorrow.length, "marcação", "marcações")}, a primeira às ${hm(tomorrow[0].starts_at)}.`, `Tomorrow: ${n(tomorrow.length, "appointment", "appointments")}, the first at ${hm(tomorrow[0].starts_at)}.`)}</p>}
          </section>
        )}

        <section aria-label={L("A tratar", "To Do")}>
          <div className="foco-h"><h2>{L("A tratar", "To Do")}</h2>{todo.length > TODO_MAX ? <button className="linkbtn" onClick={() => go("todo")}>{L(`Ver os ${todo.length}`, `Show All ${todo.length}`)}</button> : <span>{todo.length || ""}</span>}</div>
          {!ready ? <SkelRows n={2} label={L("A carregar…", "Loading…")} /> : todo.length === 0 ? (
            <p className="foco-quiet"><CircleCheck size={14} style={{ color: "var(--ok)", verticalAlign: -2, marginRight: 6 }} />{L("Está tudo em dia.", "All up to date.")}</p>
          ) : <TodoRows items={todo.slice(0, TODO_MAX)} />}
        </section>
      </div>
    </Layout>
  );
}

/** A tratar rows: an open circle, what to do, a quieter line, and the action as a button (Today and the A tratar page). */
export function TodoRows({ items }: { items: AttentionItem[] }) {
  return (
    <div className="frows todo">
      {items.map((t) => (
        <div key={t.key} className={`trow ${t.group === "urgent" ? "urgent" : ""}`}>
          <span className="trow-ic" aria-hidden="true">{t.icon}</span>
          <span className="f-main">{t.text}{t.detail && <span className="f-detail">{t.detail}</span>}</span>
          <button className="btn sm" onClick={t.act}>{t.verb}</button>
        </div>
      ))}
    </div>
  );
}
