import copy
import importlib.util
from pathlib import Path
import unittest

spec = importlib.util.spec_from_file_location('retry_runner', Path(__file__).resolve().parents[1] / 'scripts/retry-runner-failure.py')
retry_runner = importlib.util.module_from_spec(spec)
spec.loader.exec_module(retry_runner)

class RetryTests(unittest.TestCase):
    def setUp(self):
        self.run = dict(head_repository={'full_name': 'planetic-labs/plupo'}, event='push', head_branch='v0.1.3',
                        path='.github/workflows/build.yml', status='completed', conclusion='failure', run_attempt=1)
        self.jobs = [dict(id=12, name='Build Universal DMG', conclusion='cancelled', steps=[]),
                     dict(id=13, name='Publish GitHub Release', conclusion='skipped', steps=[])]
        self.annotations = [dict(annotation_level='failure', message=retry_runner.RUNNER_FAILURE)]
        self.posts = []
        self.run_reads = 0
        self.changed = False

    def get(self, path):
        if '/annotations?' in path:
            return self.annotations
        if '/jobs?' in path:
            return {'jobs': self.jobs}
        self.run_reads += 1
        run = copy.deepcopy(self.run)
        if self.changed and self.run_reads > 1:
            run.update(status='queued', run_attempt=2)
        return run

    def check(self, dry=False):
        return retry_runner.retry('planetic-labs/plupo', 42, dry, self.get, self.posts.append)

    def test_capacity_failure_retries_same_run(self):
        self.assertIn('Requested attempt 2/4', self.check())
        self.assertEqual(self.posts, ['repos/planetic-labs/plupo/actions/runs/42/rerun-failed-jobs'])

    def test_dry_run_never_restarts(self):
        self.assertIn('eligible', self.check(True))
        self.assertEqual(self.posts, [])

    def test_third_retry_is_allowed_but_fourth_is_not(self):
        self.run['run_attempt'] = 3
        self.assertIn('Requested attempt 4/4', self.check())
        self.posts.clear()
        self.run['run_attempt'] = 4
        self.assertIn('limit', self.check())
        self.assertEqual(self.posts, [])

    def test_compilation_failure_is_not_retried(self):
        self.jobs[0].update(conclusion='failure', steps=[{'name': 'Build and package', 'conclusion': 'failure'}])
        self.assertIn('Skipped', self.check())
        self.assertEqual(self.posts, [])

    def test_manual_cancellation_without_annotation_is_not_retried(self):
        self.annotations = []
        self.run['conclusion'] = 'cancelled'
        self.assertIn('Skipped', self.check())
        self.assertEqual(self.posts, [])

    def test_notice_alone_is_insufficient(self):
        self.annotations[0]['annotation_level'] = 'notice'
        self.assertIn('Skipped', self.check())
        self.assertEqual(self.posts, [])

    def test_publication_failure_is_not_retried(self):
        self.jobs[1]['conclusion'] = 'failure'
        self.assertIn('Skipped', self.check())
        self.assertEqual(self.posts, [])

    def test_ineligible_runs_are_not_retried(self):
        for update in [dict(status='queued'), dict(conclusion='success'), dict(event='workflow_dispatch'),
                       dict(event='pull_request'), dict(head_branch='main'), dict(path='.github/workflows/pages.yml'),
                       dict(head_repository={'full_name': 'someone/fork'})]:
            with self.subTest(update=update):
                original = copy.deepcopy(self.run)
                self.run.update(update)
                self.assertIn('Skipped', self.check())
                self.assertEqual(self.posts, [])
                self.run = original

    def test_concurrent_manual_restart_is_not_duplicated(self):
        self.changed = True
        self.assertIn('changed', self.check())
        self.assertEqual(self.posts, [])


class PagesRetryTests(unittest.TestCase):
    def setUp(self):
        self.repo = 'planetic-labs/plupo'
        self.run = dict(head_repository={'full_name': self.repo}, event='workflow_run', head_branch='main',
                        path='.github/workflows/pages.yml', status='completed', conclusion='failure', run_attempt=1)
        self.job = dict(id=14, name='Publish GitHub Pages', conclusion='failure', steps=[
            dict(name='Upload website', conclusion='success'), dict(name='Deploy website', conclusion='failure')])
        self.message = 'Error: No artifacts named "github-pages" were found for this workflow run.'
        self.posts = []
        self.waits = []

    def get(self, path):
        if '/annotations?' in path:
            return [dict(annotation_level='failure', message=self.message)]
        if '/jobs?' in path:
            return {'jobs': [self.job]}
        return self.run.copy()

    def check(self, attempt=1, dry=False, wait=None):
        return retry_runner.retry_pages(self.repo, 42, attempt, dry, self.get, self.posts.append,
                                        wait or self.waits.append)

    def test_only_pages_with_bounded_delays(self):
        for attempt in (1, 2, 3):
            self.run['run_attempt'] = attempt
            self.check(attempt)
        self.assertEqual(self.waits, [30, 60])
        self.assertEqual(self.posts, ['repos/planetic-labs/plupo/actions/runs/42/rerun-failed-jobs'] * 2)

    def test_only_current_attempt_artifact_is_retried(self):
        self.message = self.message.replace("github-pages", "github-pages-attempt-2")
        self.check()
        self.assertEqual(self.posts, [])
        self.run["run_attempt"] = 2
        self.check(attempt=2)
        self.assertEqual(len(self.posts), 1)

    def test_other_runs_are_ignored(self):
        for change in (dict(path='.github/workflows/build.yml'), dict(head_branch='other'),
                       dict(head_repository=None), dict(conclusion='cancelled'), dict(status='queued'),
                       dict(event='pull_request'), dict(run_attempt=2), dict(conclusion='success')):
            original = self.run
            self.run = dict(original, **change)
            self.check()
            self.run = original
        self.assertEqual(self.posts, [])

    def test_wrong_failure_is_ignored(self):
        self.check(dry=True)
        self.job['steps'][0]['conclusion'] = 'failure'
        self.check()
        self.job['steps'][0]['conclusion'] = 'success'
        self.message = 'Permission denied'
        self.check()
        self.assertEqual(self.waits, [])
        self.assertEqual(self.posts, [])

    def test_manual_restart_during_delay(self):
        self.check(wait=lambda _: self.run.update(run_attempt=2))
        self.assertEqual(self.posts, [])


if __name__ == '__main__':
    unittest.main(verbosity=2)
