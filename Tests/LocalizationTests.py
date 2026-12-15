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
        progress = self.catalog("PlupoShare")["share.progress"]
        self.assertEqual(progress["localizations"]["en"]["stringUnit"]["value"], "Adding files to Plupo…")

    def test_semantic_keys_have_english_values(self):
        for target in ("Plupo", "PlupoShare"):
            for key, entry in self.catalog(target).items():
                with self.subTest(target=target, key=key):
                    self.assertRegex(key, r"^[a-z][a-zA-Z0-9]*(?:\.[a-z][a-zA-Z0-9]*)+$")
                    english = entry["localizations"]["en"]
                    if "variations" not in english:
                        self.assertTrue(english["stringUnit"]["value"])
                        self.assertNotEqual(english["stringUnit"]["value"], key)

    def test_partial_import_has_both_arguments(self):
        entry = self.catalog("Plupo")["import.files.partialSuccess"]
        value = entry["localizations"]["en"]["stringUnit"]["value"]
        self.assertIn("%1$lld", value)
        self.assertIn("%2$lld", value)

    def test_english_shelf_counts(self):
        strings = self.catalog("Plupo")
        for noun, key in (("item", "shelf.itemCount"), ("file", "shelf.stack.fileCount"),
                          ("character", "shelf.text.characterCount")):
            with self.subTest(noun=noun):
                forms = strings[key]["localizations"]["en"]["variations"]["plural"]
                self.assertEqual(forms["one"]["stringUnit"]["value"], f"%lld {noun}")
                self.assertEqual(forms["other"]["stringUnit"]["value"], f"%lld {noun}s")
