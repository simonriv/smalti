"""Pruebas de downloads.py: el resumen de descargas desde la API de releases de GitHub, sin red."""

import json
import unittest

import downloads

RELEASES = [
    {"tag_name": "v0.9.0", "published_at": "2026-11-29T20:00:00Z", "draft": False,
     "assets": [{"name": "Smalti.dmg", "download_count": 7}, {"name": "notes.txt", "download_count": 40}]},
    {"tag_name": "v0.8.5", "published_at": "2026-11-27T10:00:00Z", "draft": False,
     "assets": [{"name": "Smalti.dmg", "download_count": 3}]},
    {"tag_name": "v0.10.0", "published_at": "2026-12-03T10:00:00Z", "draft": True,
     "assets": [{"name": "Smalti.dmg", "download_count": 0}]},
    {"tag_name": "v0.8.0", "published_at": "2026-11-26T10:00:00Z", "draft": False, "assets": []},
]


class SummaryTests(unittest.TestCase):
    def test_counts_only_the_dmg_of_published_releases_newest_first(self):
        rows = downloads.summary(RELEASES)

        self.assertEqual([(r.version, r.downloads) for r in rows], [("0.9.0", 7), ("0.8.5", 3), ("0.8.0", 0)])

    def test_versions_sort_numerically_not_as_text(self):
        releases = [
            {"tag_name": "v0.9.0", "published_at": "2026-11-29T00:00:00Z", "draft": False, "assets": []},
            {"tag_name": "v0.10.0", "published_at": "2026-12-03T00:00:00Z", "draft": False, "assets": []},
        ]

        self.assertEqual([r.version for r in downloads.summary(releases)], ["0.10.0", "0.9.0"])

    def test_report_has_total_and_latest(self):
        text = downloads.report(downloads.summary(RELEASES))

        self.assertIn("Total: 10 descargas de Smalti.dmg en 3 versiones", text)
        self.assertIn("Última versión (0.9.0): 7", text)
        self.assertIn("0.9.0", text.splitlines()[1])

    def test_pages_from_gh_slurp_are_flattened(self):
        pages = [RELEASES[:2], RELEASES[2:]]

        self.assertEqual(len(downloads.summary(downloads.flatten(pages))), 3)

    def test_report_without_releases(self):
        self.assertEqual(downloads.report([]), "No hay versiones publicadas.")

    def test_json_output_for_the_dashboard(self):
        data = json.loads(downloads.as_json(downloads.summary(RELEASES)))

        self.assertEqual(data["total"], 10)
        self.assertEqual(data["latest"], {"version": "0.9.0", "published": "2026-11-29", "downloads": 7})
        self.assertEqual(len(data["releases"]), 3)


if __name__ == "__main__":
    unittest.main()
