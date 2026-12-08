import { CircleCheck, ListChecks } from "lucide-react";
import { useApp } from "../lib/ctx";
import { useAttention, groupLabel, GROUP_ORDER } from "../lib/attention";
import { Layout } from "../components/Layout";
import { Empty, SkelRows } from "../components/ui";
import { TodoRows } from "./Today";

/** A tratar (Foco, 29 Nov 2026): everything that needs someone, the most urgent first, each with its action. */
export default function Todo() {
  const { L } = useApp();
  const { items, ready } = useAttention();
  const n = items.length;
  return (
    <Layout label={L("A tratar", "To Do")}>
      <div className="wrap foco">
        <div className="foco-head"><h1><ListChecks className="foco-ic" aria-hidden="true" />{L("A tratar", "To Do")}</h1></div>
        <p className="foco-sub">{!ready ? "…" : n ? L(`${n} ${n === 1 ? "assunto" : "assuntos"} · o mais urgente primeiro`, `${n} ${n === 1 ? "item" : "items"} · most urgent first`) : L("Nada por fazer", "Nothing to do")}</p>
        {!ready && <SkelRows n={4} label={L("A carregar…", "Loading…")} />}
        {ready && n === 0 && <Empty icon={<CircleCheck />} title={L("Está tudo em dia", "All up to date")} text={L("Pedidos, lembretes, consentimentos e prazos aparecem aqui quando precisarem de si.", "Requests, reminders, consents and deadlines show up here when they need you.")} />}
        {GROUP_ORDER.map((g) => {
          const rows = items.filter((t) => t.group === g);
          if (!rows.length) return null;
          return (
            <section key={g} aria-label={groupLabel(g, L)}>
              <div className={`foco-h ${g === "urgent" ? "urgent" : ""}`}><h2>{groupLabel(g, L)}</h2><span>{rows.length}</span></div>
              <TodoRows items={rows} />
            </section>
          );
        })}
      </div>
    </Layout>
  );
}
