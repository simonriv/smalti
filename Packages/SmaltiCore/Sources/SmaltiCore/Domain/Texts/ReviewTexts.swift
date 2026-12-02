/// F10: the words of the review before integrating: the prompt Claude reads, the reasons of each answer, the card
/// and Neovim's help line.
public struct ReviewTexts: Sendable, Equatable {
    public let prompt: TextTemplate
    public let comments: PluralText
    public let lineSingle: TextTemplate
    public let lineRange: TextTemplate
    public let baseSide: String
    public let more: PluralText
    public let rejectedWithoutComments: TextTemplate
    public let stillOpen: TextTemplate
    public let approvedLate: TextTemplate
    public let cardTitle: String
    public let cardSummary: TextTemplate
    public let files: PluralText
    public let uncommitted: PluralText
    public let noEditor: String
    public let unreadableDraft: TextTemplate
    public let noBase: TextTemplate
    public let help: String
    /// Neovim's review script: a binary file, the comment field's title, the approve confirmation and its yes key,
    /// and what it says when Smalti did not take the decision.
    public let binaryLabel: String
    public let commentTitle: String
    public let confirmApprove: PluralText
    public let yesKey: String
    public let sendFailed: String

    public static let spanish = ReviewTexts(
        prompt:
            "Revisión de Smalti: no ejecutes `{command}` todavía. El usuario revisó {branch} frente a {base} y dejó {comments}. Corrígelos y vuelve a intentarlo; Smalti pedirá otra revisión.",
        comments: PluralText(one: "{count} comentario", other: "{count} comentarios"),
        lineSingle: "{path}, línea {line}", lineRange: "{path}, líneas {start}–{end}",
        baseSide: "(versión base, línea borrada)",
        more: PluralText(
            one: "Hay {count} comentario más en {path}.", other: "Hay {count} comentarios más en {path}."),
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
        noEditor: "No hay Neovim 0.10 o posterior: decide con ⌘⇧↩ o ⌘⇧⎋.",
        unreadableDraft: "No se pudieron leer los comentarios ({reason}): se rechazó sin ellos.",
        noBase: "No existe ninguna rama base ({branches}).",
        help: "Tab archivo · ]c cambio · c comentar · x borrar · e editar · S enviar · A aprobar · q cerrar · ? ayuda",
        binaryLabel: "binario", commentTitle: "Comentario (Enter guarda, Esc cancela)",
        confirmApprove: PluralText(
            one: "Hay {count} comentario sin enviar. ¿Aprobar de todas formas? (s/n)",
            other: "Hay {count} comentarios sin enviar. ¿Aprobar de todas formas? (s/n)"),
        yesKey: "s", sendFailed: "Smalti no recibió la decisión: inténtalo de nuevo.")

    public static let english = ReviewTexts(
        prompt:
            "Smalti review: do not run `{command}` yet. The user reviewed {branch} against {base} and left {comments}. Address them and try again; Smalti will ask for another review.",
        comments: PluralText(one: "{count} comment", other: "{count} comments"),
        lineSingle: "{path}, line {line}", lineRange: "{path}, lines {start}–{end}",
        baseSide: "(base version, deleted line)",
        more: PluralText(
            one: "{count} more comment is in {path}.", other: "{count} more comments are in {path}."),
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
        noEditor: "Neovim 0.10 or later is not available: decide with ⌘⇧↩ or ⌘⇧⎋.",
        unreadableDraft: "The comments could not be read ({reason}): rejected without them.",
        noBase: "None of the base branches exists ({branches}).",
        help: "Tab file · ]c change · c comment · x delete · e edit · S send · A approve · q close · ? help",
        binaryLabel: "binary", commentTitle: "Comment (Enter saves, Esc cancels)",
        confirmApprove: PluralText(
            one: "{count} comment is not sent. Approve anyway? (y/n)",
            other: "{count} comments are not sent. Approve anyway? (y/n)"),
        yesKey: "y", sendFailed: "Smalti did not get the decision: try again.")
}
