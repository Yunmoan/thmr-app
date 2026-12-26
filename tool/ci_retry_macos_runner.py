#!/usr/bin/env python3
"""自动重试因 macOS 托管 runner 分配失败或失联而中断的 CI 工作流。

仅重试满足全部条件的运行记录：
1. 属于目标工作流（Build Clients / Build iOS / TestFlight）且处于最近时间窗口与最大重试次数内；
2. 对应的 PR 仍处于打开状态且为最新提交，或对应分支/标签仍指向该提交；
3. 所有失败/取消的任务均为 macOS runner 任务，且没有任何代码/构建/测试步骤失败；
4. 失败原因确认为 runner 分配超时、排队超时或托管机失联（不重试用户手动取消或构建超时）。
"""

from __future__ import annotations

import argparse
import json
import os
import re
import subprocess
import sys
from collections.abc import Callable, Iterable
from datetime import datetime, timedelta, timezone
from typing import Any
from urllib.parse import quote

TARGET_WORKFLOW_NAMES = frozenset({'Build Clients', 'Build iOS'})
TESTFLIGHT = 'ios-testflight.yml'
TARGET_WORKFLOW_FILES = ('build.yml', 'ios.yml', TESTFLIGHT)
RETRYABLE_RUN_CONCLUSIONS = frozenset({'failure', 'cancelled'})
FAILED_JOB_CONCLUSIONS = frozenset({'failure', 'cancelled', 'timed_out'})

# GitHub 托管 runner 分配失败、排队超时或宿主失联时的系统级注释关键词。
QUEUE_ERRORS = (
    'not acquired by runner',
    'failed to acquire',
    'maximum queue time',
    'waiting for a runner',
)
RUNNER_INFRA_ERROR_PATTERNS = QUEUE_ERRORS + (
    'lost communication with the server',
    'runner has received a shutdown signal',
)


def parse_iso8601(value: str) -> datetime:
    """解析 GitHub API 返回的 UTC ISO-8601 时间字符串。"""
    normalized = value.strip()
    if normalized.endswith('Z'):
        normalized = normalized[:-1] + '+00:00'
    dt = datetime.fromisoformat(normalized)
    if dt.tzinfo is None:
        return dt.replace(tzinfo=timezone.utc)
    return dt.astimezone(timezone.utc)


def is_macos_job(job: dict[str, Any]) -> bool:
    """判断任务是否调度在 macOS runner 上。"""
    labels = job.get('labels') or []
    return any(
        isinstance(label, str) and label.lower().startswith('macos')
        for label in labels
    )


def is_testflight(run: dict[str, Any]) -> bool:
    # 上传任务的运行名称包含版本和构建号，使用工作流文件路径识别。
    return run.get('path') == f'.github/workflows/{TESTFLIGHT}'


def has_runner_infra_annotation(
    annotations: Iterable[dict[str, Any]], patterns: tuple[str, ...] = RUNNER_INFRA_ERROR_PATTERNS,
) -> bool:
    """检查 check-run 注释中是否包含托管 runner 分配失败或失联提示。"""
    for item in annotations:
        message = str(item.get('message') or '').lower()
        title = str(item.get('title') or '').lower()
        combined = f'{title}\n{message}'
        if any(pattern in combined for pattern in patterns):
            return True
    return False


def is_runner_acquisition_failure(
    job: dict[str, Any],
    annotations: Iterable[dict[str, Any]],
) -> tuple[bool, str]:
    """判断单个失败任务是否由 macOS runner 分配或基础设施故障引起。"""
    if not is_macos_job(job):
        return False, '包含非 macOS 平台的失败任务'

    steps = job.get('steps') or []
    failed_steps = [
        step.get('name') or 'unknown'
        for step in steps
        if step.get('conclusion') == 'failure'
    ]
    if failed_steps:
        return False, f"存在失败的代码/构建步骤: {', '.join(failed_steps)}"

    if has_runner_infra_annotation(annotations):
        return True, '命中托管 runner 分配失败或失联的系统注释'

    # 用户手动取消的任务 conclusion 必为 cancelled，缺少系统注释时绝不自动重跑。
    conclusion = job.get('conclusion')
    runner_name = (job.get('runner_name') or '').strip()
    if conclusion == 'failure' and not runner_name and len(steps) == 0:
        return True, 'macOS 任务未分配到 runner 且未执行任何步骤即失败'

    return False, f'未命中 runner 分配失败特征 (conclusion={conclusion}, runner={runner_name or "none"})'


def evaluate_run_for_retry(
    run: dict[str, Any],
    jobs: list[dict[str, Any]],
    annotations_by_job: dict[int, list[dict[str, Any]]],
    *,
    now: datetime,
    max_attempts: int,
    max_age_hours: int,
) -> tuple[bool, str]:
    """综合评估一次工作流运行是否应该调用 rerun-failed-jobs。"""
    name = run.get('name') or ''
    if is_testflight(run):
        if run.get('event') != 'workflow_dispatch' or len(jobs) != 1:
            return False, '上传工作流的触发方式或任务数量不符合预期'
        job = jobs[0]
        if (job.get('runner_name') or job.get('runner_id') or job.get('steps')
                or not has_runner_infra_annotation(annotations_by_job.get(int(job['id']), []), QUEUE_ERRORS)):
            return False, '仅重试明确未分配到运行器的上传，避免重复上传'
    elif name not in TARGET_WORKFLOW_NAMES:
        return False, f'非目标工作流: {name}'

    if run.get('status') != 'completed':
        return False, f"工作流尚未结束 (status={run.get('status')})"

    conclusion = run.get('conclusion')
    if conclusion not in RETRYABLE_RUN_CONCLUSIONS:
        return False, f'工作流结论无需重试 (conclusion={conclusion})'

    attempt = int(run.get('run_attempt') or 1)
    if attempt >= max_attempts:
        return False, f'已达到最大自动重试次数 ({attempt}/{max_attempts})'

    # 重跑也会刷新 updated_at，时间窗口应从首次创建开始计算。
    timestamp_raw = run.get('created_at') or run.get('updated_at')
    if not timestamp_raw:
        return False, '缺少运行时间戳'
    age = now - parse_iso8601(timestamp_raw)
    if age > timedelta(hours=max_age_hours):
        return False, f'运行时间超过 {max_age_hours} 小时窗口'

    failed_jobs = [
        job for job in jobs if job.get('conclusion') in FAILED_JOB_CONCLUSIONS
    ]
    if not failed_jobs:
        return False, '未找到失败或取消的任务'

    reasons: list[str] = []
    for job in failed_jobs:
        job_id = int(job['id'])
        ok, reason = is_runner_acquisition_failure(
            job,
            annotations_by_job.get(job_id, []),
        )
        if not ok:
            return False, f"任务 {job.get('name')} 不可重试: {reason}"
        reasons.append(f"{job.get('name')}: {reason}")

    return True, '; '.join(reasons)


class GitHubClient:
    """基于 gh CLI 的轻量 GitHub REST API 客户端。"""

    def __init__(self, repo: str) -> None:
        self.repo = repo

    def get_json(self, endpoint: str) -> Any:
        proc = subprocess.run(
            ['gh', 'api', endpoint],
            check=True,
            capture_output=True,
            text=True,
        )
        return json.loads(proc.stdout)

    def post(self, endpoint: str) -> None:
        subprocess.run(
            ['gh', 'api', '--method', 'POST', endpoint],
            check=True,
            capture_output=True,
            text=True,
        )

    def get_run(self, run_id: int) -> dict[str, Any]:
        return self.get_json(f'repos/{self.repo}/actions/runs/{run_id}')

    def list_recent_runs(self, workflow_file: str, per_page: int = 30) -> list[dict[str, Any]]:
        data = self.get_json(
            f'repos/{self.repo}/actions/workflows/{workflow_file}/runs?per_page={per_page}'
        )
        return list(data.get('workflow_runs') or [])

    def list_run_jobs(self, run_id: int, attempt: int) -> list[dict[str, Any]]:
        data = self.get_json(
            f'repos/{self.repo}/actions/runs/{run_id}/attempts/{attempt}/jobs?per_page=100'
        )
        return list(data.get('jobs') or [])

    def list_job_annotations(self, job_id: int) -> list[dict[str, Any]]:
        return list(self.get_json(f'repos/{self.repo}/check-runs/{job_id}/annotations'))

    def list_open_pr_head_shas(self) -> set[str]:
        prs = self.get_json(f'repos/{self.repo}/pulls?state=open&per_page=100')
        return {
            str(pr['head']['sha'])
            for pr in prs
            if isinstance(pr, dict) and pr.get('head', {}).get('sha')
        }

    def get_ref_sha(self, ref: str) -> str | None:
        try:
            # commits 接口会把附注标签解析为目标提交。
            encoded = quote(ref, safe='')
            commit = self.get_json(f'repos/{self.repo}/commits/{encoded}')
        except subprocess.CalledProcessError:
            return None
        return commit.get('sha')

    def rerun_failed_jobs(self, run_id: int) -> None:
        self.post(f'repos/{self.repo}/actions/runs/{run_id}/rerun-failed-jobs')


def is_run_still_current(
    run: dict[str, Any],
    *,
    open_pr_shas: set[str] | None,
    get_ref_sha: Callable[[str], str | None],
    latest_run_id_for_key: dict[tuple[str, str, str], int] | None = None,
) -> tuple[bool, str]:
    """确认工作流对应的提交未被更新的提交取代，避免重跑过时任务。"""
    event = str(run.get('event') or '')
    head_sha = str(run.get('head_sha') or '')
    head_branch = str(run.get('head_branch') or '')
    workflow_name = str(run.get('name') or '')
    run_id = int(run['id'])

    if event == 'pull_request' and not is_testflight(run):
        if open_pr_shas is not None and head_sha not in open_pr_shas:
            return False, f'PR 已关闭或已推送新提交 (head_sha={head_sha[:7]})'
        return True, '对应 PR 仍处于打开状态且为最新提交'

    if is_testflight(run):
        if event != 'workflow_dispatch' or not re.fullmatch(
            r'v[0-9]+\.[0-9]+\.[0-9]+(?:\+[0-9]+(?:-testflight(?:\.[0-9]+)?)?)?', head_branch
        ):
            return False, '上传任务未使用发布标签'
        if not head_sha or get_ref_sha(f'refs/tags/{head_branch}') != head_sha:
            return False, '上传任务对应的标签已变化'
        return True, '上传标签仍有效'

    if event == 'push':
        if not head_branch or not head_sha:
            return False, '缺少推送目标或提交'
        # 两个构建工作流只接收 main 分支与 v 开头的发布标签推送。
        kind = 'tags' if head_branch.startswith('v') else 'heads'
        ref = f'refs/{kind}/{head_branch}'
        current_sha = get_ref_sha(ref)
        if not current_sha:
            return False, f'无法确认 {ref} 的当前提交'
        if current_sha != head_sha:
            return False, f'{ref} 已指向 {current_sha[:7]}'
        return True, '推送提交仍为当前目标'

    if latest_run_id_for_key is not None:
        key = (workflow_name, event, head_branch)
        latest_id = latest_run_id_for_key.get(key)
        if latest_id is not None and latest_id != run_id:
            return False, f'已有更新的同类型运行 (#{latest_id})'

    return True, '运行记录仍为最新'


def process_runs(
    client: GitHubClient,
    runs: list[dict[str, Any]],
    *,
    now: datetime,
    max_attempts: int,
    max_age_hours: int,
    dry_run: bool,
) -> int:
    """检查候选运行记录并对符合条件的记录触发 rerun-failed-jobs，返回重试计数。"""
    if not runs:
        print('没有需要检查的工作流运行记录。')
        return 0

    # 按 (workflow_name, event, head_branch) 记录最新 run_id，避免重跑旧的手动触发记录。
    latest_run_id_for_key: dict[tuple[str, str, str], int] = {}
    for run in runs:
        key = (
            str(run.get('name') or ''),
            str(run.get('event') or ''),
            str(run.get('head_branch') or ''),
        )
        run_id = int(run['id'])
        if key not in latest_run_id_for_key or run_id > latest_run_id_for_key[key]:
            latest_run_id_for_key[key] = run_id

    needs_pr_check = any(run.get('event') == 'pull_request' for run in runs)
    open_pr_shas = client.list_open_pr_head_shas() if needs_pr_check else None
    ref_sha_cache: dict[str, str | None] = {}

    def cached_ref_sha(ref: str) -> str | None:
        if ref not in ref_sha_cache:
            ref_sha_cache[ref] = client.get_ref_sha(ref)
        return ref_sha_cache[ref]

    latest_upload = None
    retried = 0
    for run in runs:
        run_id = int(run['id'])
        attempt = int(run.get('run_attempt') or 1)
        label = f"run #{run_id} ({run.get('name')}, attempt {attempt})"

        if (
            run.get('status') != 'completed'
            or run.get('conclusion') not in RETRYABLE_RUN_CONCLUSIONS
        ):
            continue

        current_ok, current_reason = is_run_still_current(
            run,
            open_pr_shas=open_pr_shas,
            get_ref_sha=cached_ref_sha,
            latest_run_id_for_key=latest_run_id_for_key,
        )
        if not current_ok:
            print(f'跳过 {label}: {current_reason}')
            continue

        if is_testflight(run):
            # 单次触发和定时巡检都要检查后来是否已手动补传或发布更新版本。
            if latest_upload is None:
                latest_upload = max((int(r['id']) for r in client.list_recent_runs(TESTFLIGHT)), default=0)
            if latest_upload != run_id:
                print(f'跳过 {label}，无法确认为最新上传任务')
                continue

        jobs = client.list_run_jobs(run_id, attempt)
        annotations_by_job: dict[int, list[dict[str, Any]]] = {}
        for job in jobs:
            if job.get('conclusion') in FAILED_JOB_CONCLUSIONS and is_macos_job(job):
                job_id = int(job['id'])
                annotations_by_job[job_id] = client.list_job_annotations(job_id)

        should_retry, reason = evaluate_run_for_retry(
            run,
            jobs,
            annotations_by_job,
            now=now,
            max_attempts=max_attempts,
            max_age_hours=max_age_hours,
        )
        if not should_retry:
            print(f'跳过 {label}: {reason}')
            continue

        if dry_run:
            print(f'[DRY-RUN] 将重跑 {label}: {reason}')
        else:
            client.rerun_failed_jobs(run_id)
            print(f'已触发重跑 {label}: {reason}')
        retried += 1

    return retried


def parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description='自动重试因 macOS 托管 runner 分配失败而中断的 CI 工作流。'
    )
    parser.add_argument(
        '--repo',
        default=os.environ.get('GITHUB_REPOSITORY', ''),
        help='目标 GitHub 仓库（owner/repo），默认读取 GITHUB_REPOSITORY。',
    )
    parser.add_argument(
        '--run-id',
        type=int,
        default=None,
        help='指定单个 workflow run ID（用于 workflow_run 触发模式）。',
    )
    parser.add_argument(
        '--max-attempts',
        type=int,
        default=int(os.environ.get('THMR_MACOS_RETRY_MAX_ATTEMPTS', '10')),
        help='单个 workflow run 允许的最大尝试次数（默认 10）。',
    )
    parser.add_argument(
        '--max-age-hours',
        type=int,
        default=int(os.environ.get('THMR_MACOS_RETRY_MAX_AGE_HOURS', '24')),
        help='仅重试最近 N 小时内的运行记录（默认 24）。',
    )
    parser.add_argument(
        '--dry-run',
        action='store_true',
        help='仅输出判定结果，不实际发起重跑请求。',
    )
    return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    args = parse_args(argv)
    if not args.repo:
        print('缺少仓库名称，请通过 --repo 或 GITHUB_REPOSITORY 指定。', file=sys.stderr)
        return 1

    client = GitHubClient(args.repo)
    now = datetime.now(timezone.utc)

    if args.run_id is not None:
        runs = [client.get_run(args.run_id)]
    else:
        runs = []
        for workflow_file in TARGET_WORKFLOW_FILES:
            runs.extend(client.list_recent_runs(workflow_file))

    retried = process_runs(
        client,
        runs,
        now=now,
        max_attempts=args.max_attempts,
        max_age_hours=args.max_age_hours,
        dry_run=args.dry_run,
    )
    print(f'检查完成，共触发重试 {retried} 次。')
    return 0


if __name__ == '__main__':
    sys.exit(main())
