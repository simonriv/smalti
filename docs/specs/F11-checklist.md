# F11 · Baúl de secretos — Checklist de cierre

Spec: `docs/specs/F11-baul.md` · Plan: `docs/plans/F11-baul.md` · Fecha: 2026-12-02

## Cómo se verificó

- **Nunca el baúl real ni Touch ID:** las UI tests usan `-SmaltiVaultRoot` temporal, `-SmaltiVaultSoftwareKey YES` (llave de software), `-SmaltiVaultAuthorize yes|no` y `-SmaltiVaultSeed`; el adaptador de la Secure Enclave solo crea llaves efímeras (sin huella ni persistencia).
- **Nunca un `.env`, un Claude ni un `~/.claude` reales:** los `.env` los escriben las pruebas en carpetas temporales; el CLI se prueba con un servidor falso (`FakeVaultApp`) y repos de usar y tirar.
- **Guarda del Smalti diario:** las mediciones y la regresión de cierre pasaron por `scripts/check-daily-untouched.sh` con `SMALTI_DAILY_PID`. El diario siguió abierto y con su estado intacto.

## Criterios

| # | Criterio | Resultado |
| --- | --- | --- |
| C1 | Ningún valor en claro tras migrar 6 secretos | ✅ XCUITest `testMigrateLeavesNoValueOnDisk`: las seis formas (URL con contraseña, token, JSON en una línea, comillas y `#`, multilínea entre comillas, corto), búsqueda de bytes del valor, base64 y percent-encoding en el proyecto, el baúl, `<state>` (auditoría y scrollback `.lzfse` descomprimido) y los registros exportados; `SealedVaultFileTests/noValueInTheBytesOnDisk` |
| C2 | Byte a byte salvo los valores; un fallo deja todo intacto | ✅ `EnvFileTests`, `EnvMigrationTests`, `MigrateEnvFileTests` (fallos inyectados, archivo cambiado antes y durante Touch ID, **valor distinto ya en el baúl → se niega**, revisión final); `FileEnvFiles` con enlaces simbólicos |
| C3 | `smalti run` inyecta solo las referencias | ✅ `RunCommandTests` (sin referencias = `execvp` con el mismo pid, choque de entornos → 78, `--env`, cargador estilo dotenv), `RunReferencesTests` (raíz del checkout en worktrees, `--env-file`) |
| C4 | El hijo nunca muestra un valor | ✅ `OutputMaskerTests` (0, 1 y 9 secretos, byte a byte, borde de lectura, solapes, prefijos), `SecretVariantsTests` (**también con los `\r\n` de la terminal**, revisión final), `RunCommandTests/theValueAndItsVariantsLeaveAsTheReference` y **`aNestedRunUnderTheSameFilterMasksItsOwnValues`** (revisión final) |
| C5 | PTY: `isatty`, tamaño, ⌃C, ⌃Z/`fg`, stderr separado, salida y señales | ✅ `RunTerminalTests` (8) y `RunCommandTests/standardErrorStaysSeparateAndMasked`, `theChildsExitIsTheCLIs` |
| C6 | < 1 ms por lectura de 64 KB con 50 secretos; comienzo suelto a los 30 ms | ✅ **0,27 ms** en release (`SMALTI_MEASURE=1 swift test -c release --filter sixtyFour`); umbral de Debug en la suite (mejor de 5); `aPauseInsideTheValueReleasesTheStartAndMasksTheRest` |
| C7 | Abrir, plazo, `unlock_minutes = 0`, bloqueo y sueño cierran; cancelar 77; app cerrada 69 | ✅ `VaultSessionTests` (reloj falso), XCUITest `testTheVaultClosesAtItsDeadline`, `testShorterTimeOnReloadClosesTheVault`, `testLockClosesVault`, `testCancelledTouchIDExits`; `referencesWithoutTheSocketExit` (69). Sueño: `VaultLockObserver` por código |
| C8 | Secure Enclave real: llave efímera, blob alterado, ECIES | ✅ `VaultKeyTests` (`secureEnclaveKeyIsCreatedAndReloadedFromItsBlob`, `garbageSecureEnclaveBlobIsTampered`, `secureEnclaveWrapsWithoutTouchID`) |
| C9 | Enmascarado de lo guardado | ✅ XCUITest `testSavedScrollbackIsMasked`, `TimelineTests/testAVaultValueIsMaskedInTheTimeline`; `MaskedTranscriptsTests`, `ClaudeTranscriptsTests/maskedSummariesReachTheIndexOnDisk` |
| C10 | Auditoría sin valores; rotación a 10.000 | ✅ `ResolveSecretsTests` (`finishedRunIsAuditedWithoutValues`, `refusalIsAuditedRightAway`), `VaultAuditPanelTests`, XCUITest `testAuditShowsNamesOnly` |
| C11 | El CLI solo tiene `run`; otro binario se deniega y se audita | ✅ `CallerVerifierTests` (cdhash real de un binario firmado ad hoc), `VaultRequestTests/untrustedCallerIsRefusedWithoutACall`, `ResolveSecretsTests/untrustedCallerIsAudited` |
| C12 | Copia de recuperación: ida y vuelta; frase incorrecta → error tipado | ✅ `RecoveryCopyTests`, `RecoveryAndFingerprintTests` (PBKDF2 con las iteraciones de la spec, frase incorrecta); la copia se crea 0600 desde el principio |
| C13 | En reposo con el baúl cerrado: sin temporizadores; GPU como en F10 | ✅ GPU **media 1,5 %** (criterio ≤ 10 %); el temporizador del plazo existe solo con el baúl abierto |
| C14 | Español e inglés; ⌘K tiene todas las acciones | ✅ `strings-catalog.test.sh`, XCUITest `LocalizationTests`, `CommandPaletteTests`, `VaultCommandsTests`; ayuda (⌘?) con la sección «Baúl de secretos» |

## Mutación

- Revisión intermedia 1: **88,1 %** (222 mutantes); 20 sobrevivientes muertos con pruebas nuevas verificadas aplicando el mutante a mano y 3 equivalentes eliminados.
- Revisión intermedia 2 (`--changed-since 38122da`): **89,3 %** (122 mutantes); los 8 sobrevivientes, muertos con pruebas nuevas verificadas a mano.
- Cierre (`--changed-since 9811726`, lo que no mutó ninguna revisión intermedia; regla nueva de `testing.md`): **100 %** (5 mutantes).

## Revisiones

- Intermedia 1 (dominio, adaptadores y CLI): 1 crítico, 5 importantes y 4 menores, corregidos con RED→GREEN.
- Intermedia 2 (app): 5 importantes, 6 menores y 2 huecos de C1/C9, corregidos; regresión `VaultTests`, `TimelineTests`, `CommandPaletteTests`, `LocalizationTests`, `ApprovalTests`, `HelpTests` en verde (85/85).
- Final: 2 críticos (`smalti run` anidado no filtraba sus propios valores; los valores multilínea salían por la PTY con `\r\n`), 2 importantes (migrar `.env.local` tras `.env` pisaba un valor; el volcado a disco del baúl no se llamaba) y 7 menores. Corregidos los críticos, los importantes y tres menores (plazo al cambiar los ajustes, portapapeles «solo este Mac», `errno`); además, los rechazos de la migración ya muestran su texto y no su código.

### Menores aplazados (revisión final)

- El índice del Observatorio conserva resúmenes de herramientas anteriores a que el baúl conociera el valor (los transcripts de `~/.claude` también los tienen).
- No hay UI test de exportar e importar la copia de recuperación desde la app (el adaptador cubre la ida y vuelta).
- Los valores concedidos siguen en la memoria de la app mientras dura el `smalti run`.
- Peticiones y finales llegan por dos flujos (carrera teórica, separados ≥ 250 ms).
- El primer guardado crea la llave sin Touch ID y deja el baúl abierto `unlock_minutes`.

## Capturas

`docs/specs/F11-assets/`, junto a las maquetas `mockup-*`: cerrado, lista, auditoría, migración y ventana, en español e inglés (`f11-vault-{locked,panel,audit,migrate,window}-{es,en}.png`, `TEST_RUNNER_SMALTI_CAPTURE=1 scripts/test-ui.sh VaultTests/testCaptureVaultSpanish VaultTests/testCaptureVaultEnglish`). Diferencias con el tablero: las capturas tienen un solo secreto sembrado (el tablero muestra siete y otro proyecto) y la ruta temporal del runner en el subtítulo; la vista vacía no se capturó (la cubre `testMigrateWarnsGitHistory`). Al capturar se corrigieron la nota de la tarjeta (sin margen ni relleno inferior) y el pie de teclas (la primera etiqueta se comprimía a una letra).

## Aplazado (uso real, cuando la app esté terminada)

- Touch ID con huella real: abrir, cancelar (77) y el aviso del sistema con el motivo.
- Sueño real del Mac con el baúl abierto.
- `node --env-file=.env` con un proyecto real y `npm run dev` largo bajo `smalti run`.
