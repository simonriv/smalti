/// F10: the words of the review before integrating: the prompt Claude reads, the reasons of each answer, the card
/// and Neovim's help line.
public struct ReviewTexts: Sendable, Equatable {
    public let prompt: TextTemplate
    public let comments: PluralText
    public let lineSingle: TextTemplate
    public let lineRange: TextTemplate
    public let baseSide: String
    public let more: PluralText
    /// When the overflow file could not be written: the comments left out of the prompt.
    public let notSent: PluralText
    public let overflowUnwritable: TextTemplate
    /// The agent itself tried to decide its review with `smalti review`.
    public let selfReview: String
    public let rejectedWithoutComments: TextTemplate
    public let stillOpen: TextTemplate
    public let approvedLate: TextTemplate
    public let cardTitle: String
    public let cardSummary: TextTemplate
    public let files: PluralText
    public let uncommitted: PluralText
    public let noEditor: TextTemplate
    public let unreadableDraft: TextTemplate
    public let noBase: TextTemplate
    /// Final review: what git could not do, in the interface's words.
    public let gitFailed: TextTemplate
    /// Final review: a late outcome waits because another agent session runs in the pane.
    public let otherSession: String
    public let help: String
    /// `?` in Neovim: every key, one per line.
    public let helpDetail: [String]
    /// Neovim's review script: a binary file, the comment field's title, the approve confirmation and its yes key,
    /// and what it says when Smalti did not take the decision.
    public let binaryLabel: String
    public let commentTitle: String
    public let confirmApprove: PluralText
    public let yesKey: String
    public let sendFailed: String
    /// The card's footer and its two endings; ⌘K's three entries per review.
    public let cardFooter: TextTemplate
    public let expires: TextTemplate
    public let expiredNote: String
    public let paletteApprove: TextTemplate
    public let paletteSubmit: TextTemplate
    public let paletteReopen: TextTemplate
    /// Review 2: the review pane could not open; `[review]` was turned off while a review waits.
    public let paneFailed: String
    public let stillOpenAfterDisable: String

    public static let spanish = ReviewTexts(
        prompt:
            "Revisión de Smalti: no ejecutes `{command}` todavía. El usuario revisó {branch} frente a {base} y dejó {comments}. Corrígelos y vuelve a intentarlo; Smalti pedirá otra revisión.",
        comments: PluralText(one: "{count} comentario", other: "{count} comentarios"),
        lineSingle: "{path}, línea {line}", lineRange: "{path}, líneas {start}–{end}",
        baseSide: "(versión base, línea borrada)",
        more: PluralText(
            one: "Hay {count} comentario más en {path}.", other: "Hay {count} comentarios más en {path}."),
        notSent: PluralText(
            one: "{count} comentario no cupo y no se envió.", other: "{count} comentarios no cupieron y no se enviaron."
        ),
        overflowUnwritable:
            "No se pudo guardar el resto de los comentarios ({reason}): se enviaron los que cabían y el borrador se conserva.",
        selfReview:
            "Solo el usuario decide la revisión de Smalti. No ejecutes `smalti review`: espera a que el usuario revise.",
        rejectedWithoutComments:
            "El usuario revisó el cambio en Smalti y no aprobó `{command}`. No lo ejecutes ni lo intentes por otra vía: pregúntale qué quiere cambiar.",
        stillOpen:
            "La revisión sigue abierta en Smalti. No ejecutes `{command}` ni lo intentes por otra vía: espera el mensaje del usuario.",
        approvedLate: "Revisión aprobada en Smalti: puedes continuar con `{command}`.",
        cardTitle: "Revisión antes de integrar", cardSummary: "{branch} → {base} · {files}",
        files: PluralText(one: "{count} archivo", other: "{count} archivos"),
        uncommitted: PluralText(
            one: "{count} archivo sin commit no entra en la revisión",
            other: "{count} archivos sin commit no entran en la revisión"),
        noEditor: "No hay Neovim 0.10 o posterior: decide con {approve} o {send}.",
        unreadableDraft: "No se pudieron leer los comentarios ({reason}): se rechazó sin ellos.",
        noBase: "No existe ninguna rama base ({branches}).",
        gitFailed: "Git no pudo leer el cambio ({operation}: {reason}).",
        otherSession: "La decisión de la revisión espera a la sesión de Claude que la pidió: en este panel corre otra.",
        help:
            "Tab archivo · ]c cambio · c comentar · V rango · x borrar · e editar · S enviar · A aprobar · q cerrar · ? ayuda",
        helpDetail: [
            "↑ ↓  mover el cursor", "Tab ⇧Tab  archivo siguiente y anterior (o clic en la lista)",
            "]c [c  cambio siguiente y anterior", "c  comentar la línea", "V ↑↓ c  comentar un rango de líneas",
            "x  borrar el comentario de la línea", "e  editar el comentario de la línea",
            "S  enviar los comentarios a Claude", "A  aprobar e integrar", "q  cerrar sin decidir", "?  esta ayuda",
        ],
        binaryLabel: "binario", commentTitle: "Comentario (Enter guarda, Esc cancela)",
        confirmApprove: PluralText(
            one: "Hay {count} comentario sin enviar. ¿Aprobar de todas formas? (s/n)",
            other: "Hay {count} comentarios sin enviar. ¿Aprobar de todas formas? (s/n)"),
        yesKey: "s", sendFailed: "Smalti no recibió la decisión: inténtalo de nuevo.",
        cardFooter: "{approve} aprobar   {send} enviar comentarios   {expires}", expires: "vence en {minutes} min",
        expiredNote: "plazo vencido: llega a Claude cuando espere",
        paletteApprove: "Aprobar revisión de “{quote}” en {workspace}",
        paletteSubmit: "Enviar revisión de “{quote}” en {workspace}",
        paletteReopen: "Reabrir revisión de “{quote}” en {workspace}",
        paneFailed: "No se pudo abrir la revisión en Neovim: decídela desde la tarjeta o ⌘K.",
        stillOpenAfterDisable: "La revisión abierta sigue esperando tu decisión.")

    public static let english = ReviewTexts(
        prompt:
            "Smalti review: do not run `{command}` yet. The user reviewed {branch} against {base} and left {comments}. Address them and try again; Smalti will ask for another review.",
        comments: PluralText(one: "{count} comment", other: "{count} comments"),
        lineSingle: "{path}, line {line}", lineRange: "{path}, lines {start}–{end}",
        baseSide: "(base version, deleted line)",
        more: PluralText(
            one: "{count} more comment is in {path}.", other: "{count} more comments are in {path}."),
        notSent: PluralText(
            one: "{count} comment did not fit and was not sent.",
            other: "{count} comments did not fit and were not sent."),
        overflowUnwritable:
            "The rest of the comments could not be saved ({reason}): the ones that fit were sent and the draft is kept.",
        selfReview: "Only the user decides Smalti's review. Do not run `smalti review`: wait for the user to review.",
        rejectedWithoutComments:
            "The user reviewed the change in Smalti and did not approve `{command}`. Do not run it or try another way: ask them what to change.",
        stillOpen:
            "The review is still open in Smalti. Do not run `{command}` or try another way: wait for the user's message.",
        approvedLate: "Review approved in Smalti: you can go ahead with `{command}`.",
        cardTitle: "Review before integrating", cardSummary: "{branch} → {base} · {files}",
        files: PluralText(one: "{count} file", other: "{count} files"),
        uncommitted: PluralText(
            one: "{count} uncommitted file is not part of the review",
            other: "{count} uncommitted files are not part of the review"),
        noEditor: "Neovim 0.10 or later is not available: decide with {approve} or {send}.",
        unreadableDraft: "The comments could not be read ({reason}): rejected without them.",
        noBase: "None of the base branches exists ({branches}).",
        gitFailed: "Git could not read the change ({operation}: {reason}).",
        otherSession:
            "The review's decision waits for the Claude session that asked for it: another one runs in this pane.",
        help: "Tab file · ]c change · c comment · V range · x delete · e edit · S send · A approve · q close · ? help",
        helpDetail: [
            "↑ ↓  move the cursor", "Tab ⇧Tab  next and previous file (or click the list)",
            "]c [c  next and previous change", "c  comment on the line", "V ↑↓ c  comment on a range of lines",
            "x  delete the line's comment", "e  edit the line's comment", "S  send the comments to Claude",
            "A  approve and integrate", "q  close without deciding", "?  this help",
        ],
        binaryLabel: "binary", commentTitle: "Comment (Enter saves, Esc cancels)",
        confirmApprove: PluralText(
            one: "{count} comment is not sent. Approve anyway? (y/n)",
            other: "{count} comments are not sent. Approve anyway? (y/n)"),
        yesKey: "y", sendFailed: "Smalti did not get the decision: try again.",
        cardFooter: "{approve} approve   {send} send comments   {expires}", expires: "expires in {minutes} min",
        expiredNote: "deadline passed: reaches Claude once it waits",
        paletteApprove: "Approve Review of “{quote}” in {workspace}",
        paletteSubmit: "Send Review of “{quote}” in {workspace}",
        paletteReopen: "Reopen Review of “{quote}” in {workspace}",
        paneFailed: "The review could not open in Neovim: decide it from the card or ⌘K.",
        stillOpenAfterDisable: "The open review still waits for your decision.")
}
