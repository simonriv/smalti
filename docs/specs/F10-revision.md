# F10 · Revisión antes de integrar — Spec

Estado: aprobada · 2026-12-01 (brainstorming con Simón: punto de revisión antes de integrar, opcional; modo revisión propio de Smalti en Neovim. Simón aprobó las propuestas de Claude, los huecos de diseño y, para esta sesión, los merges, el release y el despliegue) · Roadmap: `docs/ROADMAP.md#f10--revisión-con-neovim`
Diseño: no hay tablero. La tarjeta de la app sigue `ApprovalCardView` (F7.5) y los colores de Neovim salen de los tokens de `docs/design/README.md` (ver «Huecos de diseño»).

## Objetivo

Que un desarrollador que trabaja con Claude Code en Smalti **revise lo que va a integrar sin salir de la terminal**, aunque no sepa moverse en Neovim, y que **el agente se detenga para esa revisión** en lugar de seguir de largo hasta el push, el merge o el despliegue.

Por qué (Simón, 2026-12-01): es un dolor que le han contado compañeros de trabajo, no suyo. Revisar obliga a salir de la terminal (a otro editor o a GitHub), Neovim les cuesta porque no conocen su navegación, y el agente a veces no se detiene. Cuando Simón le enseñó Neovim a uno de ellos, lo adoptó. Simón trabaja distinto (revisa con otra IA imparcial y casi nunca línea a línea), así que **la función es opcional y está apagada por defecto**.

Con `[review] enabled = true`:

1. cuando Claude va a integrar (`git push`, `git merge`, `gh pr merge` o un comando de `[review] commands`), la guardia de F7.5 lo retiene;
2. Smalti abre un panel de **revisión en Neovim** junto al de Claude, con los archivos que cambiaron frente a la rama base, el diff nativo de Neovim y una línea de ayuda con las pocas teclas que hacen falta;
3. el usuario comenta líneas o rangos y **envía**: Claude recibe un solo prompt con archivo, líneas, el código citado y el comentario, y no integra; o **aprueba**: el comando sigue su curso.

Anti-objetivo: **F10 fracasa si**:

- con `enabled = false` (lo que viene por defecto) algo cambia para alguien: un comando más lento, un panel, una lectura de git o un proceso de nvim;
- un comentario se pierde (al vencer el plazo, al cerrar nvim o al cerrar el panel de Claude) o llega a otro panel o a otro agente;
- la revisión bloquea la integración para siempre o la deja pasar sin decisión del usuario;
- Smalti escribe en el repo (comentarios, archivos de revisión, ramas) o en `~/.config/nvim`;
- quien no conoce Neovim no puede terminar una revisión solo con lo que muestra la línea de ayuda;
- una prueba usa la config de Neovim real, un Claude real o un repo de Simón.

## Hechos verificados (antes de diseñar)

Comprobados en el código el 2026-12-01:

- **La guardia (F7.5)** ya hace casi todo el viaje: `PreToolUse` → `smalti guard` → socket con la conexión abierta hasta la decisión (10 min en la app, 630 s en el CLI, 660 s en el hook) → `allow` en silencio o `deny` con un `reason` que Claude lee. Las reglas son un tipo por variante (`DestructiveCommandRule`, carpeta `Domain/Guard/Rules`). `ShellCommandLine` ya normaliza envoltorios y analiza `sh -c`, `eval` y `$( … )`. La guardia solo existe para Claude Code.
- **El motivo del `deny` es el prompt.** Claude lo recibe en su contexto como respuesta a la herramienta, sin escribir en el PTY. Así no hay riesgo de mezclarse con lo que el usuario esté tecleando en el panel de Claude. Por eso F10 cambia la vía del roadmap («se escriben en el panel de Claude»), que queda solo como respaldo (ver «Plazo vencido»).
- **A1 (aprobar a distancia)** delega una aprobación al aviso de Claude (`ask`) a los `delegate_after_seconds`. Una revisión **no se delega**: el aviso de Claude no tiene dónde mostrar comentarios.
- **El puente con Neovim (F6)** ya existe: `NeovimAdapter` con msgpack-RPC propio, `EditorSocketPath` y paneles `nvim --listen`. Hoy la app llama a nvim; nvim no llama a la app.
- **«Editados por Claude»** guarda ruta y línea en memoria, sin turnos ni contenido anterior. F10 no lo usa: la base de la revisión sale de git.
- **Neovim** trae de serie el modo diff (`:diffthis`), las ventanas flotantes, `extmarks` con texto virtual y el ratón (`mouse=a`). No hace falta ningún plugin.

## Decisiones

Aprobadas en el brainstorming (Simón, 2026-12-01):

| Tema | Elegido | Descartado y por qué |
| --- | --- | --- |
| Cuándo se detiene el agente | **Antes de integrar**: la guardia retiene los comandos de integración | Al final de cada turno: interrumpe demasiado y nadie lo deja encendido. Las dos cosas: dobla el alcance |
| Obligatoria | **No.** `[review] enabled`, apagada por defecto | Siempre activa: Simón no la necesita |
| Dónde se revisa | **Modo revisión propio de Smalti en Neovim**: `nvim --clean` con un script empaquetado en la app | Plugins de terceros (diffview.nvim) en la config del usuario: exigen NvChad o lazy.nvim, justo lo que los compañeros no tienen. Visor de diff en AppKit: contradice «el editor real» y no tiene tablero |

Propuestas por Claude dentro de esa elección (Simón puede corregirlas al aprobar la spec):

| Tema | Elegido | Descartado y por qué |
| --- | --- | --- |
| Cómo vuelven los comentarios | **`deny` de la guardia con el prompt como motivo**; si el plazo ya venció, se pegan en el panel de Claude (respaldo) | Escribirlos siempre en el panel de Claude: choca con lo que el usuario teclea y depende del estado del TUI |
| Qué se revisa | **Los commits que se van a integrar**: `merge-base(HEAD, base)..HEAD` | Incluir lo que no tiene commit: no viaja con el push y confunde. La revisión avisa cuántos archivos quedan sin commit |
| Rama base | **La primera que exista de `[review] base_branches`** (por defecto `["develop", "main", "master"]`, local o `origin/`) | La rama por defecto del remoto: en flujos `feature → develop` mostraría también lo de `develop` |
| Cómo habla nvim con la app | **El script llama al CLI** (`$SMALTI_CLI review …`) por el socket IPC de siempre | Notificaciones msgpack-RPC hacia la app: el cliente de F6 solo hace peticiones y habría que convertirlo en servidor |
| Borrador de comentarios | **Lo escribe nvim en `<state>/reviews/<id>.json`** con cada cambio; la app lo lee al decidir | Solo en la memoria de nvim: se pierde si nvim se cierra |
| Config del usuario en la revisión | **Nunca.** `--clean` y nuestro script | Opción para usar la config propia (NvChad): los atajos de la revisión chocarían con los del usuario. Va a «Fuera de alcance» |
| Aprobado una vez | **Vale para el mismo diff**: tras aprobar, un segundo comando de integración con el mismo `HEAD` y la misma base pasa sin preguntar (en memoria, por proyecto) | Preguntar en cada comando: `git push` seguido de `gh pr merge` pediría dos revisiones del mismo cambio |
| Sin cambios | **Pasa sin revisión** (diff vacío) | Abrir una revisión vacía |
| Repo de la revisión | **La raíz git del `cwd` del hook**, o la de `git -C <dir>` si el comando la da | Raíz del panel: puede no coincidir con donde corre el comando |
| `gh pr merge <n>` de otra rama | **Se revisa siempre `HEAD` frente a la base**; la tarjeta muestra el comando completo para que se vea | Pedir el PR a GitHub: añade red y credenciales a la guardia |
| Tras enviar o aprobar | **El panel de revisión se cierra** y el foco vuelve al panel de Claude | Dejarlo abierto: otro panel que cerrar a mano |

## Alcance

1. **Regla de integración** en la guardia (`IntegrationCommandRule`): `git push`, `git merge`, `gh pr merge` y los prefijos de `[review] commands` (por ejemplo `vercel --prod`, `fly deploy`). Solo actúa con `enabled = true`.
2. **Petición de revisión** en lugar de la tarjeta de aprobación: el panel de Claude se pone en ámbar con «espera tu revisión», notificación de macOS y una tarjeta con el comando, la rama, la base y el número de archivos.
3. **Panel de revisión**: nvim con el script de Smalti junto al panel de Claude, en el mismo workspace.
4. **Decidir**: enviar comentarios (`deny` con el prompt) o aprobar (`allow`), desde nvim, con ⌘⇧↩ / ⌘⇧⎋ en la app o desde ⌘K.
5. **`[review]` en `config.toml`**, recargable en vivo.
6. **Textos** en español e inglés (catálogos de F7.7), también el prompt que recibe Claude.

### Comportamiento del panel de revisión

```text
┌ Revisión · feature/x → develop · 4 archivos · 2 comentarios ───────────────┐
│ ▸ M src/app.ts      (1)   │ base                 │ cambio                    │
│   A src/new.ts            │ …                    │ …                         │
│   D src/old.ts            │ (diff nativo de Neovim, lado a lado)             │
│   M README.md       (1)   │                      │  ▎ comentario en línea    │
├────────────────────────────────────────────────────────────────────────────┤
│ Tab archivo · ]c cambio · c comentar · x borrar · S enviar · A aprobar · ? │
└────────────────────────────────────────────────────────────────────────────┘
```

- **Lista de archivos** a la izquierda con estado (A, M, D, R) y número de comentarios. Los binarios aparecen con la etiqueta «binario» y sin diff.
- **Diff** a la derecha: la base (`git show <base>:<ruta>`) y la versión de `HEAD`, las dos de solo lectura. Revisar no es editar.
- **Teclas** (también en `?`):
  - `Tab` y `⇧Tab`: archivo siguiente y anterior;
  - `]c` y `[c`: cambio siguiente y anterior;
  - `c`: comentar la línea, o el rango en modo visual (`V`). Abre un campo flotante; `Enter` guarda y `Esc` cancela;
  - `x` borra y `e` edita el comentario bajo el cursor;
  - `S` envía los comentarios; `A` aprueba (si hay comentarios, pide confirmación); `q` cierra la revisión sin decidir;
  - ratón activado: clic en la lista abre el archivo.
- Los comentarios se ven como texto virtual bajo la línea, con el color de acento.
- **Línea de ayuda** fija abajo, siempre visible, con las teclas de arriba.
- Se puede comentar en el lado de la base (líneas borradas). El prompt lo indica.

### Prompt que recibe Claude

Ejemplo en español (en inglés según `InterfaceLanguage`):

```text
Revisión de Smalti: no ejecutes `git push` todavía. El usuario revisó feature/x frente a develop y dejó 2 comentarios. Corrígelos y vuelve a intentarlo; Smalti pedirá otra revisión.

1. src/app.ts, líneas 12–14
   > const total = items.reduce((a, b) => a + b)
   > …
   Falta el valor inicial: con una lista vacía lanza un error.

2. README.md, línea 40 (versión base, línea borrada)
   > ## Instalación
   No borres esta sección.
```

- Se citan como mucho 5 líneas por comentario (con «…» si hay más).
- El texto del comentario va tal cual, sin recortar. Si el prompt entero pasa de 64 KiB, el resto de los comentarios va en un archivo del estado y el prompt lo cita **(Claude)**.

### Plazo vencido

- La guardia espera 10 minutos (F7.5). Si la revisión sigue abierta, Smalti contesta `deny` con el motivo «La revisión sigue abierta en Smalti. No integres ni lo intentes por otra vía: espera el mensaje del usuario».
- La revisión **sigue abierta**. Al enviarla o aprobarla después, Smalti pega el prompt (o «Revisión aprobada: puedes continuar con `<comando>`») en el panel de Claude, pero solo cuando Claude está esperando (estado ámbar o detenido tras `Stop`). Si está trabajando, espera a que pare.
- El aprobado tardío se recuerda igual (mismo diff), así que el siguiente comando de integración pasa.

### Cerrar cosas a medias

- Cerrar el panel de revisión (`q` o cerrar el panel) **no decide**: la tarjeta sigue en el panel de Claude y ⌘K ofrece «Reabrir revisión…». El borrador se conserva.
- Cerrar el panel de Claude o salir de la app: `deny` como en F7.5, y el borrador se borra.
- Dos comandos de integración del mismo panel mientras hay una revisión abierta: el segundo espera la misma decisión.

## Fuera de alcance

- Revisar al final de cada turno y el diff de un turno suelto.
- Usar la config de Neovim del usuario (NvChad) dentro de la revisión.
- Editar código desde la revisión.
- Codex, Antigravity, OpenCode y herramientas MCP (no tienen la guardia).
- Lanzar el revisor de IA imparcial desde Smalti o importar sus hallazgos como comentarios (idea para después).
- Guardar los comentarios en el repo o publicarlos en GitHub.

## Diseño técnico

### Módulos

| Dónde | Qué |
| --- | --- |
| `SmaltiCore/Domain/Review/` | `ReviewSettings` (`enabled`, `base_branches`, `commands`), `IntegrationCommandRule` (sobre `ShellCommandLine`), `ReviewComment` (archivo, lado, rango, texto), `ReviewDraft`, `ChangedFile`, `ReviewPrompt` (comentarios → texto, con cita y límite), `ApprovedDiff` (raíz, `HEAD`, base) |
| `SmaltiCore/Domain/Texts/` | `ReviewTexts` (`.spanish`, `.english`): prompt, motivos, tarjeta y ayuda |
| `SmaltiCore/Application/` | `RequestReview` (de la petición de la guardia a una revisión pendiente o a `allow`), `DecideReview` (enviar, aprobar, vencer, cerrar), y los puertos `ReviewChanges` (`changes(in:base:)` → base resuelta y archivos) y `ReviewDrafts` (leer y borrar el borrador) |
| `ProjectContextAdapter` | `GitReviewChanges`: `git merge-base`, `git diff --name-status -z`, archivos binarios y sin commit; errores tipados en la frontera |
| `FileSessionAdapter` | `FileReviewDrafts` (`<state>/reviews/<id>.json`) |
| `IPCAdapter` | La guardia distingue la decisión «revisión» de la aprobación; subcomandos `smalti review submit|approve|close --id <id>` |
| `NeovimAdapter` | Script `review.lua` (recurso de la app) y el manifiesto que lo alimenta (id, raíz, base, archivos, idioma, ruta del borrador) |
| `TOMLConfigAdapter` | `ReviewReader` (`[review]`) |
| App | Tarjeta de revisión (variante de `ApprovalCardView`), lanzar el panel de nvim, ⌘K («Reabrir revisión…», «Aprobar revisión…», «Enviar revisión…»), pegar el respaldo en el panel de Claude, composición y flags de prueba |

### Flujo

```text
Claude ──PreToolUse(Bash "git push")──▶ smalti guard ──socket──▶ app
  ScreenToolUse: IntegrationCommandRule coincide y [review] enabled
  RequestReview: ReviewChanges(raíz, base)
     diff vacío o ApprovedDiff igual ─────────────▶ allow (silencio)
     si no: revisión pendiente ─▶ tarjeta + ámbar + notificación
                                ─▶ panel nvim --clean --listen <sock> -u review.lua (manifiesto)
  nvim: comentarios → borrador; S/A/q → smalti review submit|approve|close
  DecideReview:
     submit  ─▶ deny(ReviewPrompt(borrador))   (o pegar en el panel si venció)
     approve ─▶ allow + ApprovedDiff            (o «aprobada» pegado si venció)
     close   ─▶ sigue pendiente
```

Con `enabled = false`, `IntegrationCommandRule` ni se evalúa: el veredicto es el de hoy.

### Configuración y flags de prueba

```toml
[review]
enabled = false
base_branches = ["develop", "main", "master"]
commands = []            # prefijos extra, p. ej. ["vercel --prod", "fly deploy"]
```

- Flags de prueba (solo Debug): `-SmaltiReviewNvim <ruta>` (binario de nvim), `-SmaltiReviewStateDirectory <dir>`. Las pruebas usan repos de usar y tirar creados por la propia prueba.
- Sin `nvim` en el `PATH`, la tarjeta lo dice y la revisión se decide solo con ⌘⇧↩ / ⌘⇧⎋ (aprobar o rechazar sin comentarios) **(Claude)**.

## Criterios de aceptación

| # | Criterio | Cómo se verifica |
| --- | --- | --- |
| C1 | Con `enabled = false`, `git push` pasa igual que hoy: sin revisión, sin git, sin nvim | Swift Testing (`ScreenToolUse` con y sin `[review]`) |
| C2 | La regla detecta `git push`, `git merge`, `gh pr merge` y `[review] commands`, también con envoltorios, en `sh -c`, `eval` y `$( … )`; `git push --dry-run`, `git status` y `gh pr view` no | Swift Testing, una fila por caso |
| C3 | La base es la primera de `base_branches` que existe y el diff es `merge-base..HEAD`, con A/M/D/R, binarios y el aviso de archivos sin commit | Adaptador con repos de usar y tirar |
| C4 | **Comentarios en dos archivos llegan a Claude como un solo prompt con archivo, líneas, cita y texto** (criterio del roadmap) | De punta a punta: payload falso por `"$SMALTI_CLI" guard PreToolUse`, nvim real dirigido por RPC, y se comprueba el `reason` del `deny` |
| C5 | Aprobar deja pasar el comando, y un segundo comando con el mismo diff pasa sin revisión; un commit nuevo vuelve a pedirla | Swift Testing + XCUITest |
| C6 | Diff vacío: pasa sin revisión | Swift Testing |
| C7 | Vencido el plazo, la revisión sigue abierta y lo enviado después se pega en el panel de Claude solo cuando Claude espera | Swift Testing (`DecideReview` con reloj falso) + XCUITest con `-SmaltiApprovalTimeoutSeconds` |
| C8 | Cerrar nvim no decide y «Reabrir revisión…» recupera los comentarios; cerrar el panel de Claude deniega y borra el borrador | Swift Testing + XCUITest |
| C9 | Una revisión completa se hace **solo con las teclas de la línea de ayuda** (abrir archivo, comentar línea y rango, borrar, enviar) | Prueba del script con nvim sin interfaz enviando exactamente esas teclas |
| C10 | Nada se escribe en el repo ni en `~/.config/nvim`; nvim corre con `--clean` | Prueba de adaptador (estado del repo antes y después) y guarda sobre el comando de lanzamiento |
| C11 | Textos y prompt en inglés y español; ningún literal fuera de los catálogos | `strings-catalog.test.sh`, `LocalizationTests` |
| C12 | Mutación ≥ 80 % en los archivos de `SmaltiCore` que cambia la fase | `mutate.py --changed-since origin/develop` |

## Huecos de diseño (aprobados por Simón, 2026-12-01)

- **Tarjeta de revisión:** la misma `ApprovalCardView` de F7.5, con título «Revisión antes de integrar», el comando, «feature/x → develop · 4 archivos» y las teclas. No hay tablero para ella.
- **Colores de nvim:** grupos de resaltado (diff añadido, borrado y cambiado, comentario, línea de ayuda, lista) generados desde los tokens del tema activo e inyectados en el manifiesto, para que la revisión se vea como Smalti. Un solo acento (el de los comentarios).
- **Capturas** de la revisión en español e inglés para el checklist, en lugar de una comparación con un tablero.

## Riesgos

- **Plazo de 10 minutos** de la guardia frente a revisiones largas: lo cubre el respaldo de «Plazo vencido». Alargar el hook exigiría una versión nueva del plugin y no resuelve el caso general.
- **El agente reintenta por otra vía** (`git push` dentro de un script, la API de GitHub con `curl`): la guardia no es un sandbox (F7.5). El motivo del `deny` le pide no hacerlo.
- **Repos muy grandes:** `git diff --name-status` es barato; el contenido se lee solo al abrir cada archivo en nvim.
- **Versiones de nvim:** se exige ≥ 0.10 (extmarks con `virt_lines` y flotantes con borde); con una versión anterior, la tarjeta lo dice y se decide sin comentarios.

## Plan de pruebas y revisiones

El de siempre (`.claude/rules/`): TDD; bloque de dominio y adaptadores con revisión intermedia 1; bloque de la app con revisión intermedia 2; revisión final acotada; mutación de cierre ≥ 80 %; XCUITest solo de las clases nuevas o tocadas (`ReviewTests`, `ApprovalTests`, `LocalizationTests`).

## Cambios en otros documentos (con esta spec)

- `docs/ROADMAP.md`, F10: «Revisión antes de integrar», opcional; los comentarios vuelven por la guardia; nvim con el script de Smalti, sin depender de NvChad.
- `docs/PROJECT.md`: fase 11 de «Fases propuestas» y una línea en «6. Neovim».
- Ayuda de la app y web (`smalti-web`): `[review]` y las teclas.
