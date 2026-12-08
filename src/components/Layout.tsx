import { createContext, useContext, useEffect, useState } from "react";
import type { ReactNode } from "react";
import { createPortal } from "react-dom";
import { WifiOff } from "lucide-react";
import { api, CHANGED, onReach, serverUnreachableSince } from "../lib/api";
import { useApp } from "../lib/ctx";
import { hm } from "../lib/data";

/** One quiet bar at the top of the page while the clinic server gives no answer (8 Dec 2026). Pages keep showing what
 *  they last loaded; the app asks again every 15 s, and refreshes every page as soon as the server answers. */
export function OfflineBar() {
  const { L } = useApp();
  const [since, setSince] = useState(serverUnreachableSince());
  const [busy, setBusy] = useState(false);
  useEffect(() => onReach(() => {
    const was = since; const now = serverUnreachableSince();
    setSince(now);
    if (was && !now) window.dispatchEvent(new Event(CHANGED));
  }), [since]);
  const retry = () => { setBusy(true); api("GET", "/status").catch(() => {}).finally(() => setBusy(false)); };
  useEffect(() => {
    if (!since) return;
    const t = window.setInterval(() => { api("GET", "/status").catch(() => {}); }, 15_000);
    return () => window.clearInterval(t);
  }, [since]);
  if (!since) return null;
  return (
    <div className="offline-bar" role="status">
      <WifiOff aria-hidden="true" />
      <span className="ob-text"><b>{L("Sem ligação ao servidor da clínica", "Can’t reach the clinic server")}</b>
        {L(` · desde as ${hm(new Date(since).toISOString())}. Está a ver o que já estava carregado; as alterações não são guardadas até a ligação voltar.`,
          ` · since ${hm(new Date(since).toISOString())}. You’re seeing what was already loaded; changes aren’t saved until the connection is back.`)}</span>
      <button className="btn sm" disabled={busy} onClick={retry}>{busy ? L("A tentar…", "Trying…") : L("Tentar de novo", "Try Again")}</button>
    </div>
  );
}

/** The assistant panel, when open, takes the trailing side of the content panel. */
export const AssistSlot = createContext<ReactNode | null>(null);

/** The window toolbar's centre (view switcher) and trailing (main action) areas (Foco: "view switcher in the
 *  centre, one green main action on the right", like Mail, Calendar and Notes). */
export const ToolbarSlot = createContext<{ center: HTMLElement | null; actions: HTMLElement | null }>({ center: null, actions: null });

/** Puts a page's view switcher and main action in the window toolbar. Without a toolbar (tests) they render in place. */
export function Toolbar({ center, actions }: { center?: ReactNode; actions?: ReactNode }) {
  const t = useContext(ToolbarSlot);
  return <>
    {/* The switcher also has a copy at the top of the page, shown only when the window is too narrow for it in the
        toolbar (CSS decides, so resizing never loses it). */}
    {center && t.center && createPortal(center, t.center)}
    {center && <div className={t.center ? "view-inline" : "tb-inline"}>{center}</div>}
    {actions && (t.actions ? createPortal(actions, t.actions) : <div className="tb-inline">{actions}</div>)}
  </>;
}

/** Where a page's sections go: under the page's own row in the app's sidebar (Foco, 29 Nov 2026). Null when the
 *  sidebar is hidden; the sections then show in a column of their own, so they can still be reached. */
export const SectionsSlot = createContext<HTMLElement | null>(null);

/**
 * The content panel. Pages with sections (Schedule, Finance, Settings) list them in the sidebar, under the page
 * (HIG: a sidebar with up to two levels); every page's content is one area.
 */
export function Layout({ sub, children, label }: { sub?: ReactNode; children: ReactNode; label: string }) {
  const assist = useContext(AssistSlot);
  const slot = useContext(SectionsSlot);
  const inline = sub && !slot;
  return (
    <div className={`panel ${inline ? "has-side" : ""} ${assist ? "has-assist" : ""}`}>
      {sub && slot && createPortal(<nav aria-label={label}>{sub}</nav>, slot)}
      {inline && <aside className="side" aria-label={label}><nav className="side-card">{sub}</nav></aside>}
      <main className="main" id="main"><OfflineBar />{children}</main>
      {assist && <aside className="assist-pane" aria-label="Assistant">{assist}</aside>}
    </div>
  );
}

/** A section link in the sidebar, under its page. */
export function SubItem({ on, onClick, children, count, icon }: { on: boolean; onClick: () => void; children: ReactNode; count?: number; icon?: ReactNode }) {
  return (
    <button className="sb-sub" aria-current={on ? "true" : undefined} onClick={onClick}>
      {icon}<span className="ell">{children}</span>{!!count && <span className="cnt">{count}</span>}
    </button>
  );
}
