# Design

The owner requires **Apple Human Interface Guidelines** compliance on every UI change and the look below.

## Foco (29 Nov 2026) — the current look; it replaces the rules further down where they differ
Owner, after rejecting the 23 Nov teal redesign and two rounds of mock-ups (`/mnt/project-files/design-options/`): "i like the main page of 3" (round 2, *Foco*), then "podes aplicar. tem cuidado com todas as indicações da apple hig." Styles: `src/styles/foco.css`, loaded after `app.css` and scoped to the desktop (the phone app keeps its look).
- **Sidebar on the leading side** (HIG sidebar; 252 px, inset with 14 px corners on `--side`): Procurar (⌘F), then the pages (Hoje, Agenda, A tratar, Utentes; owner-only pages under a "Gestão" heading), and the profile at the bottom (opens the profile menu upwards). A page's sections (Agenda, Finanças, Definições) show indented under its row: **two levels at most**. `Layout` portals them there through `SectionsSlot`; with the sidebar hidden they fall back to a sections column.
- **The sidebar can be hidden:** toolbar button (leading), View › Show/Hide Sidebar, **⌃⌘S** (Windows Ctrl+Alt+S). Remembered between launches. In a browser under 760 px it hides.
- **Toolbar** over the content: leading = sidebar toggle, Back/Forward, recording pill; trailing = assistant (and the Windows ≡ menus and caption buttons). No page title, no pills. On the Mac the traffic lights sit in the sidebar's top (46 px); with the sidebar hidden the toolbar leaves 84 px for them.
- **New page "A tratar"** (`pages/Todo.tsx`, ⌘3): everything that needs someone, grouped Urgente › Pedidos e lembretes › Utentes › Clínica › Dinheiro, each row with an open circle and its action button. One source for Today, this page and the sidebar count: `useAttention()` in `lib/attention.tsx` (from /alerts and /reminders; the server decides what each role sees). The count turns red only when something is urgent.
- **Page shortcuts:** ⌘1 Hoje, ⌘2 Agenda, ⌘3 A tratar, ⌘4 Utentes, ⌘5 Finanças, ⌘6 Equipa.
- **Hoje** is one centred 760 px column (no bento, it scrolls): title with its icon, one grey line (date · sessions, done · classes · amount to collect), then **the one raised card** (next or current patient: time, name, when/with whom, Abrir ficha + Nota de evolução, and that patient's open items), then **Agenda** (rows: time, name, kind, therapist dot; later first, past ones greyed; ⋯ on hover; a line for tomorrow) and **A tratar** (first 6, "Ver os N").
- **Section headings** are the body size, bold, in the accent, over a hairline (red for Urgente). The patient file's Resumo uses the same: one column, no tiles.
- **Green is the only accent** (`--teal` now holds it: #1E7F4E light, #4FD18B dark; `--teal-text` #1A7346 for text in light mode). Red only for urgent things and for today's date (as in Calendar). Therapists keep their own colours.
- **Surfaces:** white canvas (#1E1E1F dark); grouped content on quiet grey boxes (`--group`), no shadows; only the next-patient card, sheets, menus and the assistant are raised.
- **Type:** the system font everywhere (Barlow is gone from the app), body 13 pt on the Mac, page titles bold. **Controls:** 30 px capsules on a quiet fill; green fill only for the one main action of a view.
- **Known deviation:** Settings stays a page in the main window (the HIG prefers a separate Settings window); it opens with ⌘, from the app menu and its sections sit in the sidebar like the other pages.

- **Foco everywhere (3 Dec 2026, app 0.19.0, critique items 9–17):**
  - **Toolbar slots** (`Layout.tsx › Toolbar`, `ToolbarSlot`): a page puts its view switcher in the toolbar's centre and its actions (one green, the rest plain symbols) at the trailing edge. `Head`'s children go there automatically. Under 1240 px the switcher moves to the top of the page (`.view-inline`), so nothing is cut off at 1024 px.
  - **Every page is the Foco column** (`wrap foco`, 760 px; Finanças 1040 px for its tables): big title (with the page symbol on top-level pages), one grey line, green section headings over a hairline, plain rows. `.rows`, `.tile` and `.card.pad` lose their grey boxes inside it (`foco.css`).
  - **Patient file:** views Resumo · Anamnese · Evolução · Testes · Documentos · Pagamentos in the toolbar (Documentos = Prescrições + Consentimentos + Ficheiros, one under the other); Nova marcação and ⋯ as symbols next to the green action (Começar avaliação / Nota de evolução / Consentimentos). Header: name, "n.º · age · phone · therapist", the complaint, one line of facts; missing consents fold into one notice with "Assinar…".
  - **Agenda › Lista** is the first view: today and the next two weeks, day by day (big date, Hoje/Amanhã/weekday), appointments in time order with past ones dimmed, and **free time as a green row** ("Livre até às 15:00 com Ana", ≥ 60 min, from now on, inside opening hours) that books with one click. Dia/Semana/Mês in the toolbar; therapist chips next to Nova marcação. Week and Day dim past appointments; week cards show only the time.
  - **Sidebar:** the current page's sections are a group of their own after the pages, so opening or leaving a page never moves the rows above it.
  - **Settings › Geral** no longer repeats the sidebar's sections. **Sign-in** uses the Foco green.
  - Still open: a separate Settings window (see Known deviation above).

- **Read first, then edit (3 Dec 2026, app 0.21.0, critique item 16):**
  - **Anamnese** reads like a document: green headings Queixa e objetivos · Saúde · Regiões e sintomas · Sinais de alerta, each with **Editar** at the trailing edge, and label/value rows (empty fields are left out; red flags in red with a warning symbol). Editar opens the whole form scrolled to that section, with the caret at the end of its first field, and a bar pinned to the bottom with the status, **Cancelar** and **Guardar**. An empty anamnesis, or one with unsaved changes kept from before, opens straight in the form.
  - **Evolução keeps the note in the page, not in a sheet** (Claude's call): the therapist writes while reading the earlier notes below, and a sheet would hide them; the note also autosaves as a draft. It follows the Foco rules instead: green heading "Nova nota · 2 de dezembro" with the template pop-up, a hairline over the buttons, AI tools on the leading side, Guardar rascunho and the green **Assinar nota…** at the trailing end. Sessões gravadas and Notas anteriores have green headings with their count.

- **Anamnese redesign (8 Dec 2026, app 0.25.0):** under the file header, one grey line ("Anamnese de adulto · 7 de 10 secções · atualizada por …") with an Adulto/Criança segmented control at the trailing edge, then a row of capsule chips, one per section (filled ones plain, empty ones outlined with +). Each section is a green heading with Editar; empty ones say "Ainda nada. Adicionar …" with what goes there. Editar opens only that section in a quiet grey box (`--group`, 12 px corners): chips for lists (with "Outro…"), segmented controls for single choices (click again to clear), small fields, and a footer with the hint, Ditar, Cancelar and Guardar. Red flags are rows with Não/Sim (Sim fills red). Other sections' Editar are dimmed while one is open.

## The public website (8 Dec 2026) — `server/portal/static/site.css`
Owner: "redesign the clinics website so it looks more like the apps, and less ai". Replaces the teal-top look (23 Nov) and the Manrope type.
- **Structure from Foco:** a plain bar (mark + name, Início · Serviços e preços · Equipa as text links, the current one bold; EN; one green "Pedir marcação" capsule), then **one centred 760 px column** on every page: bold title, one grey line, **green section headings over a hairline** and plain rows (label/value, price lists, hours, team). Footer: small grey text over a hairline.
- **Colours shared with every app** (owner, 8 Dec 2026: "everything has to be concordant, all apps and the website"; picked the Mac's green over sage): the Foco green `#1E7F4E` (dark `#4FD18B`, text on it `#06210F`) is the only accent; Mac neutrals for text (`#1D1D1F`, `#5E5E63`) and groups (`#F5F5F7`); white page; dark mode **graphite** like the Mac (`#1E1E1F` page, `#2A2A2C` rows, `#323234` fields), never pure black. Filled fields with 12 px corners and pill buttons as on the iPhone. Red only for errors. The Mac sign-in's dark paper is graphite too.
- **One raised element per page at most:** on Início the "O que precisa?" grouped list (the three visits with prices, then Pedir marcação + Todos os preços); on Pedir marcação the service choice. No other boxes: the patient area's `.card`s are plain sections with green headings.
- **Controls:** capsule buttons (green fill only for the main action), filled text fields, "Período do dia" as a segmented control, radio rows in a grouped list.
- **Type:** the system font (San Francisco on Apple devices, Segoe UI on Windows), 18 px body for older patients, 40–44 px titles (32–34 on phones), tabular figures for prices and hours.
- **Not allowed:** gradients, glass, shadows (except the selected segment), illustrations or the big mark, emoji or decorative icons, colour blocks, rounded cards for every section, giant display type.

## Overhaul step 2 (23 Nov 2026)
- **Patient file opens on Resumo** (everyone; reception sees only appointments, prescriptions and consents): complaint, goals, regions and red flags (red band), the last two signed notes, next appointments, active prescriptions, each consent's state, latest test scores. Read-only; each card's button opens its tab. Built from the file the server already sent. Another page can open a file on a tab with `patientNav.tab` (`pages/Patients.tsx`).
- **Today › A seguir** replaces "O seu dia": the next or current person (time, name, therapist · kind) with **Abrir ficha** and **Nota de evolução**; the quarter-hour strip stays under it with the current quarter outlined. "Agenda de hoje" uses its spare room for **Amanhã**. Done rows are grey with a green tick; the only tags left are "Por pagar" and "Por fechar". "A tratar" icons are grey unless something is overdue (red). The ↗ buttons became "Ver agenda" / "Ver tudo".
- **Agenda:** one toolbar row under the title (‹ Hoje › · Dia/Semana/Mês · therapists on the trailing side); Nova marcação stays in the header.
- **Sections column** hugs its items (no full-height card). Settings groups it like the overview (Clínica, Sistema) and shows devices waiting as a count.
- **Note scales not yet measured** show an empty grey track and "Por medir".
- **Assistant** opens with one line and the suggestions; the model name is only in Settings.
- **Two-step code boxes** take fast typing, paste and autofill into any box.

## Overhaul step 1 (23 Nov 2026)
Owner: "i dont like the design and overall ui/ux … lets go, i trust you". Plan and reasons: `UX-REVIEW-2026-11-23.md`. This replaces the matching rules below.
- **Title bar:** leading = profile, assistant, Back/Forward, recording pill; centre = page pills, **always with their names** (only a browser window ≤900 px drops them); trailing = **one Menu button (≡)** next to the Windows caption buttons. It lists Ficheiro, Editar, Ver, Ir, (Janela), Ajuda; each opens its items towards the window (← opens, → goes back, ↑↓ move, Esc closes). Same command ids and shortcuts. macOS keeps the native menu bar and shows no ≡.
- **Settings left the title bar:** it is in the profile menu (Definições… Ctrl+,) and in the menus; the avatar gets a teal ring while Settings is open.
- **Type scale (tokens in `app.css`):** `--fs-cap` 12, `--fs-sub` 13, `--fs-body` 14, `--fs-head` 17, `--fs-title2` 22, `--fs-title` 28 (and `--fs-xs` 10). The native Mac app is one step smaller (11/12/13/15/20/26), as the HIG's 13 pt body. Never write a px font size; pick a token.
- **One secondary grey:** `--text3` is now an alias of `--text2`.
- **Corners (tokens):** `--r-sm` 8 (controls, menu rows), `--r-md` 12 (fields, menus, inner boxes), `--r-lg` 20 (cards), `--r-xl` 24 (tiles), 999 capsules. Never write a px radius.
- **Menus are solid** (`--raise`), rows 28 px tall.

## The look (overhaul, 12–13 Nov 2026)

Owner: "overhaul the appearance of the app by using this image and the phone app as examples … the accent color should be teal. avoid ai looking designs" (reference: a light finance dashboard with page pills at the top, white cards on a light grey canvas, capsule buttons, one orange filled button — `references/desktop-ref-dashboard.jpg`). Replaces the Lotus frosted frame, the painted wallpaper and the page colours.

- **One flat canvas** (`--canvas` #ECEBE7 light, #121413 dark) from the title bar down, on every platform: no wallpaper, no grain, no frosted tint, no inset panel. Menus, sheets and toasts are solid.
- **Title bar (60 px)**, three parts (owner, 13 Nov 2026): leading = **round profile, Settings and assistant buttons**, then Back/Forward and the recording pill; **centre = the pages as pills** (icon in a circle + name; current page: white pill, teal circle); trailing = the in-window menus (Ficheiro, Editar, Ver, Ir, Ajuda) **on the same line as the Windows caption buttons** (top-right, 44 px tall). **No logo and no sidebar toggle anywhere** (button, View menu item and ⌃⌘S are gone; the sections column is always shown). **No left rail.** When there isn't room (≤1340 px with menus, ≤1100 px always) only the current pill keeps its name; the others show the icon with the name as tooltip and accessible label. In the browser below 760 px the pills become a floating bar at the bottom, like the phone's.
- **Teal is the only accent** (`--teal` #0B7A70 / #45C6B6; `--teal-text` #08665E for teal text in light mode so it passes 4.5:1). No page colours: `--c-*` all point to teal. Selection that isn't an action (selected day, current hour, active chip, "Agora") is **near-black ink** (`--ink`), as on the phone. Therapists keep their own quiet colours on the schedule (`--t1…--t5`) because they tell people apart. Initials are one grey style (no colour per person).
- **AI** is labelled with words and its icon; no violet (`--ai` is a neutral ink).
- **White cards, 20 px corners** (tiles 24 px), a barely visible shadow, no outlines. **Sections column** (Agenda, Finanças, Definições): a white rounded card down the leading side (248 px), like the bento boxes; the current section has a light teal fill and a teal icon (owner chose this on 13 Nov after rejecting a row of section capsules). Settings keeps its own layout (narrow centred column).
- **The assistant floats in front of everything** (owner, 13 Nov: "not a side panel, but a new panel in front"): a 420 px panel under its button, top-left; ✕, Esc or the button closes it. It no longer takes a column.
- **Capsule buttons** 36 px (white; teal for the one main action), round 36 px icon buttons, 38 px fields with 12 px corners, capsule segmented controls on a darker track, outlined status tags with a dot.
- **Summary figures** sit in one white card side by side with hairlines between them (no icons or trend arrows).
- **Today is a bento that fills the window and never scrolls** (owner, 12 Nov: "too much empty space … I like the bento boxes in resumo finanças … not a scrollable page, but a view more"): "O seu dia" (dark teal tile, a bar per quarter-hour 08–20 h, filled when booked), the figures card, "Agenda de hoje" and "A tratar". Each list shows only the rows that fit (`useFit` in `pages/Today.tsx`) and ends in "Mais N · Ver agenda / Ver tudo"; the ↗ buttons do the same (A tratar opens a sheet with the full list).
- Page titles 28 px bold, subtitle 13.5 px grey; section titles 16 px.

## Apple HIG rules applied (keep them)

**Type and layout**
- System font; 13 pt body, 22 pt page titles, 15 pt section titles, 11–12 pt labels. Tabular numbers for money and times.
- Page headers stick to the top and blur the content under them (scroll-edge effect) instead of a solid bar.

**Toolbar and menus**
- Title bar: no page title, no app or clinic name and no search field; the pages are pills in its centre. Leading: sidebar toggle, Back/Forward (and the in-window menus on Windows). Trailing: assistant (owner). Find (⌘F) opens a floating search field.
- One bar, integrated with the OS (owner, 11 Nov 2026). macOS: overlay title bar, traffic lights over the frosted bar, hidden title. Windows: no OS caption strip (`set_decorations(false)` in `lib.rs`); the frosted bar draws the Windows 11 caption buttons (`WinCaption` in `App.tsx`: 46 px, Minimize / Maximize-Restore / Close, Close red on hover) and keeps drag, double-click to maximise, Snap, shadow and rounded corners. The Windows menus have no app-name menu: Settings and Lock end File, About ends Help.
- Full menu bar in HIG order: App (About, Settings… ⌘,, Lock), File, Edit, View, Go, Window, Help. **Every toolbar action exists in a menu, with a shortcut.** macOS gets the native menu bar; Windows/preview get in-window menus.
- Menus work from the keyboard: ↑↓ items, ←→ switch menus, Home/End, Esc.
- Shortcuts: ⌘N New Appointment, ⇧⌘N New Patient, ⇧⌘P Record Payment, ⌘F Find, ⌘Z Undo, ⌘, Settings, ⌃⌘Q Lock, ⌥⌘A Assistant, ⌘[ Back, ⌘] Forward, ⌘1–5 pages. Windows uses Ctrl (and Ctrl+Alt+A for the assistant, Alt+←/→ for Back/Forward, Ctrl+L to lock).
- Help › Keyboard Shortcuts lists them all.
- Context menus (right-click, and the ⋮ button) on appointments: Open File, Progress Note…, Record Payment…, Call, Reschedule…, Cancel Appointment….

**Controls and copy**
- Buttons that open a window/sheet end in "…". English labels Title Case; Portuguese sentence case. Destructive actions name the action ("Cancel Appointment", "Deactivate").
- One or two accent (filled) buttons per view at most.
- Segmented controls for view switching (Day/Week/Month, patient tabs). Switches only in grouped settings rows; checkboxes elsewhere.
- Disable the primary button until required fields are filled; inline errors that say how to fix it.
- Sortable table headings (click to sort, again to reverse), alternating rows.

**Feedback**
- **Undo** for anything reversible: a frosted note at the top with an Undo button; Edit › Undo names the action ("Undo Decline Request"). Pass the label as the 3rd argument of `toast()`.
- **Alerts** only for irreversible actions; app icon on top; for destructive ones there's no default button and Cancel gets focus.
- **Sheets** (modal to the window) for forms: Cancel + one action, Esc cancels.
- Empty states say what's missing and offer the next step as a button.
- AI output is always labelled, shows specific progress text ("Reading the amount, date and supplier from the receipt…"), and offers Use/Retry/Discard or Apply/Cancel.

**Accessibility and environment**
- Light/dark follows the system by default; Settings › Appearance can force Light or Dark (owner, 9 Nov 2026; `src/lib/theme.ts`, `data-theme` on <html>, and the window frame via the `set_theme` command). Respect Reduce Transparency (solid surfaces), Increase Contrast, Reduce Motion.
- Every icon-only button has an accessible label and a tooltip (page pills show their shortcut).
- The window restores its previous state on launch (sections column, last patient).
- Window minimum 1024×640.

## Patterns in code

- **Dates and times**: never `<input type="date|time">` (they follow the computer's region, e.g. US "11/09/2026" and "05:00 PM"). Use `<DateInput>` (always dd/mm/aaaa, typed or from the calendar button, ↑/↓ change a day) and `<TimeInput>` (24-hour pop-up) from `components/ui.tsx`. Values stay ISO.
- **Sheets don't close on a click outside** — only Cancel/Close or Esc — so typed details are never lost.

- Strings: `const { L } = useApp(); L("Pré-visualização", "Preview")`.
- New sheet: build it with `<Sheet title action onAction>` from `components/ui.tsx`; open with `openSheet(<MySheet />)`.
- Confirmation: `confirm({ title, text, action, destructive, onConfirm })`.
- **Deletes are held, not clicked** (owner, 8 Nov 2026): anything that deletes data uses a 5-second hold button — `confirm({ …, hold: true })`, `<Sheet hold>` or `<HoldButton label onDone />` from `components/ui.tsx`. The red fill grows from the leading edge; letting go early cancels and says “Hold for 5 seconds”. Works with mouse, touch, Space and Enter. Undo-able removals (waitlist, class list, a test just recorded) keep their Undo note instead.
- Feedback: `toast(message, undoFn?, undoLabel?)`.
- Context menu: `openMenu(app, event, items)` from `components/menus.tsx`.
- New menu command: add the id to `menus` in `App.tsx`, to `run()` in `App.tsx`, and to `src-tauri/src/menu.rs`.
- Before calling UI work done: screenshot it in light and dark, at 1440×900 and at a narrow width.

## The iPhone app, sage look (8 Dec 2026, iPhone 1.1.0) — changes the colours and sign-in of the native app below
Owner sent two reference screens (a grouped profile/settings list and a sign-up screen) "JUST as examples of how i want the ios app to be", and: "Log-in sign up should be the secondary option, log in should be the first to open." Their content and branding aren't copied; the look is. Everything else in the section below still holds (system tabs, stacks, sheets, lists, haptics, 44 pt).
- **Palette** (`Core/Theme.swift`, light / dark): accent **Foco green** #1E7F4E / #4FD18B (also `AccentColor`; was sage #55765A / #9CC2A0 until 8 Dec: owner wants every app and the website concordant); text on it #FFFFFF / #06210F; headings **ink** #26342A / #ECECEC; **page** #F6F5F0 / #1E1E1F behind every `List`/`Form` (`.pageBackground()`); **card** #FFFFFF / #2A2A2C for list rows (each list's content sits in a `Group` with `.listRowBackground(Theme.card)`); **field** fill #E2E8DF / #323234; **muted** symbols #5A6B5E / #B4B4B8. Contrast checked: sage on white 5.1:1, on the page 4.7:1, dark accent on the dark page 9:1 and on dark rows 7.8:1, muted symbols on the field 4.6:1 / 7.2:1, ink on the page 12:1.
- **Dark mode is never pure black** (owner, 8 Dec: "dark mode cant actually be pitch black"): neutral **graphite** like the Mac app and the website (owner rejected the green-tinted #141916 on 8 Dec: "i dont like that color at all"), with the sage accent.
- **Sign-in screens** (`SignInView`): content centred vertically (a little above the middle; owner: the log in was "weirdly tucked to the top"), the centred logo (`Logo` template image, the app icon's hand-on-a-pulse mark), a title and one line under it, rounded filled fields (`IconField`, 52 pt, 14 pt continuous corners, leading SF Symbol, Show/Hide on passwords), one full-width **pill** button (`PillButtonStyle`, 52 pt, dims and shrinks 2 % the moment a finger lands, spinner while working). It **opens on Entrar**; "Ainda não tem conta? **Criar conta**" at the bottom leads to sign-up with the owner's invite code (`POST /auth/signup`), and "Já tem conta? Entrar" leads back. The server address is a field only until the app knows it; then it's a small "Servidor" link under the button that opens a native sheet.
- **Lock screen:** logo, initials avatar, name and email, pill "Desbloquear com Face ID", "Entrar com outra conta" as a text button.
- **Definições:** profile header (initials avatar, name, email, role), then grouped sections with leading symbols in the accent, trailing values and chevrons (Conta: Este iPhone ›, Idioma ›; Atualizações: Versão, Abre até, Procurar atualizações, Como atualizar ›; Terminar sessão… in red). Pushed screens instead of sheets for "Este iPhone" and "Como atualizar".
- The recording sheet's main button is the pill too; its secondary buttons are capsule-bordered.

## The iPhone app, native (3 Dec 2026) — replaces the phase 5 look below
Owner: system navigation, native stack, native tabs, native sheets, nothing custom unless asked; touch-down feedback; dragged things follow the finger; 44 pt targets; haptics only when something happens.
- **SwiftUI system components only:** `TabView` (Hoje · Agenda · Utentes · Definições, SF Symbols), a `NavigationStack` per tab, `List`/`Form` in the grouped style, `.sheet` for the note, recording and update steps, `.confirmationDialog` for confirmations, `.alert` for errors, `.searchable` for patients, `.swipeActions` (Realizada leading, Faltou trailing, Repor), `.refreshable`, `ContentUnavailableView` for empty states. No custom button styles (system ones highlight on touch-down). The only colour is the **Foco green accent** (`AccentColor`: #1E7F4E light, #4FD18B dark); red only for today's date in the Agenda and for red flags; orange for things running out.
- **Large titles** on Hoje, Utentes and Definições; inline titles on pushed screens and on Agenda (its date picker sits in the title).
- **Haptics** (`.sensoryFeedback`): success when a session is marked, a note saved or signed, a device approved, a recording reaches the server; start when a recording starts; error when a write fails. Nothing on navigation or plain taps.
- **Text:** the system font with Dynamic Type; every string through `L(pt, en)`; Portuguese sentence case, English Title Case on buttons.
- Sliders in notes show "—" until moved (not measured) and have a 44 pt clear button.

## The iPhone app (phase 5, 12 Nov 2026) — retired 3 Dec 2026

Owner: "be a little more faithful to the example images" — `references/phone-ref-home-schedule.jpg`, `phone-ref-profile.png`, `phone-ref-signup.jpg`. Styles in `src/phone/phone.css`.
- **Monochrome**: warm grey canvas (#ECEAE6), near-white cards, near-black ink for selection and primary buttons (near-white on black in dark mode). Colour only for status (red recording, warnings) and the people's initials. No page colours on the phone.
- **Home (Hoje)**: greeting on the left, round icon buttons on the right (bell = what needs attention, calendar = schedule), a search pill, a "your day" card with a dark pill button and a square grid of the day (08–20 h, one square per booked quarter-hour), horizontal cards for things to approve, then session cards ("Hoje: 10:15").
- **Cards**: dark bar on the left (grey once done), title, status in grey ("A seguir", "Realizada"), people as small overlapping circles, time with a clock, ⋯ in the corner, the admin note in an inner box on the schedule.
- **Schedule**: round "Today" and ⋯ buttons around a centred title, month with arrows, weekday-over-number strip with the selected day in a raised white tile, an hour column with the current hour in a pill.
- **Inner screens** (Patients, File, Record, Account): centred title, round back button, profile card, small grey section headers in sentence case, rows ending in an arrow.
- **Tab bar**: a small floating capsule of icons (the current one in a dark circle) and one round dark button beside it for Record (red while recording). Icons only, as in the reference; each has a VoiceOver label.
- **Sign-in and lock screen**: the sage look of the sign-up reference (off-white page, sage fields with dark-green icons, full-width sage capsule button). No "or" / social sign-in row: the clinic has no such sign-in.
- **Quiet, few words** (owner, 12 Nov: "still looks so AI made"): no helper paragraphs or "read only" notes on the phone, footers only when they change what you do; no coloured initials (one grey style), no icons on list rows, no decorative ⋯ or figures that aren't actions or real data.

## Brand (12 Nov 2026)
The mark is a pulse line whose beat rises into the four fingertips of an open hand, teal `#0B7A70` on paper `#F3F1EC` (sources and rules in `brand/`, sheet https://claude.ai/artifact/MSJqiG7wyZeZ2hR5vvUKjD). Keep clear space of at least the tallest finger's height around it; below 24 px wide use only the icon tile. Never recolour it red or put it on a busy photo. Name: Manrope ExtraBold.

