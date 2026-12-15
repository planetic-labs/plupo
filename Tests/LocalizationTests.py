"""Check the catalogs shipped by the app and its Share extension."""
import json
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]


class LocalizationTests(unittest.TestCase):
    def catalog(self, target, table="Localizable"):
        data = json.loads((ROOT / target / f"{table}.xcstrings").read_text())
        self.assertEqual(data["sourceLanguage"], "en")
        return data["strings"]

    def test_share_extension_has_its_own_display_name_and_progress(self):
        names = self.catalog("PlupoShare", "InfoPlist")
        self.assertEqual(names["CFBundleDisplayName"]["localizations"]["en"]["stringUnit"]["value"],
                         "Add to Plupo")
        self.assertIn("Adding files to Plupo…", self.catalog("PlupoShare"))

    def test_english_shelf_counts(self):
        strings = self.catalog("Plupo")
        for noun in ("item", "file", "character"):
            with self.subTest(noun=noun):
                forms = strings[f"%lld {noun}s"]["localizations"]["en"]["variations"]["plural"]
                self.assertEqual(forms["one"]["stringUnit"]["value"], f"%lld {noun}")
                self.assertEqual(forms["other"]["stringUnit"]["value"], f"%lld {noun}s")
