#!/usr/bin/env python3
"""Exercise release publication against disposable local Git remotes; no network or real releases."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

SCRIPT = Path(__file__).resolve().parents[1] / 'scripts' / 'release.sh'

class ReleaseScriptTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix='plupo-release-test-')
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.repo = self.root / 'repo'
        self.remote = self.root / 'origin.git'
        self.repo.mkdir()
        self.git('init', '--bare', str(self.remote))
        self.git('init', '-b', 'main')
        self.git('config', 'user.name', 'Release Tests')
        self.git('config', 'user.email', 'tests@example.invalid')
        self.git('config', 'commit.gpgsign', 'false')
        self.git('config', 'tag.gpgsign', 'false')
        self.git('remote', 'add', 'origin', str(self.remote))
        (self.repo / 'scripts').mkdir()
        shutil.copyfile(SCRIPT, self.repo / 'scripts/release.sh')
        for helper in ('changelog.py', 'prepare-release.py'):
            shutil.copyfile(SCRIPT.with_name(helper), self.repo / 'scripts' / helper)
        self.changelog = self.repo / 'CHANGELOG.md'
        self.notes = '## Unreleased\n\n- Add batch dragging\n- Add clipboard import\n\n## 0.1.9\n\n- Older note\n'
        self.changelog.write_text('# Changelog\n\n' + self.notes)
        (self.repo / 'Tests').mkdir()
        (self.repo / 'Tests/run.sh').write_text('echo tests >> "$CHECK_LOG"\nexit "${FAIL_TESTS:-0}"\n')
        (self.repo / 'Plupo.xcodeproj').mkdir()
        self.project = self.repo / 'Plupo.xcodeproj/project.pbxproj'
        self.project.write_text('MARKETING_VERSION = 0.1.9;\nMARKETING_VERSION = 0.1.9;\n')
        self.git('add', '.')
        self.git('commit', '-m', 'Initial source')
        self.git('push', 'origin', 'main')
        self.initial = self.git('rev-parse', 'HEAD').stdout.strip()
        self.bin = self.root / 'bin'
        self.bin.mkdir()
        for name, body in {
            'xcodebuild': 'echo build >> "$CHECK_LOG"\nexit "${FAIL_BUILD:-0}"\n',
            'xcrun': 'exit 0\n',
        }.items():
            p = self.bin / name
            p.write_text('#!/bin/sh\n' + body)
            p.chmod(0o755)
        self.log = self.root / 'checks.log'
        self.env = dict(os.environ, PATH=str(self.bin) + os.pathsep + os.environ['PATH'], CHECK_LOG=str(self.log))

    def git(self, *args, cwd=None):
        return subprocess.run(['git', *args], cwd=cwd or self.repo, text=True, capture_output=True, check=True)

    def run_release(self, *args, success=True, **env):
        result = subprocess.run(['bash', 'scripts/release.sh', *args], cwd=self.repo,
                                env=dict(self.env, **env), text=True, capture_output=True)
        self.assertEqual(result.returncode == 0, success, result.stdout + result.stderr)
        return result

    def remote_tags(self):
        return self.git('--git-dir=' + str(self.remote), 'tag', '--list').stdout.splitlines()

    def assert_untouched(self):
        self.assertEqual(self.git('rev-parse', 'HEAD').stdout.strip(), self.initial)
        self.assertEqual(self.project.read_text().count('MARKETING_VERSION = 0.1.9;'), 2)
        self.assertEqual(self.remote_tags(), [])

    def test_success_updates_both_versions_and_publishes_matching_commit(self):
        self.run_release('0.1.10')
        self.assertEqual(self.project.read_text().count('MARKETING_VERSION = 0.1.10;'), 2)
        self.assertEqual(self.remote_tags(), ['v0.1.10'])
        remote_head = self.git('--git-dir=' + str(self.remote), 'rev-parse', 'refs/heads/main').stdout
        tag_head = self.git('--git-dir=' + str(self.remote), 'rev-parse', 'v0.1.10^{}').stdout
        self.assertEqual(remote_head, tag_head)
        self.assertEqual(self.log.read_text().splitlines(), ['tests', 'build'])
        expected = '# Changelog\n\n' + self.notes.replace('## Unreleased', '## Unreleased\n\n## 0.1.10')
        self.assertEqual(self.changelog.read_text(), expected)
        self.assertEqual(self.git('show', 'v0.1.10:CHANGELOG.md').stdout, expected)

    def test_prepared_files_roll_back_if_second_replace_fails(self):
        before = (self.project.read_bytes(), self.changelog.read_bytes())
        program = """
import os
from pathlib import Path
import runpy
import sys
from unittest.mock import patch

sys.path.insert(0, 'scripts')
apply = runpy.run_path('scripts/prepare-release.py')['apply']
replace = os.replace

def fail_on_changelog(source, destination):
    if Path(destination) == Path('CHANGELOG.md'):
        Path('unrelated.txt').write_text('keep')
        raise OSError('simulated replacement failure')
    return replace(source, destination)

with patch('os.replace', side_effect=fail_on_changelog):
    try:
        apply('0.1.10')
    except OSError as error:
        assert 'simulated replacement failure' in str(error)
    else:
        raise AssertionError('The second replace was expected to fail')
"""
        result = subprocess.run(['python3', '-B', '-c', program], cwd=self.repo, text=True, capture_output=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual((self.project.read_bytes(), self.changelog.read_bytes()), before)
        self.assertEqual((self.repo / 'unrelated.txt').read_text(), 'keep')

    def test_dry_run_has_no_mutations_or_verification_commands(self):
        self.run_release('--dry-run', '0.1.10')
        self.assert_untouched()
        self.assertFalse(self.log.exists())

    def test_dry_run_increments_newest_remote_tag(self):
        self.git('tag', 'v0.1.10')
        self.git('push', 'origin', 'refs/tags/v0.1.10')
        self.git('tag', '-d', 'v0.1.10')
        result = self.run_release('--dry-run')
        self.assertIn('publish v0.1.11', result.stdout)
        self.assertFalse(self.log.exists())

    def test_explicit_version_can_precede_dry_run_flag(self):
        result = self.run_release('0.1.10', '--dry-run')
        self.assertIn('publish v0.1.10', result.stdout)
        self.assert_untouched()

    def test_dry_run_previews_unreleased_notes(self):
        self.git('tag', 'v0.1.9')
        self.git('push', 'origin', 'refs/tags/v0.1.9')
        self.git('commit', '--allow-empty', '-m', 'Internal implementation subject')
        self.git('commit', '--allow-empty', '-m', 'Release v0.1.9')
        result = self.run_release('--dry-run', '0.1.10')
        self.assertIn('Release notes preview (v0.1.10)', result.stdout)
        self.assertLess(result.stdout.index('- Add batch dragging'), result.stdout.index('- Add clipboard import'))
        self.assertNotIn('- Release v0.1.9', result.stdout)
        self.assertNotIn('- Release v0.1.10', result.stdout)
        self.assertNotIn('Initial source', result.stdout)
        self.assertNotIn('Internal implementation subject', result.stdout)
        self.assertNotIn('Older note', result.stdout)
        self.assertEqual(self.remote_tags(), ['v0.1.9'])
        self.assertFalse(self.log.exists())

    def test_preview_keeps_notes_for_final_and_orders_revisions(self):
        self.run_release('0.2.0-beta.1')
        self.assertIn('v0.2.0-beta.1', self.remote_tags())
        self.assertEqual(self.changelog.read_text(), '# Changelog\n\n' + self.notes)
        self.run_release('--dry-run', '0.2.0-beta.1', success=False)
        self.run_release('--dry-run', '0.2.0-beta.2')
        self.run_release('--dry-run', '0.2.0')

    def test_invalid_and_older_versions_are_rejected(self):
        for value in ['v0.1.10', '0.1', '0.01.10', '0.1.10-beta', '0.1.8']:
            with self.subTest(value=value):
                self.run_release(value, success=False)
                self.assert_untouched()

    def test_dirty_and_untracked_files_are_rejected(self):
        (self.repo / 'unfinished.txt').write_text('work in progress')
        result = self.run_release('--dry-run', '0.1.10')
        self.assertIn('uses the working copy of CHANGELOG.md', result.stdout)
        self.run_release('0.1.10', success=False)
        self.assert_untouched()
        self.assertFalse(self.log.exists())

    def test_dry_run_reads_uncommitted_changelog_without_updating_it(self):
        edited = self.changelog.read_text().replace('Add batch dragging', 'Edited release note')
        self.changelog.write_text(edited)
        result = self.run_release('--dry-run')
        self.assertIn('- Edited release note', result.stdout)
        self.assertNotIn('- Add batch dragging', result.stdout)
        self.assertEqual(self.changelog.read_text(), edited)
        self.assert_untouched()
        self.assertFalse(self.log.exists())

    def test_duplicate_unreleased_heading_stops_before_checks(self):
        self.changelog.write_text(self.changelog.read_text() + '\n## Unreleased\n')
        self.git('commit', '-am', 'Duplicate heading')
        original = self.changelog.read_bytes()
        result = self.run_release('0.1.10', success=False)
        self.assertIn("Expected exactly one '## Unreleased'", result.stderr)
        self.assertEqual(self.changelog.read_bytes(), original)
        self.assertEqual(self.remote_tags(), [])
        self.assertFalse(self.log.exists())

    def test_existing_version_heading_stops_before_checks(self):
        self.changelog.write_text(self.changelog.read_text() + '\n## 0.1.10\n')
        self.git('commit', '-am', 'Version already recorded')
        result = self.run_release('0.1.10', success=False)
        self.assertIn('already has a section for 0.1.10', result.stderr)
        self.assertEqual(self.remote_tags(), [])
        self.assertFalse(self.log.exists())

    def test_existing_remote_tag_is_rejected_even_when_not_local(self):
        self.git('tag', 'v0.1.10')
        self.git('push', 'origin', 'refs/tags/v0.1.10')
        self.git('tag', '-d', 'v0.1.10')
        self.run_release('0.1.10', success=False)
        self.assertEqual(self.git('rev-parse', 'HEAD').stdout.strip(), self.initial)
        self.assertFalse(self.log.exists())

    def test_lower_version_than_existing_tag_is_rejected(self):
        self.git('tag', 'v0.2.0')
        self.run_release('0.1.10', success=False)
        self.assert_untouched()

    def test_local_main_behind_remote_is_rejected(self):
        self.git('commit', '--allow-empty', '-m', 'New source')
        self.git('push', 'origin', 'main')
        self.git('reset', '--hard', self.initial)
        self.run_release('0.1.10', success=False)
        self.assert_untouched()

    def test_wrong_branch_is_rejected(self):
        self.git('switch', '-c', 'feature')
        self.run_release('0.1.10', success=False)
        self.assert_untouched()

    def test_test_failure_does_not_change_version_or_publish(self):
        self.run_release('0.1.10', success=False, FAIL_TESTS='1')
        self.assert_untouched()
        self.assertEqual(self.log.read_text().splitlines(), ['tests'])

    def test_build_failure_does_not_change_version_or_publish(self):
        self.run_release('0.1.10', success=False, FAIL_BUILD='1')
        self.assert_untouched()
        self.assertEqual(self.log.read_text().splitlines(), ['tests', 'build'])
        self.assertEqual(self.changelog.read_text(), '# Changelog\n\n' + self.notes)

    def test_rejected_branch_push_cannot_publish_tag(self):
        hook = self.remote / 'hooks/update'
        hook.write_text('#!/bin/sh\n[ "$1" != refs/heads/main ]\n')
        hook.chmod(0o755)
        result = self.run_release('0.1.10', success=False)
        self.assertEqual(self.remote_tags(), [])
        self.assertEqual(self.git('--git-dir=' + str(self.remote), 'rev-parse', 'refs/heads/main').stdout.strip(), self.initial)
        self.assertEqual(self.git('tag', '--list').stdout.strip(), 'v0.1.10')
        self.assertIn('local release commit and tag were kept', result.stderr)
        self.assertEqual(self.log.read_text().splitlines(), ['tests', 'build'])

if __name__ == '__main__':
    unittest.main(verbosity=2)
