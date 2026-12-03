import type { ReactNode } from "react";
import { BellRing, FileSignature, HandCoins, HardDrive, Inbox, MessageSquareWarning, MonitorSmartphone, Package, Pill, TrendingDown } from "lucide-react";
import { useApp, eur, type AppCtx } from "./ctx";
import { c2e, planName } from "./money";
import { useApi, fmtDate, consentLabel, testName, type Alerts } from "./data";
import { remindersNav, type ReminderDay } from "../components/Reminders";
import { ComplaintsLog } from "../components/ClinicSheets";
import { settingsNav, whenLabel } from "../pages/Settings";

/** Where an item belongs on the A tratar page (Foco, 29 Nov 2026): the most urgent first. */
export type AttentionGroup = "urgent" | "requests" | "patients" | "money" | "clinic";
export type AttentionItem = {
  key: string; group: AttentionGroup; icon: ReactNode; text: string;
  /** A second, quieter line (who or when). */
  detail?: string;
  /** The action on the row's button, named by what it does (HIG: verbs, "…" when it asks for more). */
  verb: string; act: () => void;
  /** The patient it's about, when there is one (Today shows these on the next patient's card). */
  patientId?: string;
};

const n = (k: number, one: string, many: string) => `${k} ${k === 1 ? one : many}`;

/** Everything that needs someone's attention, from /alerts and /reminders. The server decides what each role sees. */
export function useAttention(): { items: AttentionItem[]; ready: boolean; alerts: Alerts | null } {
  const app = useApp();
  const { data: alerts } = useApi<Alerts>("/alerts");
  const { data: rem } = useApi<ReminderDay>("/reminders");
  return { items: alerts ? attentionItems(app, alerts, rem ?? null) : [], ready: !!alerts, alerts: alerts ?? null };
}

export function attentionItems(app: AppCtx, alerts: Alerts, rem: ReminderDay | null): AttentionItem[] {
  const { L, lang, go, openSheet, openPatient } = app;
  const out: AttentionItem[] = [];
  const day = (iso: string, l: "pt" | "en") => fmtDate(iso, l, { day: "numeric", month: "short" });
  const file = L("Abrir ficha", "Open File");

  alerts.complaints?.forEach((c) => {
    const who = c.complainant ? L(` de ${c.complainant}`, ` from ${c.complainant}`) : "";
    out.push({
      key: "complaint-" + c.id, group: c.working_days_left <= 1 ? "urgent" : "clinic", icon: <MessageSquareWarning />,
      text: L(`Responder à reclamação${who}`, `Answer the complaint${who}`),
      detail: c.working_days_left < 0 ? L(`O prazo da ERS passou a ${day(c.due_on, "pt")}`, `ERS deadline passed on ${day(c.due_on, "en")}`)
        : c.working_days_left === 0 ? L("O prazo da ERS termina hoje", "ERS deadline is today")
          : L(`${c.working_days_left === 1 ? "Falta 1 dia útil" : `Faltam ${c.working_days_left} dias úteis`} (prazo da ERS: ${day(c.due_on, "pt")})`,
            `${n(c.working_days_left, "working day", "working days")} left (ERS deadline: ${day(c.due_on, "en")})`),
      verb: L("Responder…", "Answer…"), act: () => openSheet(<ComplaintsLog open={c.id} />),
    });
  });
  if (alerts.backup) {
    const bk = alerts.backup;
    out.push({
      key: "backup", group: bk.state === "failed" ? "urgent" : "clinic", icon: <HardDrive />,
      text: bk.state === "failed" ? L("A última cópia de segurança falhou", "The last backup failed")
        : bk.state === "unknown" ? L("Não há notícias das cópias de segurança", "No news from the backups")
          : L("A cópia de segurança está atrasada", "The backup is late"),
      detail: bk.last_ok ? L(`Última que correu bem: ${whenLabel(bk.last_ok, L)}`, `Last good one: ${whenLabel(bk.last_ok, L)}`) : L("Ainda não há nenhuma", "None yet"),
      verb: L("Ver servidor", "Show Server"), act: () => { settingsNav.sec = "server"; go("settings"); },
    });
  }
  if (alerts.booking_requests) out.push({
    key: "requests", group: "requests", icon: <Inbox />,
    text: L(`Responder a ${n(alerts.booking_requests, "pedido de marcação", "pedidos de marcação")}`, `Answer ${n(alerts.booking_requests, "booking request", "booking requests")}`),
    detail: L("Feitos no site", "Made on the website"), verb: L("Ver pedidos", "Show Requests"), act: () => go("schedule"),
  });
  const remTodo = rem?.items.filter((i) => !i.sent_at && i.prefers !== "none").length ?? 0;
  if (remTodo) out.push({
    key: "reminders", group: "requests", icon: <BellRing />,
    text: L(`Enviar ${n(remTodo, "lembrete", "lembretes")} para amanhã`, `Send ${n(remTodo, "reminder", "reminders")} for tomorrow`),
    verb: L("Ver lembretes", "Show Reminders"), act: () => { remindersNav.open = true; go("schedule"); },
  });
  alerts.devices?.forEach((d) => out.push({
    key: "device-" + d.id, group: "requests", icon: <MonitorSmartphone />,
    text: L(`${d.requested_by_name ?? "Alguém"} quer entrar num dispositivo novo`, `${d.requested_by_name ?? "Someone"} wants to sign in on a new device`),
    detail: L(`Código ${d.code}`, `Code ${d.code}`), verb: L("Rever…", "Review…"), act: () => { settingsNav.sec = "devices"; go("settings"); },
  }));
  alerts.worse_scores?.forEach((w) => out.push({
    key: "score-" + w.patient_id + w.test_code, group: "patients", icon: <TrendingDown />, patientId: w.patient_id,
    text: L(`Rever o tratamento de ${w.name}`, `Review ${w.name}’s treatment`),
    detail: L(`${testName(w.test_code, "pt")} piorou (${w.previous} → ${w.score})`, `${testName(w.test_code, "en")} got worse (${w.previous} → ${w.score})`),
    verb: file, act: () => openPatient(w.patient_id),
  }));
  alerts.consents_missing.forEach((c) => out.push({
    key: "consent-" + c.patient_id, group: "patients", icon: <FileSignature />, patientId: c.patient_id,
    text: L(`Pedir a ${c.name} que assine`, `Ask ${c.name} to sign`),
    detail: c.missing.map((k) => consentLabel(k, lang).split(" (")[0]).join(", "),
    verb: file, act: () => openPatient(c.patient_id),
  }));
  alerts.consents_expiring.forEach((c) => out.push({
    key: "consent-exp-" + c.patient_id + c.kind, group: "patients", icon: <FileSignature />, patientId: c.patient_id,
    text: L(`Renovar o consentimento de ${c.name}`, `Renew ${c.name}’s consent`),
    detail: L(`Expira a ${day(c.expires_on, "pt")}`, `Expires ${day(c.expires_on, "en")}`), verb: file, act: () => openPatient(c.patient_id),
  }));
  alerts.prescriptions?.forEach((p) => out.push({
    key: "rx-" + p.prescription_id, group: "patients", icon: <Pill />, patientId: p.patient_id,
    text: p.remaining <= 2 ? L(`A prescrição de ${p.name} está a acabar`, `${p.name}’s prescription is ending`) : L(`A prescrição de ${p.name} vai expirar`, `${p.name}’s prescription will expire`),
    detail: p.remaining <= 2 ? L(p.remaining === 1 ? "Resta 1 sessão" : `Restam ${p.remaining} sessões`, n(p.remaining, "session left", "sessions left"))
      : L(`Expira a ${day(p.valid_until!, "pt")}`, `Expires ${day(p.valid_until!, "en")}`),
    verb: file, act: () => openPatient(p.patient_id),
  }));
  alerts.plans_low?.forEach((p) => out.push({
    key: "plan-" + p.patient_id + (p.expires_on ?? "") + p.remaining, group: "patients", icon: <Package />, patientId: p.patient_id,
    text: L(`O ${planName(p, "pt")} de ${p.name} está a acabar`, `${p.name}’s ${planName(p, "en")} is ending`),
    detail: p.expires_on ? L(`Expira a ${day(p.expires_on, "pt")}, restam ${p.remaining}`, `Expires ${day(p.expires_on, "en")}, ${p.remaining} left`) : L(p.remaining === 1 ? "Resta 1" : `Restam ${p.remaining}`, `${p.remaining} left`),
    verb: file, act: () => openPatient(p.patient_id),
  }));
  if (alerts.money?.owed_cents) out.push({
    key: "money", group: "money", icon: <HandCoins />,
    text: L(`Receber ${eur(c2e(alerts.money.owed_cents), "pt")}`, `Collect ${eur(c2e(alerts.money.owed_cents), "en")}`),
    detail: L(`De ${n(alerts.money.owed_patients, "utente", "utentes")}`, `From ${n(alerts.money.owed_patients, "patient", "patients")}`),
    verb: L("Ver finanças", "Show Finance"), act: () => go("finance"),
  });
  return out;
}

export const groupLabel = (g: AttentionGroup, L: (pt: string, en: string) => string) => ({
  urgent: L("Urgente", "Urgent"), requests: L("Pedidos e lembretes", "Requests and Reminders"), patients: L("Utentes", "Patients"),
  money: L("Dinheiro", "Money"), clinic: L("Clínica", "Clinic"),
}[g]);
export const GROUP_ORDER: AttentionGroup[] = ["urgent", "requests", "patients", "clinic", "money"];
