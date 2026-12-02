"""Descargas de Smalti.dmg por versión, desde la API de releases de GitHub (stdin, la salida de
`gh api --paginate repos/<repo>/releases`).

Cuenta la DMG directa, las instalaciones con Homebrew (el cask la descarga de GitHub) y las
actualizaciones de Sparkle (también la descargan de GitHub). No separa instalaciones nuevas de
actualizaciones: las descargas de la última versión aproximan los usuarios activos.
"""

import json
import sys
from dataclasses import asdict, dataclass

ASSET = "Smalti.dmg"


@dataclass(frozen=True)
class Release:
    version: str
    published: str
    downloads: int


def _version_key(version):
    return tuple(int(part) for part in version.split("."))


def flatten(pages):
    """`gh api --paginate --slurp` gives one list per page."""
    return [release for page in pages for release in (page if isinstance(page, list) else [page])]


def summary(releases):
    """Las versiones publicadas (sin borradores), la más nueva primero, con las descargas de su DMG."""
    rows = [
        Release(
            version=release["tag_name"].removeprefix("v"),
            published=(release.get("published_at") or "")[:10],
            downloads=sum(a["download_count"] for a in release.get("assets", []) if a["name"] == ASSET),
        )
        for release in releases
        if not release.get("draft")
    ]
    return sorted(rows, key=lambda row: _version_key(row.version), reverse=True)


def report(rows):
    if not rows:
        return "No hay versiones publicadas."
    header = "Versión"
    width = max([len(header)] + [len(row.version) for row in rows])
    lines = [f"{header.ljust(width)}  Publicada   Descargas"]
    lines += [f"{row.version.ljust(width)}  {row.published.ljust(10)}  {row.downloads:>9}" for row in rows]
    total = sum(row.downloads for row in rows)
    lines += [
        "",
        f"Total: {total} descargas de {ASSET} en {len(rows)} versiones",
        f"Última versión ({rows[0].version}): {rows[0].downloads} (aprox. usuarios activos que ya actualizaron)",
    ]
    return "\n".join(lines)


def as_json(rows):
    return json.dumps(
        {
            "total": sum(row.downloads for row in rows),
            "latest": asdict(rows[0]) if rows else None,
            "releases": [asdict(row) for row in rows],
        },
        ensure_ascii=False,
    )


def main(argv):
    rows = summary(flatten(json.load(sys.stdin)))
    print(as_json(rows) if "--json" in argv else report(rows))


if __name__ == "__main__":
    main(sys.argv[1:])
