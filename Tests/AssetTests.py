from pathlib import Path
import unittest


class AssetTests(unittest.TestCase):
    def test_published_icons_match_the_app_source(self):
        root = Path(__file__).resolve().parents[1]
        source = root / "Plupo/Assets.xcassets/AppIcon.appiconset/plupo-1024.png"
        for path in ("docs/assets/plupo-icon.png", "website/assets/plupo-icon.png"):
            with self.subTest(path=path):
                self.assertEqual(source.read_bytes(), (root / path).read_bytes())
