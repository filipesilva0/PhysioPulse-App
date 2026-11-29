import { createContext, useContext } from "react";
import type { ReactNode } from "react";
import { createPortal } from "react-dom";

/** The assistant panel, when open, takes the trailing side of the content panel. */
export const AssistSlot = createContext<ReactNode | null>(null);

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
      <main className="main" id="main">{children}</main>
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
