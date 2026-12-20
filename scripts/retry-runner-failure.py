#!/usr/bin/env python3
"""Retry confirmed runner or Pages infrastructure failures in their original workflows."""
import argparse
import json
import os
from pathlib import Path
import re
import subprocess
import time

MAX_ATTEMPTS = 4  # Initial attempt plus at most three retries.
RUNNER_FAILURE = 'The job was not acquired by Runner of type hosted even after multiple attempts'


def api(path):
    return json.loads(subprocess.check_output(['gh', 'api', path], text=True))


def post(path):
    subprocess.run(['gh', 'api', '--method', 'POST', path], check=True)


def pages(get, path, key=None):
    result = []
    page = 1
    while True:
        data = get(f'{path}?per_page=100&page={page}')
        items = data[key] if key else data
        result.extend(items)
        if len(items) < 100:
            return result
        page += 1


def ineligible(run, repo):
    if run.get('head_repository', {}).get('full_name') != repo:
        return 'Run belongs to another repository.'
    if run.get('event') != 'push' or not re.fullmatch(r'v\d+\.\d+\.\d+(-beta\.[1-9][0-9]{0,2})?', run.get('head_branch', '')):
        return 'Only version-tag pushes are eligible.'
    if run.get('path', '').split('@')[0] != '.github/workflows/build.yml':
        return 'Not the release workflow.'
    if run.get('status') != 'completed' or run.get('conclusion') not in ('failure', 'cancelled'):
        return 'Run is successful, still active, or not a retryable failure.'
    attempt = run.get('run_attempt', 0)
    if not isinstance(attempt, int) or attempt < 1 or attempt >= MAX_ATTEMPTS:
        return 'Retry limit reached (four attempts total), or attempt is unknown.'
    return None


def retry(repo, run_id, dry_run=False, get=api, send=post):
    base = f'repos/{repo}/actions/runs/{run_id}'
    run = get(base)
    reason = ineligible(run, repo)
    if reason:
        return 'Skipped: ' + reason
    attempt = run['run_attempt']
    jobs = pages(get, f'{base}/attempts/{attempt}/jobs', 'jobs')
    build_jobs = [job for job in jobs if job.get('name') == 'Build Universal DMG']
    if len(build_jobs) != 1:
        return 'Skipped: expected build job was not found.'
    build = build_jobs[0]
    if build.get('conclusion') not in ('failure', 'cancelled') or build.get('steps') != []:
        return 'Skipped: build already started, or did not fail waiting for a runner.'
    if any(job.get('conclusion') != 'skipped' for job in jobs if job['id'] != build['id']):
        return 'Skipped: another job ran; do not retry compilation, packaging, or publication failures.'
    # GitHub Actions job IDs are also their check-run IDs. Read the exact failure annotation.
    annotations = pages(get, f'repos/{repo}/check-runs/{build["id"]}/annotations')
    if not any(item.get('annotation_level') == 'failure' and item.get('message', '').strip() == RUNNER_FAILURE for item in annotations):
        return 'Skipped: no confirmed hosted-runner acquisition failure.'
    if dry_run:
        return f'Dry run: attempt {attempt} is eligible for retry {attempt + 1}/{MAX_ATTEMPTS}. Nothing restarted.'
    # A human may have restarted it since this job began. Never submit a duplicate retry.
    latest = get(base)
    if ineligible(latest, repo) or latest.get('run_attempt') != attempt:
        return 'Skipped: the run changed during inspection.'
    send(f'{base}/rerun-failed-jobs')
    return f'Requested attempt {attempt + 1}/{MAX_ATTEMPTS} for release {run["head_branch"]}, run {run_id}.'


def retry_pages(repo, run_id, attempt, dry_run=False, get=api, send=post, wait=time.sleep):
    base = f'repos/{repo}/actions/runs/{run_id}'

    def eligible(run):
        return (run.get('path', '').split('@')[0] == '.github/workflows/pages.yml'
                and (run.get('head_repository') or {}).get('full_name') == repo
                and run.get('head_branch') == 'main'
                and run.get('event') in ('workflow_run', 'push', 'workflow_dispatch')
                and run.get('status') == 'completed' and run.get('conclusion') == 'failure'
                and run.get('run_attempt') == attempt and attempt in (1, 2))

    if not eligible(get(base)):
        return 'Skipped: not an eligible Pages attempt.'
    jobs = pages(get, f'{base}/attempts/{attempt}/jobs', 'jobs')
    if len(jobs) != 1 or jobs[0].get('name') != 'Publish GitHub Pages' or jobs[0].get('conclusion') != 'failure':
        return 'Skipped: unexpected Pages jobs.'
    steps = jobs[0].get('steps', [])
    if (not any(s.get('name') == 'Upload website' and s.get('conclusion') == 'success' for s in steps)
            or [s.get('name') for s in steps if s.get('conclusion') == 'failure'] != ['Deploy website']):
        return 'Skipped: expected successful upload followed by failed deployment.'
    annotations = pages(get, f'repos/{repo}/check-runs/{jobs[0]["id"]}/annotations')
    missing_artifacts = tuple(f'No artifacts named "{name}" were found for this workflow run.'
                              for name in ('github-pages', f'github-pages-attempt-{attempt}'))
    if not any(a.get('annotation_level') == 'failure'
               and any(message in a.get('message', '') for message in missing_artifacts)
               for a in annotations):
        return 'Skipped: no missing Pages artifact error.'
    if dry_run:
        return f'Dry run: Pages attempt {attempt} is eligible. Nothing restarted.'
    wait(30 * attempt)
    if not eligible(get(base)):
        return 'Skipped: Pages run changed while waiting.'
    send(f'{base}/rerun-failed-jobs')
    return f'Requested Pages attempt {attempt + 1}/3 for run {run_id}.'


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('run_id', type=int)
    parser.add_argument('--dry-run', action='store_true')
    parser.add_argument('--pages-attempt', type=int)
    args = parser.parse_args()
    repo = os.environ['GITHUB_REPOSITORY']
    if not re.fullmatch(r'[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+', repo) or args.run_id <= 0:
        parser.error('Invalid repository or run ID')
    if args.pages_attempt is not None:
        result = retry_pages(repo, args.run_id, args.pages_attempt, args.dry_run)
    else:
        result = retry(repo, args.run_id, args.dry_run)
    print(result)
    if os.environ.get('GITHUB_STEP_SUMMARY'):
        with Path(os.environ['GITHUB_STEP_SUMMARY']).open('a') as summary:
            summary.write(result + '\n')


if __name__ == '__main__':
    main()
