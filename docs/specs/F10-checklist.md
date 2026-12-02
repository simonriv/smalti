# F10 · Revisión antes de integrar — Checklist de cierre

Spec: `docs/specs/F10-revision.md` · Plan: `docs/plans/F10-revision.md` · Fecha: 2026-12-01

## Cómo se verificó

- **Guarda del Smalti diario:** todas las corridas de UI, las capturas y las mediciones pasaron por `scripts/check-daily-untouched.sh` con `SMALTI_DAILY_PID`. El diario siguió abierto y con su estado intacto.
- **Nunca un Claude real ni la config de Neovim real:** los hooks son payloads falsos por `"$SMALTI_CLI" guard PreToolUse`; nvim corre siempre con `--clean -u review.lua`; los repos son de usar y tirar.
- **Repos de las UI tests:** los crea el shell del panel en `/private/tmp`. El runner de XCUITest está en un sandbox (no puede escribir ahí) y el git de Smalti no puede leer el contenedor del runner.

## Criterios

| # | Criterio | Resultado |
| --- | --- | --- |
| C1 | Con `enabled = false` nada cambia | ✅ `IntegrationReviewsTests/disabledTakesNothing` (ni git ni análisis); XCUITest `testDisabledLetsPushThrough` (sale con 0 sin JSON, sin panel); Neovim se busca solo al abrir la primera revisión (revisión 2) |
| C2 | La regla detecta los comandos de integración y no los demás | ✅ `IntegrationCommandsTests` (18 que integran, 13 que no, `-C`, opciones globales con valor, prefijos de `commands`) |
| C3 | Base, `merge-base..HEAD`, A/M/D/R, binarios, sin commit | ✅ `GitReviewChangesTests` (14 casos en repos temporales, incluida la base local atrasada frente a `origin/`) |
| C4 | Comentarios en dos archivos llegan a Claude como un solo prompt | ✅ XCUITest `testCommentsReachClaudeAsOnePrompt` (nvim real, solo teclas de la ayuda, un único `deny` con archivo, líneas, cita y texto); `ReviewPromptTests` (ejemplo de la spec en español e inglés) |
| C5 | Aprobar deja pasar; mismo diff pasa; commit nuevo vuelve a pedir | ✅ `IntegrationReviewsTests` (`approvedDiffPassesTheNextCommand`, `newCommitAsksAgain`); XCUITest `testApproveLetsCommandThrough` |
| C6 | Diff vacío pasa | ✅ `emptyChangeSetIsAllowed` |
| C7 | Plazo vencido: sigue abierta y llega cuando Claude espera | ✅ dominio (`expiryDeniesButKeepsTheReviewOpen`, `lateSubmitIsDeliveredOnceWhenTheAgentWaits`, `TypedMessageTests`: nunca a un shell ni a un diálogo de permisos); XCUITest `testExpiredReviewDeliversWhenAgentWaits` |
| C8 | Cerrar nvim no decide y se reabre; cerrar el panel de Claude deniega | ✅ `testCommandPaletteReopens`, `testClosingAgentPaneDenies`; script: `quittingNeovimAnyWayClosesTheReview`, `reopeningKeepsTheSavedComments` |
| C9 | Una revisión completa solo con las teclas de la ayuda | ✅ `ReviewScriptTests/helpKeysWriteCommentsInTwoFilesAndSend` (comentar línea y rango, borrar, cambiar de archivo, enviar) y `questionMarkShowsEveryKey` |
| C10 | Nada en el repo ni en `~/.config/nvim`; nvim `--clean` | ✅ `readingLeavesTheRepositoryAsItWas` (índice y estado intactos; `--no-optional-locks` verificado a mano), `ReviewLaunchTests/commandIsCleanAndOwnScript` |
| C11 | Inglés y español | ✅ `ReviewTexts` en la auditoría de catálogos; `strings-catalog.test.sh`; XCUITest `testEnglishReviewHasNoSpanish` |
| C12 | Mutación ≥ 80 % en lo que cambió la fase | ✅ **93,4 %** al cierre (ver «Mutación») |

## Mutación

- Revisión intermedia 1: 86,6 % (113 mutantes en líneas cambiadas); los 11 sobrevivientes, muertos con pruebas nuevas verificadas aplicando el mutante a mano.
- Revisión intermedia 2: 81,5 % (39 mutantes en lo cambiado desde la 1); 4 sobrevivientes muertos con pruebas nuevas verificadas a mano y 1 equivalente (un campo que ya no se leía), eliminado.
- Cierre (`--changed-since origin/develop`, 165 mutantes): **93,4 %**; los 8 sobrevivientes, muertos con pruebas nuevas verificadas aplicando el mutante a mano.

## Revisiones

- Intermedia 1 (dominio y adaptadores): 1 crítico, 5 importantes y 7 menores, corregidos con RED→GREEN.
- Intermedia 2 (app): 1 crítico (texto tardío que un shell habría ejecutado), 5 importantes y 8 menores, corregidos; regresión `ReviewTests`, `ApprovalTests`, `LocalizationTests`, `CommandPaletteTests`, `EditorTests` en verde.
- Final: 1 crítico (el lector de procesos perdía salidas cortas al terminar el proceso, anterior a la fase: también los datos del prompt de F5), 2 importantes y 8 menores, corregidos; regresión de cierre (las cinco clases y `HelpTests`) en verde. La prueba de estrés del lector corre a demanda: `SMALTI_STRESS=1 swift test --package-path Packages/ProjectContextAdapter --filter CommandRunnerTests`.

## GPU en reposo (pendiente de F9)

`scripts/measure-gpu-idle.sh 5` bajo `check-daily-untouched.sh`, con la Mac quieta: 0,2 / 0,2 / 0,3 / 0,5 / 0,6 % → **media 0,4 %** (criterio ≤ 10 %); CPU de la app 0,1–0,3 %; WindowServer 1,2–1,8 %. Con la revisión apagada no hay procesos ni lecturas nuevas (C1).

## Capturas

`docs/specs/F10-assets/`: ventana con la revisión abierta, tarjeta y ⌘K, en español e inglés (`f10-review-{window,card,palette}-{es,en}.png`). No hay tablero: la tarjeta es la de F7.5 y los colores de Neovim salen de los tokens del tema (huecos de diseño aprobados).

## Aplazado (uso real, cuando la app esté terminada)

- Una revisión real con Claude Code: el orden pegado → Return en su TUI se probó con bytes en un PTY, no con Claude.
