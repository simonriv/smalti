# F11 · Baúl de secretos — Spec

Estado: aprobada · 2026-12-02 (brainstorming con Simón: los agentes pueden lanzar procesos con secretos, el `.env` lleva referencias y la salida de esos procesos sale enmascarada. Tras la revisión de la spec, Simón eligió las recomendaciones de Claude —agente descuidado más verificación del binario, y copia de recuperación— y aprobó de antemano la spec, el plan, los merges, el release y el despliegue) · Roadmap: `docs/ROADMAP.md#f11--baúl-de-secretos`
Diseño: no hay tablero. La referencia será la maqueta `docs/specs/F11-assets/mockup.html`, en la línea de `Paleta.dc.html` y `ApprovalCardView` (F7.5) y con los tokens de `docs/design/README.md`. Se le envía a Simón antes del bloque de la app (ver «Huecos de diseño»).

## Objetivo

Que **ningún valor secreto de un proyecto viva en disco en claro**, y que tanto las personas como los agentes puedan seguir lanzando los procesos que los necesitan:

1. el `.env` del proyecto deja de llevar valores y lleva **referencias** (`DATABASE_URL=smalti://prod/DATABASE_URL`);
2. los valores viven cifrados en un **baúl** que solo se abre con Touch ID (o la contraseña del Mac);
3. `smalti run -- <comando>` lanza el proceso con las referencias ya cambiadas por sus valores, **solo para ese proceso**;
4. lo que ese proceso imprime pasa por un **filtro** que vuelve a cambiar cada valor por su referencia antes de llegar al panel, de modo que ni la pantalla ni el agente lo ven;
5. lo que Smalti guarda o enseña (scrollback guardado, timeline, Observatorio, registros) enmascara los valores conocidos;
6. una **auditoría** dice qué proceso, desde qué panel y con o sin agente, usó qué secretos, sin guardar valores.

Por qué (Simón, 2026-12-02): un `.env` en claro es el camino por el que un agente acaba leyendo, citando o subiendo una credencial. F7.5 ya le niega a Claude la lectura, pero el valor sigue en disco (Codex, OpenCode, copias de seguridad, un `git add -A`) y en cuanto un proceso lo imprime, vuelve al contexto del modelo. Los agentes **sí deben poder** lanzar procesos con secretos (tests, migraciones, servidores): lo que no deben es ver el valor.

Anti-objetivo: **F11 fracasa si**:

- tras migrar un `.env`, algún valor queda en disco en claro: el `.env`, un temporal, el estado de Smalti, la auditoría, los registros o el scrollback guardado;
- se pierde un secreto: la migración reescribe el `.env` antes de comprobar que el baúl lo guardó, o un cambio de huellas o una actualización de Smalti dejan el baúl ilegible sin aviso ni salida;
- un proceso lanzado con `smalti run` deja de comportarse como sin él: colores, programas interactivos, tamaño de la ventana, señales, código de salida o latencia perceptible;
- el valor de un secreto llega a la pantalla o a la salida que lee un agente a través de `smalti run` sin que nadie lo haya evadido a propósito;
- el baúl se abre sin Touch ID o sin la contraseña del Mac, o queda abierto con la pantalla bloqueada;
- un agente puede leer, cambiar o borrar secretos por el CLI;
- algo cuesta en reposo con el baúl cerrado (temporizadores, sondeo, hilos);
- una prueba usa el baúl real, pide Touch ID, deja una llave en la Secure Enclave o lee un `.env` de Simón o un Claude real (las pruebas del adaptador sí crean llaves efímeras de la Secure Enclave: no persisten ni piden huella).

### Modelo de amenaza (Simón, 2026-12-02)

Se protege contra el **agente descuidado**: el que imprime, cita o sube un secreto sin querer, o el que sigue instrucciones que no apuntan a Smalti. Además se cierra un camino barato: la app solo entrega valores al binario `smalti` de su propio bundle, verificado por su firma (ver «Quién descifra»), así que un `nc -U $SMALTI_SOCKET` no sirve.

**Fuera**, documentado: el agente comprometido que ataca a Smalti a propósito. Un proceso del mismo usuario puede leer el entorno de otro mientras vive (`ps -E`, `sysctl KERN_PROCARGS2`), codificar la salida (`base64`) o depurar el CLI. Contra eso no hay defensa sin otro usuario o el proxy de relleno.

## Hechos verificados (antes de diseñar)

Comprobados el 2026-12-02:

- **El Keychain con Touch ID no está disponible con firma ad hoc.** Un binario firmado con `codesign -s -` (como Smalti) recibe `-34018` (`errSecMissingEntitlement`) al usar el keychain de protección de datos (`kSecUseDataProtectionKeychain`), con o sin `kSecAttrAccessControl` biométrico: hace falta `keychain-access-groups`, que exige un perfil de aprovisionamiento. El keychain legado sí funciona, pero su ACL se ata a la firma, que cambia en cada build: tras cada actualización de Sparkle macOS volvería a pedir permiso por ítem, y no impone Touch ID.
- **La Secure Enclave sí funciona con firma ad hoc.** `SecureEnclave.P256.KeyAgreement.PrivateKey(accessControl:)` (CryptoKit) con `[.privateKeyUsage, .biometryCurrentSet]` crea la llave y la recarga desde `dataRepresentation` (569 bytes) sin entitlements. El uso de la llave lo autoriza el hardware (Touch ID o contraseña, según la política), no la app.
- **Por eso el baúl no vive en el Keychain** (cambia la palabra del roadmap, no su intención): es un archivo cifrado cuya llave solo se desenvuelve con una llave de la Secure Enclave.
- **F7.5** ya deniega a Claude la lectura de `.env`, `.env.*` y `security find-*-password` (`SecretPaths`, `ScreenToolUse`) y redacta comandos (`CommandRedaction`). No se toca: tras migrar, el `.env` solo tiene referencias, pero se sigue negando.
- **F9** dejó el punto de enmascarado del timeline: el puerto `TranscriptTextPolicy` (`shown(_:as:)`), hoy `VerbatimText`, y una guarda de que la vista y la copia solo reciben texto que pasó por él.
- **Los paneles** ya reciben `SMALTI_PANE_ID`, `SMALTI_SOCKET` y `SMALTI_CLI` (`PaneFileLocator`); el CLI `smalti` habla con la app por el socket Unix con una petición JSON por conexión (`IPCRequest`, tipos `event`, `guard` y `review`).
- **Los cargadores de `.env` habituales no pisan el entorno.** `dotenv` (Node), `@next/env`, `python-dotenv` (`load_dotenv`) y `node --env-file` no sobrescriben una variable que ya existe en el entorno del proceso. Por eso basta con que `smalti run` ponga el valor en el entorno: el framework lee la referencia del archivo y la ignora porque la variable ya existe. **No es general:** `env_file` de Docker Compose, `docker run --env-file`, `dotenv_values()` y `override: true` leen el archivo sin mirar el entorno y verían la referencia (ver «Riesgos»).
- **Los sandbox de agentes** (seatbelt de Codex, sandbox de Bash de Claude Code) bloquean por defecto `connect()` a sockets Unix: desde ellos `smalti run` no llega a la app. Se documenta (`allowUnixSockets` en Claude Code) y el error lo dice.
- **Worktrees:** la raíz de F8.5 (`ProjectPorts`) se detiene en el primer `.git`, así que cada worktree es una raíz distinta. El baúl necesita la raíz del repo principal (`git rev-parse --git-common-dir`).
- **Scrollback guardado (F2):** `FileSessionArchive` escribe `scrollback/<uuid>.lzfse` al salir y cada 5 minutos. **Observatorio (F3):** muestra argumentos de herramientas recortados a 200 caracteres (`TranscriptLineTranslator`) y guarda en su índice agregados, no textos.

## Enfoques considerados

| Enfoque | Cómo | Por qué sí / por qué no |
| --- | --- | --- |
| **A · Referencias + `smalti run` con filtro de salida (elegido)** | El `.env` lleva `smalti://…`; `smalti run` resuelve con la app, lanza el hijo en una pseudo-terminal propia y filtra su salida | El agente nunca ve ni escribe valores y puede lanzar lo que necesita. El filtro vive en la cadena de procesos de `smalti run`, no en el render: no toca la Decisión de libghostty. Coste: un PTY intermedio bien hecho |
| B · Referencias + `smalti run` sin filtro | Igual, pero el hijo hereda el terminal del panel | Más simple, pero el primer `printenv` o un error con la URL de conexión devuelve el valor al agente. Simón eligió incluir el filtro (2026-12-02) |
| C · Inyectar en todo el shell del panel | El panel arranca con los secretos exportados | Smalti no sabe si en el panel correrá un agente; cualquier `env` los expone. Ya descartado en el roadmap |
| D · Proxy HTTPS de valores de relleno | El proceso recibe valores falsos y un proxy los cambia en la red | Fuera desde el roadmap: intercepta TLS con una CA propia y exige un proceso largo |

Almacenamiento: **archivo cifrado con llave envuelta por la Secure Enclave** (elegido) frente al keychain legado (sin Touch ID impuesto, re-permiso en cada actualización) y frente al keychain moderno (imposible sin Developer ID).

## Decisiones

Aprobadas en el brainstorming (Simón, 2026-12-02): A, con el filtro de salida, y los agentes pueden lanzar procesos con secretos. Lo marcado **(Claude)** es propuesta de Claude para revisar al leer la spec.

| Tema | Elegido | Descartado y por qué |
| --- | --- | --- |
| Quién puede lanzar con secretos | Cualquier proceso del panel, también un agente, con `smalti run`. Cada lanzamiento queda en la auditoría con el panel y si había un agente activo (Simón) | Solo personas: el agente no podría correr tests ni migraciones |
| Alcance del baúl | **Por proyecto y entorno**. El proyecto es la ruta real del repo principal: el padre de `git rev-parse --git-common-dir`, así que todos los worktrees comparten baúl; sin git, el directorio de la raíz del panel. El roadmap dice «workspace»: desde F8.5 el workspace de un proyecto es su raíz **(Claude)** | Por worktree: un agente en un worktree tendría un baúl vacío. Por remoto: dos clones con credenciales distintas chocarían |
| Proyecto movido | El baúl guarda proyectos por ruta. Si la ruta ya no existe, el panel del baúl lo marca «no encontrado» y ⌘K «Reasignar a <proyecto actual>…» mueve sus secretos al proyecto del panel enfocado **(Claude)** | Un ID dentro del repo: el repo podría declararse dueño del baúl de otro |
| Formato de la referencia | `smalti://<entorno>/<NOMBRE>`, relativo al proyecto donde corre `smalti run`. Entorno y nombre: `[A-Za-z0-9_.-]+`. Sin rutas ni nombre del proyecto: el `.env` puede viajar entre máquinas o personas, y cada una resuelve contra su propio baúl **(Claude)** | `smalti://<proyecto>/…`: dos repos con el mismo nombre chocarían y el nombre de la carpeta no es estable |
| Entorno de cada archivo | Al migrar: `.env` y `.env.local` → `default`; `.env.<x>` y `.env.<x>.local` → `<x>`. Se puede cambiar en la confirmación. No se migran las plantillas que F7.5 no considera secretos (`.example`, `.sample`, `.template`, `.dist`, `.defaults`) **(Claude)** | Preguntar siempre: fricción sin ganancia en el caso común |
| Qué resuelve `smalti run` | Las variables de su propio entorno cuyo valor es una referencia, más las referencias de **todos** los `.env*` (salvo plantillas) del directorio actual y de la raíz del proyecto, más las de cada `--env-file <archivo>` (repetible). Si una variable tiene referencias a entornos distintos (`.env` → `default`, `.env.production` → `production`), `smalti run` exige `--env <entorno>` y sale con 78 diciendo cuáles chocan; con `--env`, se queda con las referencias de ese entorno y las demás variables de otros entornos no se inyectan. Una variable ya presente en el entorno con un valor que **no** es referencia no se toca. Las variables del archivo que no son referencias no se inyectan: el framework las lee del archivo como siempre **(Claude)** | Leer solo `.env` y `.env.local`: un build de producción usaría la credencial de desarrollo sin error. Imitar la precedencia de cada framework: cada uno tiene la suya |
| Una referencia sin valor | `smalti run` no lanza nada, sale con 78 (`EX_CONFIG`) y dice qué falta: «falta `prod/DATABASE_URL` en el baúl de <proyecto>» **(Claude)** | Lanzar con la referencia como valor: el proceso fallaría lejos y confuso |
| Con referencias y sin Smalti | Sin `SMALTI_SOCKET`, o si la app no responde (también desde un sandbox), y con referencias: sale con 69 y nunca lanza con la referencia como valor. Sin referencias, `execvp` tal cual **(Claude)** | Lanzar igual: fallo lejano y confuso |
| Llave del baúl | Una llave P-256 de la Secure Enclave con `[.privateKeyUsage, .userPresence]` (Touch ID, o la contraseña del Mac si no hay huella, la tapa está cerrada o se cambiaron las huellas). Envuelve por ECIES (ECDH + HKDF-SHA256 → AES-GCM) la llave de datos de 256 bits; los secretos van cifrados con AES-GCM bajo la llave de datos **(Claude)** | `.biometryCurrentSet`: añadir o quitar una huella invalida la llave y se pierde el baúl. Keychain: ver «Hechos» |
| Dónde vive | `<state>/vault/`: `key.se` (blob de la Secure Enclave, solo sirve en este Mac), `vault.sealed` (secretos cifrados, escritura atómica) y `audit.jsonl`. Permisos `0600`/`0700`. `SecretPaths` (F7.5) suma `<state>/vault/**` **(Claude)** | En el repo: viajaría con él |
| Abrir el baúl | El primer `smalti run` que necesita un valor (o abrir el panel del baúl) pide Touch ID con el motivo «Smalti quiere usar <N> secretos de <proyecto> en el panel <título>» (el programa lo declara el CLI y podría falsearse: va a la auditoría, no al motivo). Queda abierto `[vault] unlock_minutes` (10 por defecto, 0 a 60; 0 = pedir siempre) y se cierra antes al bloquear la pantalla, al dormir el Mac o con ⌘K «Cerrar el baúl». Abierto significa: la llave de datos en memoria de la app; los valores se descifran por petición **(Claude)** | Touch ID por cada lanzamiento: inviable con un agente que corre tests en bucle. Sin plazo: la llave quedaría en memoria todo el día |
| Quién descifra | Solo la app. El CLI pide los valores por el socket (`kind: "vault"`) con el panel, el directorio, las referencias y el programa. La app toma el `audit_token` del par (`LOCAL_PEERTOKEN`, no el pid, que se reutiliza), obtiene su código con `SecCodeCopyGuestWithAttributes` y solo contesta si su cdhash es el del `smalti` de su propio bundle (`Contents/Resources/bin/smalti`, leído al arrancar); si no, deniega sin abrir el baúl y lo anota en la auditoría. Contesta solo con las referencias pedidas. El CLI no escribe los valores en ningún archivo **(Simón, recomendación de Claude)** | Comprobar solo el usuario del par: el socket ya es `0600` y el agente es el mismo usuario. Que el CLI abra la Secure Enclave: dos identidades pidiendo Touch ID |
| Valores en el CLI | Viven en búferes `[UInt8]` propios (nunca `String`) mientras vive el hijo, porque el filtro los necesita, y se ponen a cero (`memset_s`) al terminar **(Claude)** | Borrarlos al lanzar: el filtro se quedaría sin patrones |
| Gestión | Solo en la app: panel del baúl (⌘K «Baúl de secretos…»: proyectos, entornos, nombres, fecha de cambio, último uso; añadir, cambiar, borrar, revelar con Touch ID y copiar con borrado del portapapeles a los 30 s). El CLI no tiene `get`, `set` ni `list` **(Claude)** | `smalti secrets get`: el agente lo llamaría. `set` por CLI: un agente podría pisar o borrar credenciales |
| Migrar un `.env` | ⌘K «Migrar <archivo> al baúl» en el panel enfocado. La confirmación muestra los **nombres**, nunca los valores, y el entorno asignado; se puede excluir una variable. Si el archivo está o estuvo en git (`git log --all -- <archivo>` no vacío), la confirmación avisa: «Este archivo está en el historial de git: los valores siguen en `.git`. Rota esas credenciales». Se migra igual; limpiar el historial queda fuera. Orden: Touch ID → guardar en el baúl → releer y comparar → reescribir el archivo en el sitio (conserva comentarios, orden, comillas y líneas en blanco; solo cambia el valor) → comprobar que el archivo ya no contiene ningún valor migrado. Si un paso falla, el archivo no se toca y el error dice cuál **(Claude)** | Reescribir primero: un fallo dejaría el secreto solo en el baúl a medias o en ningún sitio |
| Copia de recuperación | La llave de la Secure Enclave no sale del Mac: perder el Mac o reinstalar macOS pierde el baúl. ⌘K «Exportar copia de recuperación…» escribe un archivo cifrado con una frase que elige el usuario (PBKDF2-HMAC-SHA256 de CommonCrypto, 600.000 iteraciones → AES-GCM), y «Importar copia de recuperación…» la fusiona. Tras la primera migración la app lo recuerda una vez **(Simón, recomendación de Claude)** | Sin copia: el baúl es la única copia de un secreto migrado. Sincronizar con iCloud: exige el Keychain moderno |
| Filtro de salida | Cada descriptor del hijo se conecta según el del CLI: los que son terminal van a una pseudo-terminal propia (si stdout y stderr son terminal, comparten la PTY como sin `smalti run`); los que no, a tuberías, también filtradas (`2>err.log` sigue separando). Con PTY: modo crudo en la terminal del panel mientras vive el hijo (restaurado al salir, al suspender y ante cualquier error), entrada reenviada, tamaño copiado al inicio y en cada `SIGWINCH`, y el hijo en su propio grupo de procesos con la PTY como terminal de control. Cada byte de salida pasa por un buscador de varios patrones (Aho-Corasick) que cambia cada valor conocido por su referencia **(Claude)** | Filtrar en el render: libghostty es dueño del PTY (Decisión «Procesos al reabrir»). Una sola PTY para todo: juntaría stdout y stderr |
| Señales y salida | `SIGINT`, `SIGQUIT`, `SIGTERM` y `SIGHUP` se reenvían al grupo del hijo. ⌃Z: si el hijo se detiene (`SIGTSTP`), el CLI restaura la terminal y se detiene a sí mismo (`SIGSTOP`), y al reanudarse (`SIGCONT`) vuelve al modo crudo, copia el tamaño y reanuda al hijo. Código de salida: el del hijo; si murió por una señal, el CLI restaura su manejador por defecto y se manda esa misma señal, para que el shell vea la muerte por señal y no un 128 + n **(Claude)** | Salir con 128 + n: zsh y bash no distinguen entonces ⌃C de un `exit 130` |
| Qué cuenta como el valor | El valor tal cual, su forma con codificación de porcentajes y con escapes JSON y, si es una URL con contraseña, la contraseña sola. Solo los fragmentos de 6 bytes o más; un secreto más corto se guarda, pero la app avisa de que no se puede enmascarar **(Claude)** | Base64 y otras codificaciones: la lista no se acaba nunca y eso ya es evasión |
| Un valor partido entre dos lecturas | El filtro retiene el final de una lectura mientras pueda ser el comienzo de un valor y lo suelta cuando llega el byte que decide, al cerrar o a los 30 ms sin más salida (así ningún programa interactivo se congela, tampoco tras un `postgres://`). Si suelta un comienzo y el valor se completa después, el buscador conserva su estado y cambia el resto por la referencia: solo se filtra lo que llegó antes de una pausa de más de 30 ms a mitad del valor, y la contraseña de una URL, como patrón propio, se sigue enmascarando entera si llega tras la pausa **(Claude)** | Retener sin plazo: congela programas. Olvidar el estado al soltar: el resto del valor saldría en claro |
| Enmascarar lo que Smalti guarda o enseña | Un `SecretMasker` en memoria de la app, construido al abrir el baúl con **todos** los secretos del baúl (de todos los proyectos), con huellas (longitud + hash rodante de 64 bits + HMAC-SHA256 con una clave aleatoria por arranque de la app), sin texto en claro; sobrevive al cierre del baúl hasta que la app sale. Se aplica al guardar el scrollback, en el timeline (`TranscriptTextPolicy` nueva: `MaskedText`), en el Observatorio y en los registros. Si el baúl no se abrió en esta ejecución, no se enmascara nada y no se pide Touch ID para ello: la app no entregó ningún valor, y los transcripts anteriores a la migración no deberían tenerlos porque F7.5 ya negaba la lectura de `.env` **(Claude)** | Guardar en disco un índice de enmascarado: permitiría probar contraseñas débiles sin Touch ID. Pedir Touch ID al abrir el timeline: fricción diaria por un caso raro |
| Auditoría | `audit.jsonl`: fecha, proyecto, entorno, nombres (nunca valores), panel, programa (`argv[0]` y argumentos redactados por `CommandRedaction`), si el panel tenía un agente (de los hooks o de F6), pid, código de salida y cuántas veces actuó el filtro. Se ve en el panel del baúl; se queda con 90 días o 10.000 entradas **(Claude)** | Guardar el comando en claro: puede llevar credenciales |
| Configuración | `[vault] unlock_minutes` (10) y `[vault] enabled` (verdadero). Con `enabled = false`, `smalti run` lanza el hijo tal cual, sin filtro, y avisa si encuentra referencias **(Claude)** | Más opciones (lista de variantes, tamaños): YAGNI |

## Alcance

### `smalti run`

```text
smalti run [--env <entorno>] [--env-file <archivo>]… [--] <programa> [argumentos…]
```

- Sin referencias, ejecuta el programa tal cual (`execvp`), sin PTY ni filtro: no cuesta nada, dentro o fuera de Smalti.
- Con referencias: pide los valores a la app. Sin `SMALTI_SOCKET` o si la app no responde, sale con 69 (`EX_UNAVAILABLE`): «Smalti no está abierto o este proceso no llega a su socket (¿un sandbox?): no se pueden leer los secretos». Nunca lanza con la referencia como valor.
- Si el usuario cancela Touch ID, sale con 77 (`EX_NOPERM`) y «Baúl cerrado: se canceló Touch ID»; si la petición llega con la pantalla bloqueada, se rechaza igual.
- Los valores viven solo en la memoria del CLI (búferes propios, a cero al terminar) y en el entorno del hijo.
- `smalti run` dentro de otro `smalti run` filtra una sola vez: el interior detecta `SMALTI_RUN_FILTERED=1` y no abre otra PTY.

### Panel del baúl

Un panel lateral, como el timeline (F9), con: proyecto actual arriba; entornos como secciones; por secreto, nombre, «cambiado hace…», «usado hace…» y un aviso si es demasiado corto para enmascarar. Acciones solo por teclado y ⌘K (principio «sin botones fijos»): añadir (↵ en la fila vacía), cambiar, borrar (con confirmación), revelar (Touch ID, se oculta a los 10 s), copiar y ver la auditoría del proyecto. Maqueta en «Huecos de diseño».

### Avisos

- Migración hecha: «<N> secretos de <archivo> están en el baúl» y, la primera vez, el recordatorio de la copia de recuperación.
- La app no notifica cada `smalti run`: la auditoría es el registro. Durante el lanzamiento, la cabecera del panel muestra un candado sobrio mientras el hijo vive (estado, no botón).

## Fuera de alcance

- Enmascarar en el render lo que **no** sale de `smalti run` (un valor pegado a mano, un proceso que lo obtiene de la red).
- Evasión deliberada (`smalti run -- sh -c 'echo $X | base64'`): queda documentada, como en F7.5.
- El proxy HTTPS de relleno, sincronizar o compartir el baúl entre personas o Macs (más allá de la copia de recuperación) e integraciones con 1Password, Doppler o similares.
- Reescribir los transcripts de Claude o de otros harnesses en disco: no son de Smalti; el timeline los enmascara al mostrarlos.
- Gestionar secretos desde el CLI.

## Diseño técnico

### Módulos

| Dónde | Qué |
| --- | --- |
| `SmaltiCore/Domain/Vault/` | `SecretReference` (parseo y formato), `SecretName`, `VaultEnvironment`, `EnvFile` (parseo y reescritura que conserva formato), `EnvMigration` (plan y verificación), `SecretVariants` (qué fragmentos enmascarar), `OutputMasker` (Aho-Corasick en streaming con retención), `SecretMasker` (huellas), `VaultAuditEntry`, `VaultSettings` |
| `SmaltiCore/Application/` | `ResolveSecrets` (petición del CLI → valores o error tipado), `MigrateEnvFile`, `ManageSecrets` (añadir, cambiar, borrar, revelar), `VaultSession` (abrir, plazo, cerrar por bloqueo o sueño, con reloj falso en pruebas), `RecoveryCopy`, y los puertos `VaultStore` (leer y escribir el archivo sellado), `VaultKey` (envolver y desenvolver la llave de datos), `VaultAudit` y `ScreenLockEvents` |
| `SecureEnclaveVaultAdapter` (paquete nuevo) | Único que importa CryptoKit, LocalAuthentication y CommonCrypto: `SecureEnclaveVaultKey` (y `SoftwareVaultKey`, la misma ECIES con una llave P-256 de software, para pruebas y para el flag de Debug), `SealedVaultFile`, `PassphraseRecovery`. Errores traducidos a `VaultError` |
| `FileSessionAdapter` | `FileVaultAudit` (JSONL con rotación) |
| `IPCAdapter` | `kind: "vault"`; `smalti run` (`RunCommand`, `PseudoTerminal`, `OutputFilter` que usa `OutputMasker` de `SmaltiCore`) |
| App | Composición, panel del baúl, migración en ⌘K, Touch ID (motivo localizado), candado en la cabecera, `MaskedText` en el timeline, el masker en el guardado de scrollback, el Observatorio y `DiagnosticLog` |

`SmaltiCore` sigue en Swift puro: el buscador y las huellas usan solo `UInt8`/`UInt64`; el HMAC llega por un puerto (`SecretFingerprints`) que implementa el adaptador.

### Flujo

```text
agente o persona ── smalti run -- npm test
   │  lee entorno + .env* + --env-file → referencias (choque de entornos sin --env → 78)
   │  sin referencias ──────────────────────────────▶ execvp tal cual
   ▼
socket (kind vault: panel, cwd, referencias, programa)
   ▼
app: audit_token del par → ¿cdhash del smalti del bundle? ── no → deny + auditoría
   ▼
app: VaultSession ── cerrado → Touch ID (motivo) ── cancelado → 77
   │  abierto → descifra solo lo pedido → auditoría (sin valores) → SecretMasker
   ▼
CLI: entorno del hijo con los valores ─ PTY ─ hijo
   hijo ── salida ──▶ OutputMasker (valor → smalti://env/NOMBRE) ──▶ panel (libghostty)
   panel ◀─ entrada, SIGWINCH, señales ─▶ hijo;  código de salida del hijo
```

### Configuración y flags de prueba

- `[vault] enabled`, `[vault] unlock_minutes`.
- `-SmaltiVaultSoftwareKey` (solo Debug): `SoftwareVaultKey` en lugar de la Secure Enclave y una autorización falsa (`-SmaltiVaultAuthorize yes|no`) en lugar de Touch ID.
- `-SmaltiVaultRoot <dir>`: estado del baúl en un directorio temporal.
- `-SmaltiScreenLocked YES` (ya existe, F7.5 A1) también cierra el baúl.

## Criterios de aceptación

| # | Criterio | Cómo se verifica |
| --- | --- | --- |
| C1 | **Cierre del roadmap:** tras migrar un `.env` de prueba con 6 secretos (URL de Postgres con contraseña, token, JSON en una línea, valor con comillas y `#`, valor multilínea entre comillas y uno corto), ningún valor aparece en claro en el repo de prueba, en `<state>` (incluidos auditoría, scrollback y registros exportados) ni en temporales: búsqueda de bytes de cada valor y de sus variantes | Adaptador + XCUITest con `-SmaltiVaultSoftwareKey` y búsqueda en el árbol |
| C2 | La migración conserva el archivo byte a byte salvo los valores; un fallo en cualquier paso deja el archivo intacto y el baúl sin cambios a medias | Dominio (`EnvFile`, `EnvMigration`) + adaptador con fallos inyectados |
| C3 | `smalti run` inyecta solo las referencias; `node --env-file=.env` y un cargador estilo dotenv ven el valor real y no la referencia; sin referencias se comporta como `execvp` (mismo pid, sin PTY); referencias de entornos distintos sin `--env` → 78 nombrando las variables; con `--env production`, solo las de ese entorno; worktree y repo principal resuelven el mismo baúl | Dominio + prueba del CLI con servidor falso y repos temporales (+ `node` si está instalado, si no se salta) |
| C4 | El hijo imprime cada valor y variante entera, partida byte a byte, partida entre lecturas y pegada a otro texto: en la salida solo aparece la referencia; texto parecido pero distinto pasa intacto | Dominio (`OutputMasker`, casos límite: 0, 1 y 9 secretos, solapes, prefijos comunes) + CLI |
| C5 | Con PTY: el hijo ve una terminal (`isatty`), recibe el tamaño y su cambio, `^C` le llega como `SIGINT`, un programa interactivo de prueba (lee una línea y responde) funciona; `2>archivo` sigue separando stderr (filtrado); ⌃Z detiene y `fg` reanuda con la terminal restaurada en medio; el código de salida se respeta y la muerte por señal se ve como tal (`$?` y `WIFSIGNALED` igual que sin `smalti run`) | Prueba del CLI |
| C6 | Latencia: el filtro añade menos de 1 ms por lectura de 64 KB con 50 secretos, y un comienzo de 1 a 3 bytes se suelta a los 30 ms | Dominio (medición) + CLI |
| C7 | Touch ID: abrir, plazo vencido, `unlock_minutes = 0`, bloqueo de pantalla y sueño cierran; cancelar da 77; con la app cerrada da 69 | Dominio (`VaultSession`, reloj falso) + CLI + XCUITest con flags |
| C8 | La Secure Enclave real: crear una llave efímera y recargarla desde su blob, y que un blob alterado dé `VaultError` con contexto (automático, sin huella ni persistencia); envolver y desenvolver con la ECIES compartida (automático con `SoftwareVaultKey`); el uso con huella real se anota como aplazado en el checklist | Adaptador |
| C9 | Enmascarado de lo guardado: un valor impreso fuera de `smalti run` (con el baúl abierto en esta ejecución) no aparece en el scrollback guardado, ni en el timeline (mostrar, copiar, fragmento de búsqueda), ni en el Observatorio | Dominio (`SecretMasker`) + XCUITest con fixtures |
| C10 | Auditoría: cada lanzamiento queda con nombres, panel, agente sí/no y código de salida; ningún valor ni argumento sin redactar; rotación a 10.000 entradas | Dominio + adaptador + guarda |
| C11 | El CLI no tiene forma de listar, leer, cambiar ni borrar secretos: solo `run`. Una petición `vault` de un binario que no es el `smalti` del bundle (un `python3` que escribe en el socket) se deniega sin abrir el baúl y queda en la auditoría | CLI + adaptador del socket (verificador de código con un fake en el dominio y uno real contra un binario firmado ad hoc de prueba) |
| C12 | Copia de recuperación: exportar e importar en otro estado temporal da el mismo baúl; frase incorrecta → error tipado sin tocar nada | Adaptador |
| C13 | En reposo con el baúl cerrado: sin temporizadores ni hilos del baúl; GPU en reposo como en F10 | Medición al cierre |
| C14 | Textos en español e inglés desde el catálogo; ⌘K tiene todas las acciones; ninguna acción del baúl sin atajo | `strings-catalog.test.sh` + `LocalizationTests` + `CommandPaletteTests` |

## Huecos de diseño

- Panel del baúl, confirmación de migración, candado en la cabecera y motivo de Touch ID: maqueta `F11-assets/mockup.html` antes del bloque de la app, en la línea de `Paleta.dc.html` (lista y confirmación) y del timeline (panel lateral). Se le envía a Simón; si no responde, se sigue con la recomendación (como en F8.5 y F9).

## Riesgos

| Riesgo | Efecto | Mitigación |
| --- | --- | --- |
| Un TUI cuenta columnas y la referencia tiene otro largo que el valor | Una línea mal alineada en ese programa | Aceptado: solo pasa cuando se iba a mostrar un secreto |
| Un secreto corto o común (`admin`) | Falsos positivos o no se puede enmascarar | Mínimo de 6 bytes y aviso en el panel |
| Perder el Mac o reinstalar | Se pierde el baúl | Copia de recuperación y recordatorio tras la primera migración |
| Una herramienta lee el `.env` sin mirar el entorno (`dotenv` con `override: true`, `dotenv_values()`, `env_file` de Docker Compose, `docker run --env-file`) | El proceso o el contenedor ve la referencia | Documentado en la ayuda, con la salida: en Compose, `environment: [DATABASE_URL]` (pasa la variable del entorno de `smalti run`) en lugar de `env_file` |
| Un agente en sandbox (Codex, sandbox de Bash de Claude Code) | `smalti run` no llega al socket: 69 | El mensaje lo dice; la ayuda explica `allowUnixSockets` |
| Una actualización de Smalti cambia el cdhash del CLI | Si la app leyera un cdhash viejo, denegaría todo | La app lee el cdhash de su propio bundle al arrancar, no lo guarda |
| Evasión deliberada | El valor llega al agente | Fuera de alcance, documentado |

## Plan de pruebas y revisiones

Como en F10: bloques de 3–5 tareas (dominio, adaptadores y CLI, app), dos revisiones intermedias, mutación ≥ 80 % de los archivos de `SmaltiCore` que cambie la fase, XCUITest solo de lo afectado y mediciones al cierre.

## Cambios en otros documentos (con esta spec)

- `docs/ROADMAP.md` (F11): «Keychain» → «archivo cifrado con llave de la Secure Enclave» (por la firma ad hoc), y el filtro de salida de `smalti run` entra; «enmascarar en la pantalla» sigue fuera para lo que no sale de `smalti run`.
- `docs/PROJECT.md`: el paquete `SecureEnclaveVaultAdapter` en la arquitectura, `<state>/vault/` en «Estado» y la fila de F11 en las fases.
- `CLAUDE.md`: el comando de pruebas del paquete nuevo y los flags de prueba del baúl.
