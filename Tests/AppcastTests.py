import importlib.util
from pathlib import Path
import unittest


script = Path(__file__).resolve().parents[1] / "scripts/publish-appcast.py"
spec = importlib.util.spec_from_file_location("publish_appcast", script)
appcast = importlib.util.module_from_spec(spec)
spec.loader.exec_module(appcast)


def release(tag, *, draft=False, preview=False, has_update=True):
    return {
        "tag_name": tag,
        "draft": draft,
        "prerelease": preview,
        "assets": [{"name": "appcast.xml"}, {"name": "Plupo-update.zip", "size": 42}] if has_update else [],
    }


class AppcastTests(unittest.TestCase):
    def test_selects_latest_complete_update_in_each_channel(self):
        releases = [
            release("v0.1.10"), release("v0.1.9"), release("v0.1.11", has_update=False),
            release("v0.2.0", draft=True),
            release("v0.1.11-beta.9", preview=True), release("v0.1.11-beta.10", preview=True),
            release("v0.1.11-alpha.20", preview=True), release("v0.1.11-rc.1"),
        ]
        chosen = appcast.selected_releases(releases)
        self.assertEqual(chosen["stable"]["tag_name"], "v0.1.10")
        self.assertEqual(chosen["preview"]["tag_name"], "v0.1.11-beta.10")

    def test_preview_keeps_the_signed_download_and_is_explicitly_tagged(self):
        tag = "v0.1.15-alpha.1"
        url = f"https://github.com/planetic-labs/plupo/releases/download/{tag}/Plupo-update.zip"
        data = f"""<rss xmlns:sparkle="{appcast.SPARKLE}"><channel><item>
            <sparkle:version>11501</sparkle:version>
            <sparkle:shortVersionString>{tag[1:]}</sparkle:shortVersionString>
            <enclosure url="{url}" length="42" sparkle:edSignature="original-signature"/>
        </item></channel></rss>"""
        item = appcast.release_item("planetic-labs/plupo", release(tag, preview=True), "preview", data)
        self.assertEqual(item.findtext(appcast.sparkle("channel")), "preview")
        self.assertEqual(item.find("enclosure").get(appcast.sparkle("edSignature")), "original-signature")
        with self.assertRaises(ValueError):
            appcast.release_item("planetic-labs/plupo", release(tag, preview=True), "preview",
                                 data.replace('length="42"', 'length="43"'))
