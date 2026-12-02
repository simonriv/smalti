# F10 · Revisión antes de integrar — Plan de implementación

> **Para agentes:** ejecución nativa (`.claude/rules/workflow.md`): Claude implementa cada tarea en esta sesión, en bloques, con dos revisiones intermedias y una final acotada. Pasos con casillas (`- [ ]`).

**Objetivo:** con `[review] enabled = true`, la guardia retiene `git push`, `git merge`, `gh pr merge` y los comandos configurados, Smalti abre un modo revisión propio en Neovim junto al panel de Claude, y los comentarios vuelven a Claude como un solo prompt (motivo del `deny`) o la aprobación deja pasar el comando. Se publica como 0.10.0.

**Arquitectura:** `SmaltiCore` decide qué es un comando de integración (`IntegrationCommands`), compone el prompt (`ReviewPrompt`) y lleva el estado de las revisiones (`IntegrationReviews`, enganchado a `AgentApprovals` cuando el veredicto es `allow`). `ProjectContextAdapter` calcula el diff con git, `FileSessionAdapter` lee el borrador que escribe nvim, `IPCAdapter` añade `smalti review …` y `NeovimAdapter` trae el script `review.lua` y el manifiesto. La app pinta la tarjeta, abre el panel de nvim y, si el plazo venció, escribe el mensaje en el panel de Claude.

**Stack:** Swift 6, AppKit, Swift Testing, XCUITest, Lua (Neovim ≥ 0.10, `--clean`), git, Next.js (smalti-web).

**Spec:** `docs/specs/F10-revision.md`.

## Restricciones globales

- Con `[review] enabled = false` (por defecto) ni se evalúa `IntegrationCommands`: el veredicto, los tiempos y los procesos son los de 0.9.1.
- Valores por defecto: `base_branches = ["develop", "main", "master"]`, `commands = []`.
- Plazo: el de la guardia (`AgentApprovals.timeout`, 10 min; `-SmaltiApprovalTimeoutSeconds` en pruebas). Una revisión **nunca** se delega (A1).
- Diff: `merge-base(HEAD, base)..HEAD`; la base es la primera de `base_branches` que existe como rama local o `origin/<rama>`.
- Prompt: cita ≤ 5 líneas por comentario (`ReviewPrompt.maximumQuoteLines`), texto del comentario íntegro, prompt ≤ 65.536 bytes (`ScreenToolUse.maximumInputBytes`); lo que no quepa va a `<state>/reviews/<id>-overflow.md` y el prompt lo cita.
- nvim siempre `--clean -u <review.lua>`; nada se escribe en el repo ni en `~/.config/nvim`. Borrador en `<state>/reviews/<id>.json`.
- Textos: `ReviewTexts.spanish` / `.english` (dominio) y `Localizable.xcstrings` (vistas). El prompt sale en el idioma de la interfaz.
- Atajos: ⌘⇧↩ aprueba y ⌘⇧⎋ envía o rechaza la revisión del panel enfocado (las aprobaciones de F7.5 del mismo panel van primero). Ninguno con ⌥.
- Pruebas: repos de usar y tirar creados por la prueba; `nvim --clean --headless`; nunca la config de Neovim real ni un Claude real; payloads falsos por `"$SMALTI_CLI" guard PreToolUse`; UI tests con `isolatedSmalti(language:)`, `-SmaltiShellCommand "/bin/zsh -f"` y `check-daily-untouched.sh` con `SMALTI_DAILY_PID`.
- `swift test --disable-keychain`.

## Foco de revisión

1. **El comando de integración va dentro de otro** (`sh -c 'git push'`, `git -C ../otro push`, `cd x && git push`, `npx vercel --prod`): la regla lo encuentra con `ShellCommandLine` y la raíz del diff es la del `-C` o la del `cwd` (T2, T6).
2. **Dos comandos de integración seguidos del mismo panel** mientras la revisión está abierta (`git push` y, sin esperar, `gh pr merge`): los dos esperan la misma decisión y reciben la misma respuesta (T4).
3. **Claude cancela la herramienta** (Esc) con la revisión abierta: el hook se va, la revisión se cierra sola y el panel de nvim no queda huérfano decidiendo sobre nada (T4, T9).
4. **Rutas raras** (espacios, tildes, renombrados, borrados, binarios, submódulos): el diff con `-z` las respeta y nvim abre la base correcta de un renombrado (T6, T8).
5. **El borrador no se puede leer** (nvim murió a mitad de escritura, JSON corrupto): enviar no pierde la decisión; se denegará con el motivo genérico y la tarjeta lo dice (T4, T7).

---

## Bloque 1 · Dominio

### Task 1: `[review]` en la configuración

**Files:**
- Create: `Packages/SmaltiCore/Sources/SmaltiCore/Domain/Review/ReviewSettings.swift`, `Packages/TOMLConfigAdapter/Sources/TOMLConfigAdapter/ReviewReader.swift`
- Modify: `Domain/Config/SmaltiConfig.swift` (`public var review = ReviewSettings.standard`), `TOMLConfigStore.swift` (leer la sección)
- Test: `Packages/SmaltiCore/Tests/SmaltiCoreTests/Review/ReviewSettingsTests.swift`, `Packages/TOMLConfigAdapter/Tests/TOMLConfigAdapterTests/ReviewReaderTests.swift`

**Interfaces:**
- Produces: `public struct ReviewSettings: Equatable, Sendable { var isEnabled: Bool; var baseBranches: [String]; var commands: [String]; static let standard }` (`false`, `["develop","main","master"]`, `[]`); `ReviewReader.read(_ section: TOMLSection) throws(ConfigError) -> ReviewSettings`.

- [ ] **Step 1:** Pruebas que fallan: `standard` vale lo de arriba; sin sección → `standard`; `enabled = true`, `base_branches = []` → `standard.baseBranches` (lista vacía no deja sin base); `commands` con espacios extra se normaliza (`"  vercel   --prod "` → `"vercel --prod"`); tipo equivocado (`enabled = "sí"`) → `ConfigError` con la clave.
- [ ] **Step 2:** Rojo: `swift test --package-path Packages/SmaltiCore --filter ReviewSettings` y `swift test --package-path Packages/TOMLConfigAdapter --filter ReviewReader`.
- [ ] **Step 3:** Implementar siguiendo `GuardsReader`; recarga en vivo igual que `[guards]`.
- [ ] **Step 4:** Verde y commit `feat(review): add [review] settings`.

### Task 2: `IntegrationCommands`

**Files:**
- Create: `Domain/Review/IntegrationCommands.swift`
- Test: `Tests/SmaltiCoreTests/Review/IntegrationCommandsTests.swift`

**Interfaces:**
- Consumes: `ShellCommandLine.analysis(in:home:)`, `SimpleCommand` (`program`, `arguments`, `rawText`).
- Produces: `public struct IntegrationCommand: Equatable, Sendable { let text: String; let directory: String? }` (`directory` = el `-C` de git, sin resolver); `public enum IntegrationCommands { static func first(in command: String, settings: ReviewSettings, home: String) -> IntegrationCommand? }`.

- [ ] **Step 1:** Pruebas parametrizadas (C2), una fila por caso:
  - coinciden: `git push`, `git push origin feature/x`, `git -C ../app push` (`directory == "../app"`), `git -c core.x=1 push`, `git merge develop`, `git merge --continue`, `gh pr merge 12 --squash`, `sh -c 'git push'`, `cd web && git push`, `eval "git push"`, `echo $(git push)`, `sudo git push`, y con `commands = ["vercel --prod"]`: `npx vercel --prod`, `vercel --prod --yes`;
  - no coinciden: `git push --dry-run`, `git push -n`, `git merge --abort`, `git merge --quit`, `git status`, `git log --grep push`, `gh pr view 12`, `gh pr create`, `vercel` y `vercel deploy` con `commands = ["vercel --prod"]`, `echo "git push"`.
- [ ] **Step 2:** Rojo.
- [ ] **Step 3:** Implementar: por cada `SimpleCommand` (ya normalizado), git salta las opciones globales `-C <dir>`, `-c <k=v>`, `--git-dir=…`, `--work-tree=…`, `--no-pager` hasta el subcomando; los prefijos de `commands` se comparan palabra a palabra con `[program] + arguments`, permitiendo argumentos extra al final.
- [ ] **Step 4:** Verde y commit `feat(review): detect integration commands`.

### Task 3: Comentarios, cambios y prompt

**Files:**
- Create: `Domain/Review/ReviewModel.swift` (`ChangedFile`, `ReviewChangeSet`, `ReviewComment`, `ReviewDraft`), `Domain/Review/ReviewPrompt.swift`, `Domain/Texts/ReviewTexts.swift`
- Test: `Tests/SmaltiCoreTests/Review/ReviewPromptTests.swift`, `ReviewDraftTests.swift`, más `ReviewTexts` en la prueba de catálogos de dominio que ya cubre los demás `*Texts`

**Interfaces:**
- Produces:
  - `public struct ChangedFile: Equatable, Sendable, Codable { let path: String; let oldPath: String?; let status: Status; let isBinary: Bool; enum Status: String { added = "A", modified = "M", deleted = "D", renamed = "R" } }`
  - `public struct ReviewChangeSet: Equatable, Sendable { let root: String; let baseBranch: String; let baseRevision: String; let headRevision: String; let files: [ChangedFile]; let uncommittedCount: Int; var isEmpty: Bool }`
  - `public struct ReviewComment: Equatable, Sendable, Codable { let path: String; let side: Side; let lines: ClosedRange<Int>; let quote: [String]; let text: String; enum Side: String { base, head } }`
  - `public struct ReviewDraft: Equatable, Sendable, Codable { let version: Int; let id: UUID; let comments: [ReviewComment] }` con el JSON `{"version":1,"id":"…","comments":[{"path","side","start","end","quote":[…],"text"}]}` (claves explícitas: `start`/`end`, no el `ClosedRange` por defecto)
  - `public struct ReviewPrompt: Equatable, Sendable { let text: String; let overflow: String?; static let maximumQuoteLines = 5; static func compose(_ input: ReviewPromptInput, overflowPath: String, texts: ReviewTexts) -> ReviewPrompt }`, `public struct ReviewPromptInput { let command: String; let changeSet: ReviewChangeSet; let comments: [ReviewComment] }`
  - `ReviewTexts`: `prompt` (cabecera con `{command}`, `{branch}`, `{base}`, `{count}`), `lineSingle`, `lineRange`, `baseSide`, `more` (`{count}`, `{path}`), `rejectedWithoutComments`, `stillOpen` (motivo al vencer), `approvedLate` (`{command}`), `cardTitle`, `cardSummary` (`{branch}`, `{base}`, `{files}`), `uncommitted` (`{count}`), `noEditor`, `unreadableDraft`, `noBase` (`{branches}`), `help` (línea de ayuda de nvim).

- [ ] **Step 1:** Pruebas que fallan:
  - el ejemplo de la spec («Prompt que recibe Claude») sale byte a byte en español, y su equivalente en inglés;
  - un comentario de 1 línea dice «línea 40»; de un rango, «líneas 12–14»; en `side == .base`, añade «(versión base, línea borrada)»;
  - 7 líneas citadas → 5 y una línea «…»;
  - el texto del comentario con saltos de línea y comillas va íntegro;
  - comentarios ordenados por ruta y línea, numerados desde 1;
  - con 300 comentarios de 1 KB: `text.utf8.count <= 65_536`, `overflow` contiene los que no cupieron, y `text` termina con `more` citando `overflowPath` y el número exacto;
  - `ReviewDraft` decodifica el JSON de ejemplo y rechaza `version != 1`.
- [ ] **Step 2:** Rojo.
- [ ] **Step 3:** Implementar; los textos siguen el patrón de `GuardTexts` (plantillas `{nombre}`).
- [ ] **Step 4:** Verde y commit `feat(review): compose the review prompt`.

### Task 4: `IntegrationReviews` y el enganche con la guardia

**Files:**
- Create: `Application/IntegrationReviews.swift`, `Application/ReviewPorts.swift`
- Modify: `Application/GuardPorts.swift` (protocolo `AllowedToolUseFollowUp`), `Application/AgentApprovals.swift` (en `.allow`, ofrecerlo a `followUp`)
- Test: `Tests/SmaltiCoreTests/Review/IntegrationReviewsTests.swift`, fakes `FakeReviewChanges` y `InMemoryReviewDrafts` en `SmaltiCoreTestSupport`

**Interfaces:**
- Consumes: T1–T3; `GuardRequest`, `GuardDecision`, `PaneID`.
- Produces:
  - `@MainActor public protocol AllowedToolUseFollowUp: AnyObject { func takes(_ request: GuardRequest) -> Bool }`; `AgentApprovals.followUp: (any AllowedToolUseFollowUp)?`
  - `public protocol ReviewChanges: Sendable { func changes(in directory: String, baseBranches: [String]) async throws(ReviewChangesError) -> ReviewChangeSet }`; `public enum ReviewChangesError: Error, Equatable { case notARepository(path: String); case noBaseBranch(tried: [String]); case gitFailed(operation: String, reason: String) }`
  - `public protocol ReviewDrafts: Sendable { func draftPath(for id: UUID) -> String; func overflowPath(for id: UUID) -> String; func read(_ id: UUID) throws(ReviewDraftsError) -> ReviewDraft?; func writeOverflow(_ text: String, for id: UUID) throws(ReviewDraftsError); func remove(_ id: UUID) }`
  - `public struct PendingReview: Equatable, Sendable { let id: UUID; let pane: PaneID; let command: String; let changeSet: ReviewChangeSet?; let problem: String?; let deadline: Date; let isExpired: Bool }`
  - `public enum ReviewChange: Equatable { case waiting(PendingReview); case expired(PendingReview); case decided(id: UUID, pane: PaneID); case deliver(text: String, pane: PaneID); case reopen(PendingReview) }`
  - `@MainActor public final class IntegrationReviews: AllowedToolUseFollowUp { init(changes: any ReviewChanges, drafts: any ReviewDrafts, texts: ReviewTexts, home: String, timeout: TimeInterval); var settings: ReviewSettings; var onChange: ((ReviewChange) -> Void)?; var isAgentWaiting: (PaneID) -> Bool; var allPending: [PendingReview]; func pending(in: PaneID) -> PendingReview?; func submit(_ id: UUID); func approve(_ id: UUID); func close(_ id: UUID); func reopen(_ id: UUID); func cancel(_ requestID: UUID); func expire(now: Date) -> Date?; func paneClosed(_ pane: PaneID); func agentWaiting(in pane: PaneID) }`
  - Los «`RequestReview`» y «`DecideReview`» de la spec son métodos de esta clase: comparten el estado (pendientes, aprobados, entregas), como `AgentApprovals`.

- [ ] **Step 1:** Pruebas que fallan (reloj y fakes inyectados):
  - `enabled = false` → `takes` devuelve `false` y no llama a `ReviewChanges` (C1);
  - comando no de integración → `false`;
  - integración con diff vacío → `true` y `reply(.allow)` (C6);
  - `notARepository` → `reply(.allow)`; `noBaseBranch` → pendiente con `changeSet == nil` y `problem` (`noBase`);
  - diff con cambios → `.waiting` y nada contestado aún;
  - `approve` → `reply(.allow)`, `.decided`, y una segunda petición con el mismo `root`/`headRevision`/`baseRevision` → `.allow` sin `.waiting`; con otro `headRevision` → `.waiting` (C5);
  - `submit` con 2 comentarios en 2 archivos → `reply(.deny(texto))` igual a `ReviewPrompt.compose(…).text` (C4) y el borrador se borra; sin comentarios → `.deny(rejectedWithoutComments)`; borrador ilegible → `.deny(rejectedWithoutComments)` y `onChange` informa `unreadableDraft` (foco 5);
  - segunda petición del mismo panel con una pendiente → recibe la misma respuesta al decidir (foco 2);
  - `close` → sigue pendiente; `reopen` → `.reopen`;
  - `expire` al vencer → `reply(.deny(stillOpen))`, `.expired`, sigue pendiente con `isExpired`; luego `submit` con `isAgentWaiting == false` → nada; `agentWaiting(in:)` → `.deliver(prompt)` una sola vez; `approve` tardío → `.deliver(approvedLate)` y el diff queda aprobado (C7);
  - `cancel` del id del hook → `.decided` y borrador borrado (foco 3); `paneClosed` → `reply(.deny)` y borrador borrado (C8);
  - `AgentApprovals`: veredicto `allow` con `followUp` que toma la petición → no contesta él; veredicto `ask` → no se ofrece al `followUp` (la aprobación de F7.5 va primero).
- [ ] **Step 2:** Rojo.
- [ ] **Step 3:** Implementar. `takes` es síncrono: decide con `IntegrationCommands`, se queda la petición y lanza `Task { await changes(...) }`; la raíz es `directory` (resuelto contra `use.cwd`) o `use.cwd`.
- [ ] **Step 4:** Verde, suite completa de `SmaltiCore` y commit `feat(review): hold integration commands for review`.

### Task 5: Escribir en el panel de Claude

**Files:**
- Create: `Application/PaneTyping.swift` (puerto), `FakePaneTyping` en `SmaltiCoreTestSupport`
- Modify: `Packages/GhosttyAdapter/Sources/GhosttyAdapter/` (implementación), pruebas del adaptador
- Test: `Packages/GhosttyAdapter/Tests/…/PaneTypingTests.swift`

**Interfaces:**
- Produces: `@MainActor public protocol PaneTyping: AnyObject { func type(_ text: String, submit: Bool, in pane: PaneID) }`.

- [ ] **Step 1:** Prueba que falla: el texto llega a la superficie como pegado (`ghostty_surface_text`) y `submit: true` manda después una pulsación de Return como tecla, no como texto pegado.
- [ ] **Step 2:** Rojo: `swift test --package-path Packages/GhosttyAdapter --filter PaneTyping`.
- [ ] **Step 3:** Implementar en el adaptador (puntero a la superficie solo dentro del adaptador, comentado).
- [ ] **Step 4:** Verde y commit `feat(ghostty): type text into a pane`.

## Bloque 2 · Adaptadores

### Task 6: `GitReviewChanges`

**Files:**
- Create: `Packages/ProjectContextAdapter/Sources/ProjectContextAdapter/GitReviewChanges.swift`
- Test: `Packages/ProjectContextAdapter/Tests/…/GitReviewChangesTests.swift` (repos temporales con `git init`)

**Interfaces:**
- Consumes: `ReviewChanges`, `CommandRunner` del paquete.
- Produces: `public struct GitReviewChanges: ReviewChanges { init(git: String = "/usr/bin/git") }`.

- [ ] **Step 1:** Pruebas que fallan (C3): base `develop` antes que `main` si existen las dos; solo `origin/main` (clon) → `origin/main`; ninguna → `noBaseBranch(tried:)`; fuera de un repo → `notARepository`; A/M/D/R con `-M`; ruta con espacios y tildes; binario (`git diff --numstat` con `-`) → `isBinary`; 2 archivos sin commit → `uncommittedCount == 2`; el repo queda igual (`git status --porcelain` y `git stash list` idénticos antes y después, C10).
- [ ] **Step 2:** Rojo.
- [ ] **Step 3:** Implementar con `git rev-parse --show-toplevel`, `git rev-parse --verify`, `git merge-base`, `git diff --name-status -z -M`, `git diff --numstat -z -M` y `git status --porcelain -z`; nunca comandos que escriban. Errores de git → `gitFailed(operation:reason:)`.
- [ ] **Step 4:** Verde y commit `feat(review): compute the change set with git`.

### Task 7: Borrador, IPC y `smalti review`

**Files:**
- Create: `Packages/FileSessionAdapter/Sources/FileSessionAdapter/FileReviewDrafts.swift`, `Packages/IPCAdapter/Sources/smalti/ReviewCommand.swift`
- Modify: `SmaltiIPCProtocol/IPCProtocol.swift` (`reviewKind = "review"`), `UnixSocketTelemetry.swift` (entrega de peticiones `review`), `smalti/main.swift` (ruta `review`), puerto nuevo `ReviewActions` en `Application/ReviewPorts.swift`
- Test: `FileReviewDraftsTests.swift`, `ReviewCommandTests.swift`, `UnixSocketTelemetryTests` (caso `review`)

**Interfaces:**
- Produces: `public final class FileReviewDrafts: ReviewDrafts { init(directory: String) }` (`<state>/reviews`, permisos 0700/0600); `public enum ReviewAction: String, Sendable { case submit, approve, close }`; `@MainActor public protocol ReviewActions: AnyObject { func actions() -> AsyncStream<(UUID, ReviewAction)> }` implementado por `UnixSocketTelemetry`; petición `{"v":1,"kind":"review","pane":"","hook":"submit|approve|close","payload":{"id":"<uuid>"}}`; CLI `smalti review <submit|approve|close> --id <uuid>` → 0 si la app respondió `ok`, 1 si no, 64 con argumentos malos.

- [ ] **Step 1:** Pruebas que fallan: el borrador se lee tal como lo escribe nvim (JSON de T3); inexistente → `nil`; corrupto → `ReviewDraftsError.unreadable(path:reason:)`; `remove` borra borrador y desbordamiento; la CLI arma la petición exacta y sus códigos de salida; el servidor entrega `(id, .submit)` al consumidor.
- [ ] **Step 2:** Rojo en los tres paquetes.
- [ ] **Step 3:** Implementar; `AtomicFile` para el desbordamiento.
- [ ] **Step 4:** Verde y commit `feat(review): review drafts and the review CLI command`.

### Task 8: `review.lua` y su manifiesto

**Files:**
- Create: `Packages/NeovimAdapter/Sources/NeovimAdapter/Review/review.lua` (recurso `.copy`), `Packages/NeovimAdapter/Sources/NeovimAdapter/ReviewLaunch.swift`
- Test: `Packages/NeovimAdapter/Tests/NeovimAdapterTests/ReviewScriptTests.swift` (nvim sin interfaz, repo temporal, `SMALTI_CLI` apuntando a un script de prueba que anota sus argumentos)

**Interfaces:**
- Consumes: `ReviewChangeSet`, `EditorSocketPath`, el cliente RPC de F6 (`nvim_input`, `nvim_exec_lua`).
- Produces: `public struct ReviewManifest: Codable, Sendable { id, root, base (revisión), baseBranch, head, files: [ChangedFile], uncommitted: Int, language: String, draft: String, cli: String, help: String, colors: [String: String] }`; `public enum ReviewLaunch { static var scriptPath: String; static func write(_ manifest: ReviewManifest, to path: String) throws(EditorError); static func command(nvim: String, socket: String, manifestPath: String) -> String }` → `SMALTI_REVIEW_MANIFEST=<ruta> nvim --clean --listen <socket> -u <script>` con las rutas entrecomilladas.

- [ ] **Step 1:** Pruebas que fallan, cada una con nvim real sin interfaz:
  - al abrir: lista con 2 archivos y sus estados, diff de base contra `HEAD` en dos ventanas con `diff` activo, ambas `nomodifiable`, línea de ayuda = `manifest.help`, `mouse=a`;
  - **solo con las teclas de la ayuda** (C9): `Tab`, `]c`, `c` + texto + `Enter` en una línea, `V2j` + `c` + texto + `Enter` en otro archivo, `x` sobre un comentario, `S` → el borrador tiene exactamente los 2 comentarios esperados (ruta, lado, `start`/`end`, cita, texto) y el CLI de prueba recibió `review submit --id <id>`;
  - `A` sin comentarios → `review approve`; `A` con comentarios pide confirmación y `n` no hace nada; `q` → `review close`;
  - comentar en la ventana de la base → `side: "base"`;
  - archivo renombrado abre la base desde `oldPath`; binario muestra la etiqueta y no abre diff;
  - el comando de `ReviewLaunch.command` lleva `--clean` y `-u` y ninguna ruta de `~/.config/nvim` (C10);
  - `nvim --version` < 0.10 → `ReviewLaunch` lo detecta (`static func isSupported(versionOutput: String) -> Bool`).
- [ ] **Step 2:** Rojo: `swift test --package-path Packages/NeovimAdapter --filter ReviewScript` (requiere `nvim`; se salta con un aviso si no está, como F6).
- [ ] **Step 3:** Implementar el script: base con `git -C root show <base>:<ruta>` en un buffer temporal; comentarios como extmarks con `virt_lines`; el borrador se reescribe entero en cada cambio; colores desde `manifest.colors` (grupos `DiffAdd`, `DiffDelete`, `DiffChange`, `DiffText`, `SmaltiReviewComment`, `SmaltiReviewHelp`, `SmaltiReviewList`).
- [ ] **Step 4:** Verde y commit `feat(review): Neovim review mode script`.

### Revisión intermedia 1

- [ ] Revisor nuevo sobre el diff del bloque 1 y 2; corregir todos los hallazgos en una tanda, cada uno con su prueba RED→GREEN.
- [ ] Suites completas de los paquetes tocados; `swift format lint --strict`.
- [ ] Mutación una vez: `"$KB_ROOT/_system/bin/kb-progress" run mutation -- python3 scripts/mutation/mutate.py --package Packages/SmaltiCore --changed-since origin/develop`; matar sobrevivientes con pruebas nuevas verificadas a mano.

## Bloque 3 · App

### Task 9: Composición y panel de revisión

**Files:**
- Modify: `App/Smalti/AppComposition.swift`, `App/Smalti/Editor/EditorCoordinator.swift` (`openReviewPane(command:directory:beside:) -> PaneID?`), `LaunchSettings` (flags), el despacho de cancelaciones de la guardia
- Create: `App/Smalti/Review/ReviewCoordinator.swift`

**Interfaces:**
- Consumes: T4–T8.
- Produces: `@MainActor final class ReviewCoordinator` que escucha `IntegrationReviews.onChange`: en `.waiting`/`.reopen` escribe el manifiesto y abre el panel junto al de Claude; en `.decided` cierra el panel de revisión y devuelve el foco; en `.deliver` llama a `PaneTyping.type(text, submit: true, in:)`; avisa a `agentWaiting(in:)` cuando el estado del agente pasa a ámbar o detenido. Flags (solo Debug): `-SmaltiReviewNvim <ruta>`, `-SmaltiReviewStateDirectory <dir>`.

- [ ] **Step 1:** XCUITest que falla (`ReviewTests/testIntegrationOpensReview`): con `[review] enabled = true` y un repo temporal con un commit sobre `develop`, un payload falso de `git push` por `"$SMALTI_CLI" guard PreToolUse` deja el panel en ámbar y abre el panel de revisión junto a él; con `enabled = false`, el mismo payload sale con 0 sin JSON y no abre nada (C1).
- [ ] **Step 2:** Rojo: `scripts/test-ui.sh ReviewTests/testIntegrationOpensReview`.
- [ ] **Step 3:** Implementar; colores del manifiesto desde los tokens del tema activo; sin nvim compatible, sin panel y la tarjeta muestra `noEditor`.
- [ ] **Step 4:** Verde y commit `feat(review): open the review pane beside the agent`.

### Task 10: Tarjeta, atajos, notificación y ⌘K

**Files:**
- Modify: `ApprovalCardView` (variante de revisión), el estado del panel («espera tu revisión»), `KeyRouter` (⌘⇧↩ / ⌘⇧⎋ con prioridad a las aprobaciones), el catálogo de ⌘K, el notificador

- [ ] **Step 1:** XCUITests que fallan: `testApproveLetsCommandThrough` (⌘⇧↩ → el CLI sale con 0 sin JSON; segundo payload con el mismo `HEAD` pasa sin tarjeta; tras un commit nuevo, vuelve la tarjeta, C5), `testRejectWithoutCommentsDenies` (⌘⇧⎋ → `deny` con `rejectedWithoutComments`), `testCommandPaletteReopens` (cerrar nvim → la tarjeta sigue → ⌘K «Reabrir revisión…» → el panel vuelve con el borrador, C8).
- [ ] **Step 2:** Rojo en una sola corrida.
- [ ] **Step 3:** Implementar la tarjeta: título `cardTitle`, comando completo redactado, `cardSummary`, aviso `uncommitted` si aplica, `problem` si lo hay, y las teclas. Notificación «<workspace> · Revisión: `<comando>`».
- [ ] **Step 4:** Verde y commit `feat(review): review card, shortcuts and palette`.

### Task 11: De punta a punta, plazo, textos y documentos

**Files:**
- Modify: `Localizable.xcstrings`, ayuda de la app, `README.md` (sección de configuración), `docs/specs/F10-checklist.md` (nuevo)
- Test: `ReviewTests` (más casos), `LocalizationTests`

- [ ] **Step 1:** XCUITests que fallan:
  - `testCommentsReachClaudeAsOnePrompt` (C4): nvim real dirigido con las teclas de la ayuda comenta en dos archivos y envía; el CLI de `guard` imprime un `deny` cuyo `reason` es exactamente el prompt esperado;
  - `testExpiredReviewDeliversWhenAgentWaits` (C7): `-SmaltiApprovalTimeoutSeconds 3`; el CLI recibe `stillOpen`; se envía la revisión; el texto aparece en el panel del agente falso solo después de su evento `Stop`;
  - `testClosingAgentPaneDenies` (C8);
  - `LocalizationTests`: la tarjeta y la ayuda de nvim en inglés sin español.
- [ ] **Step 2:** Rojo en una sola corrida.
- [ ] **Step 3:** Implementar lo que falte; `python3 scripts/l10n/catalog.py sync` y `translate`; `scripts/tests/strings-catalog.test.sh` y `scripts/tests/network-surface.test.sh` en verde.
- [ ] **Step 4:** Verde y commit `feat(review): end-to-end review flow`.

### Revisión intermedia 2

- [ ] Revisor nuevo sobre el diff desde la revisión 1; una tanda de correcciones con RED→GREEN.
- [ ] Regresión de las clases tocadas en una corrida: `scripts/test-ui.sh ReviewTests ApprovalTests LocalizationTests`.
- [ ] Mutación una vez (`--changed-since` la base de la revisión 1).

## Bloque 4 · Cierre

### Task 12: Capturas, checklist y revisión final

- [ ] Capturas de la tarjeta y de la revisión en nvim, en español e inglés (`docs/specs/F10-assets/`), sin rutas ni código de Simón (repo de ejemplo).
- [ ] `docs/specs/F10-checklist.md` con C1–C12 y su evidencia.
- [ ] Revisión final (revisor nuevo, modelo más capaz) acotada a lo que cruza bloques, las tandas de corrección y la spec en conjunto; con los hallazgos de las revisiones intermedias. Una tanda de correcciones.
- [ ] Mutación de cierre ≥ 80 % (`--changed-since origin/develop`), suites unitarias de los paquetes tocados, `swift format lint --strict`, `strings-catalog`, `network-surface`.

### Task 13: 0.10.0, PRs, release y despliegue

- [ ] `progress.md`, notas `docs/releases/v0.10.0.md`, versión 0.10.0 (build 1000).
- [ ] PR `feature/f10-review` → `develop`, merge; PR `develop` → `main`, merge; tag `v0.10.0` y pipeline `release.yml` en verde.
- [ ] smalti-web: `[review]` y las teclas en la documentación; `pnpm lint` y `pnpm build`; merge y despliegue.
- [ ] Actualizar el Smalti diario por Sparkle (desde otra terminal, como en fases anteriores) y comprobar la versión.
