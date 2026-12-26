#!/usr/bin/env python3
"""tool/ci_retry_macos_runner.py 的单元测试。"""

from __future__ import annotations

import unittest
from datetime import datetime, timedelta, timezone
from typing import Any
from unittest.mock import Mock

import ci_retry_macos_runner as retry_tool


def _make_run(**overrides: Any) -> dict[str, Any]:
    now = datetime(2026, 12, 22, 12, 0, 0, tzinfo=timezone.utc)
    base: dict[str, Any] = {
        'id': 1001,
        'name': 'Build Clients',
        'event': 'pull_request',
        'status': 'completed',
        'conclusion': 'failure',
        'run_attempt': 1,
        'head_sha': 'aaaa1111bbbb2222',
        'head_branch': 'feat/test',
        'updated_at': (now - timedelta(minutes=10)).isoformat().replace('+00:00', 'Z'),
    }
    base.update(overrides)
    return base


def _make_job(**overrides: Any) -> dict[str, Any]:
    base: dict[str, Any] = {
        'id': 5001,
        'name': 'macos',
        'conclusion': 'failure',
        'labels': ['macos-26'],
        'runner_name': None,
        'steps': [],
    }
    base.update(overrides)
    return base


class RetryMacosRunnerTests(unittest.TestCase):
    def setUp(self) -> None:
        self.now = datetime(2026, 12, 22, 12, 0, 0, tzinfo=timezone.utc)

    def test_testflight_only_retries_before_all_steps(self) -> None:
        run = _make_run(name='TestFlight 0.2.4+18601', event='workflow_dispatch',
                        path='.github/workflows/ios-testflight.yml', head_branch='v0.2.4')
        queue = {5001: [{'message': 'The job was not acquired by Runner of type hosted'}]}
        for job, annotations, expected in [
            (_make_job(conclusion='cancelled'), queue, True),
            (_make_job(), {}, False),
            (_make_job(runner_name='runner'), queue, False),
            (_make_job(steps=[{'name': 'Upload', 'conclusion': 'cancelled'}]), queue, False),
            (_make_job(), {5001: [{'message': 'lost communication with the server'}]}, False),
        ]:
            with self.subTest(job=job):
                result, _ = retry_tool.evaluate_run_for_retry(
                    run, [job], annotations, now=self.now, max_attempts=10, max_age_hours=24)
                self.assertEqual(result, expected)

    def test_new_upload_or_changed_tag_blocks_old_upload_retry(self) -> None:
        run = _make_run(name='TestFlight 0.2.4+18601', event='workflow_dispatch',
                        path='.github/workflows/ios-testflight.yml', head_branch='v0.2.4')
        for latest, sha, expected in [(1001, 'old', 0), (1002, run['head_sha'], 0),
                                      (1001, run['head_sha'], 1)]:
            client = Mock()
            client.get_ref_sha.return_value = sha
            client.list_recent_runs.return_value = [{'id': latest}]
            client.list_run_jobs.return_value = [_make_job()]
            client.list_job_annotations.return_value = [{'message': 'maximum queue time'}]
            count = retry_tool.process_runs(client, [run], now=self.now, max_attempts=10,
                                            max_age_hours=24, dry_run=False)
            self.assertEqual(count, expected)
            self.assertEqual(client.rerun_failed_jobs.call_count, expected)

    def test_retries_when_macos_runner_not_acquired(self) -> None:
        run = _make_run()
        jobs = [
            _make_job(id=5000, name='validate', conclusion='success', labels=['ubuntu-latest'], runner_name='GitHub Actions 1'),
            _make_job(id=5001, name='macos', conclusion='failure', labels=['macos-26'], runner_name=None, steps=[]),
            _make_job(id=5002, name='release', conclusion='skipped', labels=['ubuntu-latest']),
        ]
        annotations = {
            5001: [{'message': 'The job was not acquired by Runner of type hosted even after multiple attempts: Internal Server Error'}]
        }
        ok, _ = retry_tool.evaluate_run_for_retry(
            run, jobs, annotations, now=self.now, max_attempts=10, max_age_hours=24
        )
        self.assertTrue(ok)

    def test_retries_cancelled_queue_timeout_with_system_annotation(self) -> None:
        run = _make_run(name='Build iOS', conclusion='cancelled')
        jobs = [
            _make_job(id=5001, name='build', conclusion='cancelled', labels=['macos-26'], runner_name=None, steps=[]),
        ]
        annotations = {
            5001: [{'message': 'The job has been cancelled because it exceeded the maximum queue time.'}]
        }
        ok, _ = retry_tool.evaluate_run_for_retry(
            run, jobs, annotations, now=self.now, max_attempts=10, max_age_hours=24
        )
        self.assertTrue(ok)

    def test_does_not_retry_manual_cancellation(self) -> None:
        run = _make_run(name='Build iOS', conclusion='cancelled')
        jobs = [
            _make_job(id=5001, name='build', conclusion='cancelled', labels=['macos-26'], runner_name=None, steps=[]),
        ]
        ok, reason = retry_tool.evaluate_run_for_retry(
            run, jobs, {5001: []}, now=self.now, max_attempts=10, max_age_hours=24
        )
        self.assertFalse(ok)
        self.assertIn('未命中 runner 分配失败特征', reason)

    def test_does_not_retry_code_or_build_step_failure(self) -> None:
        run = _make_run()
        jobs = [
            _make_job(
                id=5001,
                name='macos',
                conclusion='failure',
                labels=['macos-26'],
                runner_name='GitHub Actions 42',
                steps=[
                    {'name': 'Checkout', 'conclusion': 'success'},
                    {'name': 'flutter build macos', 'conclusion': 'failure'},
                ],
            ),
        ]
        ok, reason = retry_tool.evaluate_run_for_retry(
            run, jobs, {5001: []}, now=self.now, max_attempts=10, max_age_hours=24
        )
        self.assertFalse(ok)
        self.assertIn('flutter build macos', reason)

    def test_does_not_retry_execution_timeout(self) -> None:
        run = _make_run(conclusion='cancelled')
        jobs = [
            _make_job(
                id=5001,
                name='macos',
                conclusion='cancelled',
                labels=['macos-26'],
                runner_name='GitHub Actions 42',
                steps=[
                    {'name': 'Checkout', 'conclusion': 'success'},
                    {'name': 'flutter build macos', 'conclusion': 'cancelled'},
                ],
            ),
        ]
        annotations = {
            5001: [{'message': 'The job running on runner GitHub Actions 42 has exceeded the maximum execution time of 60 minutes.'}]
        }
        ok, _ = retry_tool.evaluate_run_for_retry(
            run, jobs, annotations, now=self.now, max_attempts=10, max_age_hours=24
        )
        self.assertFalse(ok)

    def test_does_not_retry_when_non_macos_job_also_failed(self) -> None:
        run = _make_run()
        jobs = [
            _make_job(id=5000, name='linux', conclusion='failure', labels=['ubuntu-24.04'], runner_name='GitHub Actions 3'),
            _make_job(id=5001, name='macos', conclusion='failure', labels=['macos-26'], runner_name=None, steps=[]),
        ]
        ok, reason = retry_tool.evaluate_run_for_retry(
            run, jobs, {5001: []}, now=self.now, max_attempts=10, max_age_hours=24
        )
        self.assertFalse(ok)
        self.assertIn('非 macOS', reason)

    def test_respects_max_attempts_and_age_window(self) -> None:
        jobs = [_make_job(id=5001, conclusion='failure', runner_name=None, steps=[])]

        over_attempts = _make_run(run_attempt=10)
        ok_attempts, _ = retry_tool.evaluate_run_for_retry(
            over_attempts, jobs, {5001: []}, now=self.now, max_attempts=10, max_age_hours=24
        )
        self.assertFalse(ok_attempts)

        stale_run = _make_run(
            updated_at=(self.now - timedelta(hours=25)).isoformat().replace('+00:00', 'Z')
        )
        ok_stale, _ = retry_tool.evaluate_run_for_retry(
            stale_run, jobs, {5001: []}, now=self.now, max_attempts=10, max_age_hours=24
        )
        self.assertFalse(ok_stale)

    def test_skips_stale_pr_and_stale_branch_push(self) -> None:
        pr_run = _make_run(event='pull_request', head_sha='old_sha')
        ok_pr, _ = retry_tool.is_run_still_current(
            pr_run,
            open_pr_shas={'new_sha'},
            get_ref_sha=lambda _: None,
        )
        self.assertFalse(ok_pr)

        push_run = _make_run(event='push', head_branch='main', head_sha='old_main')
        ok_push, _ = retry_tool.is_run_still_current(
            push_run,
            open_pr_shas=None,
            get_ref_sha=lambda _: 'new_main',
        )
        self.assertFalse(ok_push)

    def test_rerun_does_not_extend_the_age_window(self) -> None:
        run = _make_run(
            run_attempt=2,
            created_at=(self.now - timedelta(hours=25)).isoformat(),
            updated_at=self.now.isoformat(),
        )
        ok, _ = retry_tool.evaluate_run_for_retry(
            run, [_make_job()], {}, now=self.now, max_attempts=10, max_age_hours=24
        )
        self.assertFalse(ok)

    def test_push_requires_a_matching_branch_or_release_tag(self) -> None:
        for name, target in [('main', 'refs/heads/main'), ('v0.2.3', 'refs/tags/v0.2.3')]:
            for current in ['original', 'changed', None]:
                with self.subTest(name=name, current=current):
                    run = _make_run(event='push', head_branch=name, head_sha='original')
                    ok, _ = retry_tool.is_run_still_current(
                        run,
                        open_pr_shas=None,
                        get_ref_sha=lambda ref: current if ref == target else None,
                    )
                    self.assertEqual(ok, current == 'original')

    def test_retries_when_hosted_runner_lost_communication(self) -> None:
        run = _make_run()
        jobs = [
            _make_job(
                id=5001,
                name='macos',
                conclusion='failure',
                labels=['macos-26'],
                runner_name='GitHub Actions 99',
                steps=[{'name': 'Checkout', 'conclusion': 'success'}],
            ),
        ]
        annotations = {
            5001: [{'message': 'The hosted runner: GitHub Actions 99 lost communication with the server.'}]
        }
        ok, _ = retry_tool.evaluate_run_for_retry(
            run, jobs, annotations, now=self.now, max_attempts=10, max_age_hours=24
        )
        self.assertTrue(ok)


if __name__ == '__main__':
    unittest.main()
