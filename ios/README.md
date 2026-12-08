# PhysioPulse para iPhone / PhysioPulse for iPhone

A native iPhone app (SwiftUI) for working away from the computer: today's sessions, the schedule, patient files,
progress notes (with dictation on the iPhone itself) and session recording for the clinic's AI. It talks to the
same clinic server as the desktop app. Details for developers: `claude/ARCHITECTURE.md › iPhone app (native)`.

## Primeira vez (no Mac) / First time (on the Mac)

O que é preciso: um Mac com o **Xcode** (grátis na App Store), a sua conta Apple (gratuita serve) e o iPhone com o cabo.

1. **Xcode:** instale-o, abra-o uma vez e aceite a licença. Em Xcode › Settings (⌘,) › **Accounts**, carregue em **+** › Apple ID e entre com a sua conta.
   Depois escolha "(Personal Team)" › **Manage Certificates…** › **+** › **Apple Development**.
2. **O código:** no Terminal, `git clone https://github.com/filipesilva0/PhysioPulse-App.git` (fica na pasta da sua conta).
3. **Preparar:** no Finder, abra `PhysioPulse-App › ios` e faça duplo clique em **Preparar iPhone** (se o macOS perguntar, clique com o botão direito › Abrir). Ele encontra a sua conta e abre o Xcode.
4. **No Xcode:** ligue o iPhone, escolha-o lá em cima (ao lado de "PhysioPulse") e carregue em **▶** (⌘R).
5. **No iPhone, da primeira vez:** Definições › Geral › **VPN e gestão de dispositivos** › a sua conta › **Confiar**. Se pedir, ligue o **Modo de programador** (Definições › Privacidade e segurança) e reinicie.
6. **Entrar:** a app abre em Entrar (quem ainda não tem conta usa "Criar conta" com o código de convite do responsável). Da primeira vez escreve também o servidor `physiopulse-clinica.duckdns.org` (ou `192.168.1.64:8095` no Wi-Fi da clínica), email, palavra-passe e código de 6 dígitos. Depois aprove o iPhone num computador (Hoje ou Definições › Dispositivos: aparece "iPhone" com o mesmo código). Daí em diante abre com Face ID.

Without the script: open `ios/PhysioPulse.xcodeproj`, target **PhysioPulse** › Signing & Capabilities › Team = your Personal Team; if Xcode says the bundle id is taken, add a suffix (`app.physiopulse.iphone.yourname`). Then ▶.

## Atualizar e os 7 dias / Updating and the 7 days

Com uma conta Apple gratuita, **a app deixa de abrir ao fim de 7 dias** e o iPhone **não consegue instalar atualizações sozinho** (só a App Store, o TestFlight ou uma conta de programador paga o permitem). Por isso:

- **No iPhone:** Definições › Atualizações › **Procurar atualizações** diz se há uma versão nova e até quando a app abre.
- **No Mac:** duplo clique em **Atualizar iPhone** (pasta `ios`). Vai buscar a versão mais recente, compila, instala no iPhone (cabo, ou Wi-Fi depois da primeira vez) e volta a contar 7 dias. Nada se perde: a sessão continua no iPhone.
- **Automático (opcional):** no Terminal, `sh ios/tools/iphone.sh auto-on`. Todos os dias às 13:00, se houver versão nova ou faltarem 2 dias, o Mac faz isto sozinho quando o iPhone está por perto (Mac ligado e na mesma rede). `auto-off` desliga.

Wi-Fi: in Xcode › Window › Devices and Simulators, select the iPhone and tick **Connect via network** once; after that the update works without the cable when both are on the same Wi-Fi.

Limits of a free account: 7-day installs, at most 3 of your own apps on the iPhone, no push notifications (the app doesn't use them). A paid Apple Developer account (99 €/year) would allow TestFlight, where the iPhone updates itself.

## Para quem desenvolve / For developers

- Project: `ios/PhysioPulse.xcodeproj` (Xcode 16+, iOS 17+). The `PhysioPulse/` folder is a synchronized group: new Swift files are picked up without touching the project file.
- Settings: `Config/Base.xcconfig` (version, bundle id); your team in `Config/Local.xcconfig` (not in git, made by `tools/iphone.sh setup`).
- Version: `MARKETING_VERSION` in `Config/Base.xcconfig` **and** `version.json` (what the in-app update check reads from `main`). See `claude/RELEASING.md › iPhone`.
- CI: `.github/workflows/ios.yml` builds for the Simulator and an unsigned device build, then screenshots every screen in light and dark (`tools/screenshots.sh`, invented data with `-demo`, Simulator only).
