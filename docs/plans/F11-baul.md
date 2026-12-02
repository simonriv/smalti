# F11 · Baúl de secretos — Plan de implementación

> **Para agentes:** ejecución nativa (`.claude/rules/workflow.md`): Claude implementa cada tarea en esta sesión, en bloques, con dos revisiones intermedias y una final acotada. Pasos con casillas (`- [ ]`).

**Objetivo:** los `.env` llevan referencias `smalti://<entorno>/<NOMBRE>`, los valores viven en un baúl cifrado con una llave de la Secure Enclave, `smalti run` los inyecta solo en el proceso que lanza y filtra su salida, y lo que Smalti guarda o enseña los enmascara. Se publica como 0.11.0.

**Arquitectura:** `SmaltiCore` tiene el vocabulario (`SecretReference`, `EnvFile`), el filtro en streaming (`OutputMasker`), las huellas (`SecretMasker`), la identidad del proyecto (`ProjectIdentity`) y los casos de uso (`VaultSession`, `ResolveSecrets`, `MigrateEnvFile`, `ManageSecrets`, `RecoveryCopy`) sobre los puertos `VaultKey`, `VaultStore`, `VaultAudit`, `SecretFingerprints` y `VaultAuthorizer`. `SecureEnclaveVaultAdapter` (paquete nuevo) hace la criptografía. `IPCAdapter` añade la petición `vault`, la verificación del binario que llama y `smalti run` (PTY, señales, filtro). `FileSessionAdapter` guarda la auditoría y `TOMLConfigAdapter` lee `[vault]`. La app compone todo, abre Touch ID, pinta el panel del baúl y la migración, y aplica el masker al scrollback, al timeline, al Observatorio y a los registros.

**Stack:** Swift 6, CryptoKit (Secure Enclave, AES-GCM, HKDF, HMAC), LocalAuthentication, CommonCrypto (PBKDF2), Security (`SecCode`), Darwin (`openpty`, `termios`, señales), AppKit/SwiftUI, Swift Testing, XCUITest.

**Spec:** `docs/specs/F11-baul.md`.

## Restricciones globales

- Referencia: `smalti://<entorno>/<NOMBRE>`, entorno y nombre `[A-Za-z0-9_.-]+`. Entorno de un archivo: `.env`/`.env.local` → `default`; `.env.<x>`/`.env.<x>.local` → `<x>`. Plantillas excluidas: `.example`, `.sample`, `.template`, `.dist`, `.defaults`.
- Proyecto: padre del `--git-common-dir` (worktrees comparten); sin git, el directorio de la raíz del panel.
- Códigos de salida de `smalti run`: 78 (referencia sin valor, choque de entornos sin `--env`), 69 (sin socket o app sin responder), 77 (Touch ID cancelado, pantalla bloqueada, binario no verificado). Sin referencias: `execvp`, sin PTY.
- Llave: P-256 de la Secure Enclave `[.privateKeyUsage, .userPresence]`; ECIES = ECDH + HKDF-SHA256 → AES-GCM; llave de datos de 256 bits; secretos en AES-GCM. Recuperación: PBKDF2-HMAC-SHA256, 600.000 iteraciones → AES-GCM.
- Estado en `<state>/vault/`: `key.se`, `vault.sealed`, `audit.jsonl`; directorio `0700`, archivos `0600`, escritura atómica.
- `[vault] enabled = true`, `[vault] unlock_minutes = 10` (0…60; 0 = Touch ID siempre). Se cierra al bloquear la pantalla, al dormir y con ⌘K.
- Filtro: fragmentos ≥ 6 bytes (valor, `%`-codificado, escapado JSON, contraseña de URL); retención con suelta a los 30 ms y estado conservado; < 1 ms por lectura de 64 KB con 50 secretos.
- Masker de la app: todos los secretos del baúl, huellas (longitud + hash rodante de 64 bits + HMAC-SHA256 con clave por arranque), sin texto en claro; nada si el baúl no se abrió en esta ejecución.
- Auditoría: sin valores; argumentos por `CommandRedaction`; 90 días o 10.000 entradas.
- La app solo contesta a `vault` si el cdhash del par (`LOCAL_PEERTOKEN` → `SecCodeCopyGuestWithAttributes`) es el de `Contents/Resources/bin/smalti` de su bundle, leído al arrancar.
- El CLI no tiene `get`, `set` ni `list`: solo `run`.
- Textos: `VaultTexts.spanish`/`.english` (dominio) y `Localizable.xcstrings` (vistas). Atajos sin ⌥ suelto; todo en ⌘K.
- Pruebas: nunca el baúl real, Touch ID ni un `.env` de Simón; `SoftwareVaultKey` con `-SmaltiVaultSoftwareKey`, `-SmaltiVaultAuthorize yes|no`, `-SmaltiVaultRoot <dir>`; las del adaptador solo crean llaves efímeras de la Secure Enclave. UI tests con `isolatedSmalti(language:)`, `-SmaltiShellCommand "/bin/zsh -f"` y `check-daily-untouched.sh`. `swift test --disable-keychain`.

## Foco de revisión

1. **Valor partido justo en el borde de una lectura y después una pausa** (un `print` con `flush` a mitad de la URL): se suelta el comienzo a los 30 ms y el resto sale como referencia, no en claro (T3, T9).
2. **Un TUI a pantalla completa (`vim`, `less`, `top`) bajo `smalti run`**: modo crudo, tamaño, ⌃Z/`fg` y salida restauran la terminal; nada queda en modo crudo si el CLI muere por una señal (T9).
3. **Dos `smalti run` a la vez con el baúl cerrado** (un agente lanza tests en paralelo): un solo Touch ID abre para los dos; si se cancela, los dos salen con 77 (T4, T11).
4. **Un `.env` raro** (`export KEY=…`, comillas simples y dobles, `#` dentro y fuera de comillas, multilínea, CRLF, BOM, clave repetida, sin salto final): la migración reescribe solo los valores y deja el resto byte a byte (T2).
5. **Proyecto en un worktree o en una ruta con espacios y tildes**: el CLI y la app llegan a la misma raíz y al mismo baúl (T4, T9).

---

## Bloque 1 · Dominio

### Task 1: Vocabulario y `[vault]`

**Files:**
- Create: `Packages/SmaltiCore/Sources/SmaltiCore/Domain/Vault/SecretReference.swift` (`SecretName`, `VaultEnvironment`, `SecretReference`), `Domain/Vault/VaultSettings.swift`, `Packages/TOMLConfigAdapter/Sources/TOMLConfigAdapter/VaultReader.swift`
- Modify: `Domain/Config/SmaltiConfig.swift` (`public var vault = VaultSettings.standard`), `TOMLConfigStore.swift`
- Test: `Tests/SmaltiCoreTests/Vault/SecretReferenceTests.swift`, `VaultSettingsTests.swift`, `Packages/TOMLConfigAdapter/Tests/TOMLConfigAdapterTests/VaultReaderTests.swift`

**Interfaces:**
- Produces: `struct SecretName: Hashable, Sendable, Codable { init?(_ raw: String) ; let raw: String }`, `struct VaultEnvironment` (igual, más `static let standard = "default"`), `struct SecretReference: Hashable, Sendable { let environment: VaultEnvironment; let name: SecretName; init?(parsing: String); var text: String }`; `struct VaultSettings: Equatable, Sendable { var isEnabled: Bool; var unlockMinutes: Int; static let standard }`; `VaultReader.read(_:) throws(ConfigError) -> VaultSettings`.

- [ ] **Step 1:** Pruebas que fallan: `SecretReference(parsing: "smalti://prod/DATABASE_URL")` → `prod`/`DATABASE_URL`, `text` vuelve a dar lo mismo; rechazos: `smalti://prod`, `smalti:///X`, `smalti://pr od/X`, `smalti://prod/X/Y`, `SMALTI://prod/X`, `""`, comillas alrededor (las quita `EnvFile`, no esto); `unlock_minutes` 0 y 60 valen, -1 y 61 → `ConfigError` con la clave; sin sección → `standard` (`true`, 10).
- [ ] **Step 2:** Rojo (`swift test --package-path Packages/SmaltiCore --filter SecretReference` y `--filter VaultSettings`; `swift test --package-path Packages/TOMLConfigAdapter --filter VaultReader`).
- [ ] **Step 3:** Implementar siguiendo `GuardsReader`/`ReviewReader`, con recarga en vivo.
- [ ] **Step 4:** Verde y commit `feat(vault): add secret references and [vault] settings`.

### Task 2: `EnvFile` y el plan de migración

**Files:**
- Create: `Domain/Vault/EnvFile.swift`, `Domain/Vault/EnvMigration.swift`
- Test: `Tests/SmaltiCoreTests/Vault/EnvFileTests.swift`, `EnvMigrationTests.swift`

**Interfaces:**
- Produces: `struct EnvFile: Equatable, Sendable { init(bytes: [UInt8]); let entries: [Entry]; func replacingValues(_ new: [SecretName: String]) -> [UInt8]; struct Entry { let name: SecretName; let value: String; let reference: SecretReference?; let valueRange: Range<Int> } }`; `enum EnvFileKind { static func environment(forFileNamed: String) -> VaultEnvironment?` (nil para plantillas) `}`; `struct EnvMigration: Equatable, Sendable { static func plan(file: EnvFile, fileName: String, excluding: Set<SecretName>, environment: VaultEnvironment?) -> EnvMigration; let secrets: [SecretName: String]; let environment: VaultEnvironment; let rewritten: [UInt8]; func leftovers(in bytes: [UInt8]) -> [SecretName] }`.

- [ ] **Step 1:** Pruebas que fallan, una por concepto (Foco 4): `export KEY=v`; `K="a # b"` conserva el `#`; `K=a # comentario` corta en el comentario; `'…'` sin expansión; `"…"` multilínea; CRLF; BOM; clave repetida (gana la última, como dotenv; las dos se reescriben); sin salto final; líneas en blanco y comentarios intactos; valor que ya es referencia no entra en la migración; `replacingValues` reescribe solo `valueRange` y escribe la referencia sin comillas; `environment(forFileNamed:)`: `.env`→`default`, `.env.local`→`default`, `.env.production.local`→`production`, `.env.example`→nil; `leftovers` encuentra un valor migrado que siga en los bytes.
- [ ] **Step 2:** Rojo.
- [ ] **Step 3:** Implementar un lexer por bytes (no regex): el rango del valor incluye sus comillas.
- [ ] **Step 4:** Verde y commit `feat(vault): parse and rewrite .env files`.

### Task 3: Filtro en streaming y huellas

**Files:**
- Create: `Domain/Vault/SecretVariants.swift`, `Domain/Vault/OutputMasker.swift`, `Domain/Vault/SecretMasker.swift`
- Modify: `Application/` nuevo `VaultPorts.swift` (puerto `SecretFingerprints`)
- Test: `Tests/SmaltiCoreTests/Vault/SecretVariantsTests.swift`, `OutputMaskerTests.swift`, `SecretMaskerTests.swift`

**Interfaces:**
- Produces:
  - `enum SecretVariants { static let minimumLength = 6; static func fragments(of value: [UInt8]) -> [[UInt8]] }` (valor, `%`-codificado, escapado JSON, contraseña de URL; solo los de ≥ 6 bytes, sin repetidos).
  - `struct MaskPattern: Sendable { let bytes: [UInt8]; let replacement: [UInt8] }`.
  - `struct OutputMasker: Sendable { init(patterns: [MaskPattern]); mutating func feed(_ bytes: [UInt8]) -> [UInt8]; var heldCount: Int; mutating func flushHeld() -> [UInt8]; mutating func finish() -> [UInt8]; private(set) var replacements: Int }`. `flushHeld()` suelta lo retenido **sin** reiniciar el autómata: si el patrón se completa después, el resto se cambia por `replacement` (Foco 1).
  - `protocol SecretFingerprints: Sendable { func fingerprint(_ bytes: ArraySlice<UInt8>) -> [UInt8] }` (HMAC con clave por arranque, en el adaptador).
  - `struct SecretMasker: Sendable { init(secrets: [(value: [UInt8], replacement: String)], fingerprints: some SecretFingerprints); func masked(_ text: String) -> String; static let empty }` (hash rodante de 64 bits por longitud distinta → confirmar con la huella; no guarda los valores).
- [ ] **Step 1:** Pruebas (C4, C6): 0, 1 y 9 patrones; valor entero, pegado a texto, byte a byte, partido en el borde; dos patrones solapados (`abcdef12`, `cdef1234`) y uno prefijo de otro (gana el más largo); texto parecido intacto; `flushHeld` a mitad y después el resto → comienzo en claro + reemplazo; `finish` suelta un comienzo que nunca se completó; `replacements` cuenta; variantes de `postgres://u:p%40ss1234@h/db` incluyen `p@ss1234` y `p%40ss1234`; JSON escapa `"` y `\`; fragmento < 6 se descarta; `SecretMasker.masked` sustituye y no deja el valor en `String(describing:)`; medición: 64 KB con 50 patrones < 1 ms en release (prueba marcada `.timeLimit` y con umbral en Debug ×20).
- [ ] **Step 2:** Rojo.
- [ ] **Step 3:** Aho-Corasick por bytes (tabla de transiciones `[[Int32]]` de 256 columnas construida en `init`); lo retenido es la salida pendiente del nodo actual.
- [ ] **Step 4:** Verde y commit `feat(vault): stream masker and fingerprints`.

### Task 4: Proyecto, sesión del baúl y resolver

**Files:**
- Create: `Domain/Vault/ProjectIdentity.swift`, `Domain/Vault/Vault.swift` (contenido descifrado: `[ProjectKey: [VaultEnvironment: [SecretName: SecretRecord]]]`, `SecretRecord` con `value: [UInt8]`, `changedAt`, `lastUsedAt`), `Application/VaultSession.swift`, `Application/ResolveSecrets.swift`
- Modify: `Application/VaultPorts.swift` (`VaultKey`, `VaultStore`, `VaultAuthorizer`, `VaultAudit`, `TreeFiles`)
- Test: `Tests/SmaltiCoreTests/Vault/ProjectIdentityTests.swift`, `VaultSessionTests.swift`, `ResolveSecretsTests.swift`, fakes en `SmaltiCoreTestSupport/VaultFakes.swift`

**Interfaces:**
- Produces:
  - `struct ProjectKey: Hashable, Codable, Sendable { let path: String }`; `enum ProjectIdentity { static func root(of directory: String, files: some TreeFiles) -> ProjectKey }` (sube hasta `.git`; si `.git` es archivo, sigue `gitdir:` y su `commondir`; sin git, el propio directorio). `protocol TreeFiles { func kind(at: String) -> FileKind?; func text(at: String) -> String?; func realPath(_: String) -> String }`.
  - `protocol VaultKey: Sendable { func wrap(_ dataKey: [UInt8]) throws(VaultError) -> [UInt8]; func unwrap(_ blob: [UInt8], reason: String) async throws(VaultError) -> [UInt8] }`; `protocol VaultStore { func read() throws(VaultError) -> SealedVault?; func write(_: SealedVault) throws(VaultError) }`; `protocol VaultAudit { func append(_: VaultAuditEntry) throws(VaultError); func entries(for: ProjectKey) -> [VaultAuditEntry] }`; `enum VaultError: Error, Equatable` (`cancelled`, `screenLocked`, `unreadable(operation:cause:)`, `tampered`, `missing([SecretReference])`, `conflict([SecretName])`, `untrustedCaller`, `disabled`).
  - `@MainActor final class VaultSession { init(key:store:settings:clock:); func open(reason: String) async throws(VaultError) -> Vault; var isOpen: Bool; func close(); func screenLocked(_: Bool); func update(_: VaultSettings); func save(_: Vault) throws(VaultError) }` — una sola apertura en curso a la vez: peticiones concurrentes esperan la misma (Foco 3); plazo `unlockMinutes` desde la apertura; `0` cierra tras cada uso.
  - `struct VaultRequest: Sendable { let pane: PaneID?; let directory: String; let references: [String: SecretReference]; let program: String; let arguments: [String]; let hasAgent: Bool }`; `@MainActor struct ResolveSecrets { func callAsFunction(_ request: VaultRequest) async -> Result<[String: [UInt8]], VaultError> }` — escribe la auditoría (sin valores) y alimenta el `SecretMasker`.
- [ ] **Step 1:** Pruebas: worktree → raíz del principal; submódulo (su propio `.git` en `.git/modules`) → raíz del submódulo; ruta con espacios y tildes; sin git → el directorio. `VaultSession` con reloj falso: abre una vez, dos `open` concurrentes → un solo `unwrap`; plazo vencido → vuelve a pedir; `unlock_minutes = 0`; `screenLocked(true)` cierra y rechaza con `.screenLocked`; cancelar → `.cancelled` para los dos. `ResolveSecrets`: referencia ausente → `.missing` con todas las ausentes; con baúl vacío no pide Touch ID si nada se puede resolver; `enabled = false` → `.disabled`; auditoría con nombres y `CommandRedaction` en los argumentos (C10).
- [ ] **Step 2:** Rojo.
- [ ] **Step 3:** Implementar; el `Vault` se serializa como JSON dentro de `SealedVault` (`version`, `wrappedKey`, `nonce`, `ciphertext`).
- [ ] **Step 4:** Verde y commit `feat(vault): vault session and secret resolution`.

### Task 5: Migrar, gestionar, recuperar, textos y guardia

**Files:**
- Create: `Application/MigrateEnvFile.swift`, `Application/ManageSecrets.swift`, `Application/RecoveryCopy.swift`, `Domain/Vault/VaultAuditEntry.swift`, `Domain/Texts/VaultTexts.swift`
- Modify: `Domain/Guard/SecretPaths.swift` (`~/Library/Application Support/Smalti*/vault/**`), `Application/VaultPorts.swift` (`EnvFiles`: leer, escribir atómico, `isTrackedInGit`; `RecoveryCipher`)
- Test: `MigrateEnvFileTests.swift`, `ManageSecretsTests.swift`, `RecoveryCopyTests.swift`, `VaultAuditEntryTests.swift`, `SecretPathsTests.swift` (casos nuevos), catálogo de textos de dominio

**Interfaces:**
- Produces: `MigrateEnvFile.preview(file: String, root: ProjectKey) throws(VaultError) -> MigrationPreview` (nombres, entorno, `isInGitHistory`, cortos sin enmascarar); `MigrateEnvFile.run(_ preview:, excluding:, environment:) async throws(VaultError) -> Int` en el orden de la spec (abrir → guardar → releer y comparar → reescribir → `leftovers` vacío; cualquier fallo antes de reescribir deja el archivo intacto y el baúl como estaba); `ManageSecrets` (`add`, `change`, `delete`, `reveal`, `reassign(from:to:)`); `RecoveryCopy.export(passphrase:) -> [UInt8]`, `import(_:passphrase:)` (fusiona; en conflicto gana el más reciente por `changedAt`).
- [ ] **Step 1:** Pruebas (C2, C12): fallo inyectado en cada paso → archivo idéntico byte a byte y baúl sin cambios; éxito → `leftovers` vacío y los valores en el baúl; `.env` en el historial de git → `isInGitHistory`; reveal exige baúl abierto; `reassign` mueve sin duplicar; recuperación con frase incorrecta → `VaultError` sin tocar nada; `SecretPaths` niega `Read` de `…/Smalti Dev/vault/vault.sealed` y deja pasar `…/Smalti/scrollback/x`; `VaultTexts` en los dos idiomas.
- [ ] **Step 2:** Rojo.
- [ ] **Step 3:** Implementar.
- [ ] **Step 4:** Verde, `swift format lint --strict`, suite completa de `SmaltiCore` y commit `feat(vault): migrate, manage and recover secrets`.

## Bloque 2 · Adaptadores y CLI

### Task 6: `SecureEnclaveVaultAdapter`

**Files:**
- Create: `Packages/SecureEnclaveVaultAdapter/Package.swift` (como `ImageIOAdapter`), `Sources/SecureEnclaveVaultAdapter/{EnvelopeCipher,SecureEnclaveVaultKey,SoftwareVaultKey,SealedVaultFile,PassphraseRecovery,HMACFingerprints}.swift`, prueba de guarda de imports
- Modify: `App/Smalti.xcodeproj/project.pbxproj` (paquete local y producto), `CLAUDE.md` (comando de pruebas), `scripts/` de formato si listan paquetes
- Test: `Tests/SecureEnclaveVaultAdapterTests/*` y el contrato compartido `VaultKeyContract` en `SmaltiCoreTestSupport` (C8)

**Interfaces:**
- Consumes: puertos de T3–T5.
- Produces: `SecureEnclaveVaultKey(blobFile: URL)` (crea la llave la primera vez; `unwrap` con `LAContext` y `localizedReason`), `SoftwareVaultKey(privateKey:)`, `SealedVaultFile(directory: URL)` (`0700`/`0600`, atómico), `PassphraseRecovery` (`RecoveryCipher`), `HMACFingerprints()` (clave aleatoria en `init`).
- [ ] **Step 1:** Pruebas: contrato `VaultKey` (wrap→unwrap da lo mismo; blob alterado → `.tampered`) para `SoftwareVaultKey` y, solo creación y recarga del blob sin `unwrap`, para la Secure Enclave efímera; `SealedVaultFile` escribe con permisos y no deja temporales; ningún valor de prueba en los bytes del archivo; PBKDF2 con 600.000 iteraciones y frase incorrecta → error; `HMACFingerprints` de dos instancias difiere.
- [ ] **Step 2:** Rojo (`swift test --disable-keychain --package-path Packages/SecureEnclaveVaultAdapter`).
- [ ] **Step 3:** Implementar; errores de CryptoKit/LA traducidos a `VaultError` con operación y causa.
- [ ] **Step 4:** Verde, el app compila con el paquete enlazado, commit `feat(vault): Secure Enclave key and sealed vault file`.

### Task 7: Auditoría en disco

**Files:**
- Create: `Packages/FileSessionAdapter/Sources/FileSessionAdapter/FileVaultAudit.swift`
- Test: `Packages/FileSessionAdapter/Tests/FileSessionAdapterTests/FileVaultAuditTests.swift`

**Interfaces:**
- Produces: `FileVaultAudit(file: URL, clock:)` implementa `VaultAudit`; recorta a 10.000 entradas y 90 días al añadir.
- [ ] **Step 1:** Pruebas (C10): añade y lee por proyecto; rotación por número y por edad; línea corrupta se salta; permisos `0600`; la guarda de que ninguna entrada serializada contiene un valor de prueba.
- [ ] **Step 2–4:** Rojo, implementar, verde y commit `feat(vault): audit log file`.

### Task 8: Petición `vault` y verificación del que llama

**Files:**
- Create: `Packages/IPCAdapter/Sources/IPCAdapter/CallerVerifier.swift`, `Packages/IPCAdapter/Sources/SmaltiIPCProtocol/VaultWire.swift`
- Modify: `IPCProtocol.swift` (`vaultKind`), `UnixSocketTelemetry.swift` (`vaultRequests() -> AsyncStream<VaultCall>`, la conexión espera como `guard`)
- Test: `IPCAdapterTests/VaultRequestTests.swift`, `CallerVerifierTests.swift`, `SmaltiIPCProtocolTests/VaultWireTests.swift`

**Interfaces:**
- Produces: `struct VaultWire` (petición: pane, directory, references `[nombre: texto]`, program, arguments; respuesta: `values` en base64 o `error` con código 69/77/78 y mensaje); `protocol CallerVerifier: Sendable { func isTrusted(_ client: Int32) -> Bool }` con `CodeSigningCallerVerifier(expectedCDHash:)` (`getsockopt(LOCAL_PEERTOKEN)` → `SecCodeCopyGuestWithAttributes(kSecGuestAttributeAudit)` → `kSecCodeInfoUnique`) y `CodeSigningCallerVerifier.cdhash(ofBinaryAt:)`; `VaultCall { request: VaultRequest; reply: @Sendable (Result<[String: [UInt8]], VaultError>) -> Void }`.
- [ ] **Step 1:** Pruebas (C11): el par es el propio proceso de pruebas → con su cdhash se acepta, con otro se deniega con `untrustedCaller` sin emitir `VaultCall`; petición mal formada → error; app que no contesta en el plazo → 69; la respuesta nunca se escribe en registros.
- [ ] **Step 2–4:** Rojo, implementar, verde y commit `feat(vault): vault requests over the socket from the bundled CLI only`.

### Task 9: `smalti run`

**Files:**
- Create: `Packages/IPCAdapter/Sources/smalti/{RunCommand,RunReferences,PseudoTerminal,ChildProcess,OutputPump,SignalRelay}.swift`
- Modify: `main.swift` (despacha `run` antes de leer stdin)
- Test: `SmaltiCLITests/RunCommandTests.swift` (servidor falso en un socket temporal), `RunTerminalTests.swift` (PTY de prueba como «panel»), fixtures en `Tests/SmaltiCLITests/Fixtures/run/`

**Interfaces:**
- Consumes: `SecretReference`, `EnvFile`, `EnvFileKind`, `ProjectIdentity`, `OutputMasker`, `SecretVariants`, `VaultWire`.
- Produces: `RunReferences.collect(environment:, directory:, root:, envFiles:, chosen: VaultEnvironment?) -> Result<[String: SecretReference], RunProblem>` (78 en choque sin `--env`); `RunCommand.run(_ arguments: [String], environment:, transport:) -> Never`.
- [ ] **Step 1:** Pruebas (C3, C5, Foco 1–2): sin referencias → `execvp` (el hijo es el mismo pid, `isatty` igual que el padre); con referencias y sin socket → 69 sin lanzar; choque de entornos → 78 nombrando variables; `--env production`; `node --env-file=.env` (si hay `node`) y un script `python3` estilo dotenv ven el valor; el hijo imprime valor y variantes → solo referencias; `printf` con pausa de 50 ms a mitad → comienzo + referencia; `2>err.log` separado y filtrado; `isatty` en el hijo, tamaño inicial y tras `SIGWINCH`; `^C` → el hijo recibe `SIGINT` y el CLI muere por `SIGINT` (`WIFSIGNALED`); `exit 3` → 3; ⌃Z → el CLI se detiene, la terminal sale del modo crudo, `SIGCONT` la vuelve a poner y reanuda al hijo; `SMALTI_RUN_FILTERED=1` evita la PTY anidada; con `[vault] enabled = false` la app contesta `disabled` y el CLI lanza tal cual, sin filtro, avisando en stderr de las referencias sin resolver; los valores se ponen a cero al salir.
- [ ] **Step 2:** Rojo (`swift test --package-path Packages/IPCAdapter --filter Run`).
- [ ] **Step 3:** Implementar: `posix_spawn` con `POSIX_SPAWN_SETSID` y la PTY esclava como terminal de control (`TIOCSCTTY`) o tuberías por descriptor; bucle con `poll` sobre entrada, maestro y tuberías, con plazo de 30 ms solo mientras `heldCount > 0`; `SignalRelay` con `DispatchSource` de señales; `termios` restaurado en `atexit`, al suspender y en cada salida de error.
- [ ] **Step 4:** Verde, suites completas de `IPCAdapter`, `FileSessionAdapter`, `TOMLConfigAdapter`, `SecureEnclaveVaultAdapter`, `SmaltiCore`; formato; commit `feat(vault): smalti run with injected secrets and filtered output`.

### Revisión intermedia 1

- [ ] Revisor nuevo sobre el diff del Bloque 1 y 2; corregir importantes y menores en una tanda, cada uno con su prueba RED→GREEN.
- [ ] Mutación: `mutate.py --package Packages/SmaltiCore --changed-since origin/develop`; matar sobrevivientes con pruebas nuevas verificadas a mano.

## Bloque 3 · App

### Task 10: Maqueta

**Files:**
- Create: `docs/specs/F11-assets/mockup.html` (`?view=panel|migrate|audit|empty|locked&lang=es|en`), capturas `mockup-*-{es,en}.png`

- [ ] **Step 1:** Maqueta con los tokens de `docs/design/README.md`: panel lateral del baúl (proyecto, entornos, filas con nombre, «cambiado/usado hace…», aviso de corto), confirmación de migración (nombres, entorno, exclusión, aviso de git), auditoría, vacío, candado en la cabecera.
- [ ] **Step 2:** Capturas con Chrome sin interfaz; enviarlas a Simón (SendUserFile) y seguir con la recomendación si no responde. Commit `docs(vault): mockup`.

### Task 11: Composición, Touch ID y respuestas al CLI

**Files:**
- Create: `App/Smalti/Vault/{VaultCoordinator,TouchIDAuthorizer,VaultLockObserver}.swift`
- Modify: `AppComposition.swift` (un único sitio), `Domain/Config/LaunchSettings.swift` (`-SmaltiVaultSoftwareKey`, `-SmaltiVaultAuthorize`, `-SmaltiVaultRoot`), `ScreenLockObserver.swift` (también avisa al baúl; sueño con `NSWorkspace.willSleepNotification`)
- Test: `App/SmaltiUITests/VaultTests.swift` (`testRunInjectsAndMasks`, `testCancelledTouchIDExits77`, `testLockClosesVault`)

- [ ] **Step 1:** XCUITest que falla: en un panel con `-SmaltiShellCommand "/bin/zsh -f"`, un `.env` temporal con una referencia y el baúl de prueba con su valor; `"$SMALTI_CLI" run -- printenv KEY` muestra la referencia en pantalla y `"$SMALTI_CLI" run -- sh -c 'test "$KEY" = "<valor>" && echo ok'` muestra `ok`; con `-SmaltiVaultAuthorize no` sale 77; con `-SmaltiScreenLocked YES` sale 77.
- [ ] **Step 2:** Rojo con `scripts/test-ui.sh VaultTests`.
- [ ] **Step 3:** Composición: `VaultSession` + `ResolveSecrets` sobre `vaultRequests()`, cdhash de `Contents/Resources/bin/smalti` al arrancar, `SecretMasker` compartido, candado en la cabecera del panel mientras viva el `smalti run` (de la petición al cierre de la conexión).
- [ ] **Step 4:** Verde y commit `feat(vault): compose the vault and answer smalti run`.

### Task 12: Panel del baúl y ⌘K

**Files:**
- Create: `App/Smalti/Vault/{VaultPanelController,VaultPanelView,VaultRowView,VaultAuditView}.swift`
- Modify: `CommandPaletteController.swift` (acciones), `KeyRouter.swift`, `Localizable.xcstrings`, `Domain/Commands` (ids)
- Test: `VaultTests` (`testPanelAddChangeDelete`, `testRevealHidesAfterTimeout`, `testAuditShowsNamesOnly`, `testReassignMissingProject`), `CommandPaletteTests` (acciones nuevas)

- [ ] **Step 1–4:** Prueba que falla → panel según la maqueta, acciones solo por teclado y ⌘K («Baúl de secretos…», «Cerrar el baúl», «Exportar copia de recuperación…», «Importar copia de recuperación…», «Reasignar a <proyecto>…»), copia con borrado del portapapeles a los 30 s, revelar 10 s → verde → commit `feat(vault): vault panel and commands`.

### Task 13: Migración desde ⌘K

**Files:**
- Create: `App/Smalti/Vault/{MigrationController,MigrationView}.swift`
- Modify: `CommandPaletteController.swift` («Migrar <archivo> al baúl» por cada `.env*` no plantilla de la raíz del panel enfocado), notificaciones
- Test: `VaultTests` (`testMigrateLeavesNoValueOnDisk` — C1, busca los bytes de los 6 valores y sus variantes en el repo temporal, en `-SmaltiVaultRoot`, en el estado de prueba y en los registros exportados; `testMigrateWarnsGitHistory`; `testRecoveryReminderOnce`)

- [ ] **Step 1–4:** Prueba que falla → confirmación con nombres, entorno editable, exclusión, aviso de git; aviso de hecho y recordatorio único de la copia → verde → commit `feat(vault): migrate .env files from ⌘K`.

### Task 14: Enmascarar lo que Smalti guarda y enseña, ayuda y textos

**Files:**
- Create: `App/Smalti/Vault/MaskedText.swift` (`TranscriptTextPolicy`)
- Modify: `AppComposition.swift:895` (`VerbatimText` → `MaskedText`), `SaveSession` (aplica un `ScrollbackMask` antes de `keep`: nuevo parámetro de dominio `mask: @Sendable (String) -> String`, por defecto identidad), Observatorio (texto de argumentos), `DiagnosticLog` (export), `Help/` (sección del baúl con Docker, `override`, sandbox), `CLAUDE.md` (comandos y flags), `Localizable.xcstrings`
- Test: dominio `SaveSessionTests` (máscara aplicada), `VaultTests/testSavedScrollbackIsMasked`, `TimelineTests` con fixture que contiene el valor (mostrar, copiar, fragmento de búsqueda; C9), `LocalizationTests`, `scripts/tests/strings-catalog.test.sh`, `scripts/tests/network-surface.test.sh`

- [ ] **Step 1–4:** Pruebas que fallan → implementar → verde → commit `feat(vault): mask secrets in what Smalti keeps and shows`.

### Revisión intermedia 2

- [ ] Revisor nuevo sobre el diff del Bloque 3; una tanda de correcciones con RED→GREEN; regresión de `VaultTests`, `TimelineTests`, `CommandPaletteTests`, `LocalizationTests`, `ApprovalTests`; mutación `--changed-since` de la rama.

## Bloque 4 · Cierre

### Task 15: Checklist, mediciones y revisión final

- [ ] `docs/specs/F11-checklist.md` con C1–C14 (uso con huella real: aplazado), capturas de la app junto a la maqueta.
- [ ] Mediciones: C6 (filtro) y C13 (GPU en reposo con el baúl cerrado: `scripts/measure-gpu-idle.sh`).
- [ ] Revisión final (revisor nuevo, modelo más capaz) acotada a lo que cruza bloques, las tandas de correcciones y la spec en conjunto; una tanda de correcciones; mutación de cierre ≥ 80 % (`--changed-since origin/develop`); suites unitarias completas de los paquetes tocados en verde (código de salida, no pipes).

### Task 16: 0.11.0

- [ ] Notas `docs/releases/v0.11.0.md`, versión y build como en 0.10.0, `progress.md`.
- [ ] PR `feature/f11-vault` → `develop`, merge; PR `develop` → `main`, merge; tag `v0.11.0`; release en verde; appcast y docs en smalti-web; tap de Homebrew; comprobar que el diario se actualiza por Sparkle.
