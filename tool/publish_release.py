"""所有客户端构建和签名校验完成后，上传附件并发布 GitHub Release。"""

import argparse
import json
import os
from pathlib import Path
import re
import subprocess
from urllib.parse import quote

from verify_release_assets import PACKAGES


def api(endpoint, payload=None):
    cmd = ['gh', 'api', f"repos/{os.environ['GITHUB_REPOSITORY']}/{endpoint}"]
    if payload is None:
        return json.loads(subprocess.check_output(cmd))
    method = 'POST' if endpoint == 'releases' else 'PATCH'
    return json.loads(subprocess.check_output(
        [*cmd, '--method', method, '--input', '-'], input=json.dumps(payload), text=True,
    ))


def find_release(tag):
    # 按标签查询的接口看不到草稿。
    pages = json.loads(subprocess.check_output([
        'gh', 'api', '--paginate', '--slurp',
        f"repos/{os.environ['GITHUB_REPOSITORY']}/releases?per_page=100",
    ]))
    matches = [r for page in pages for r in page if r['tag_name'] == tag]
    if len(matches) > 1:
        raise ValueError(f'Multiple releases for {tag}')
    return matches[0] if matches else None


def current_sha(ref):
    return api('commits/' + quote(ref, safe=''))['sha']


def publish(root, env, recover=False):
    version, build = env['RELEASE_VERSION'], env['RELEASE_BUILD']
    tag = env['RELEASE_TAG']
    preview = env['RELEASE_PREVIEW'] == 'true'
    sha = env['SOURCE_SHA'] if recover else env['GITHUB_SHA']
    updating = recover and env['BUILD_UPDATE'] == 'true'
    title = f'THMR {version}+{build}'
    metadata = root / 'metadata'
    notes = (metadata / 'RELEASE_NOTES.md').read_text(encoding='utf-8').strip()
    manifest = metadata / 'thmr-update.json'
    files = [root / name for name in sorted(PACKAGES)]
    files.extend([metadata / 'RELEASE_NOTES.md', metadata / 'SHA256SUMS'])
    if not preview or manifest.exists():
        files.append(manifest)
    if not notes or not all(p.is_file() and p.stat().st_size for p in files):
        raise ValueError('Incomplete release assets')

    release = find_release(tag)
    if updating:
        # 只有经过来源核验的同版本补发可以替换公开附件。
        if not release or release['draft'] or release['prerelease'] or release.get('immutable'):
            raise ValueError('Expected a mutable stable release')
        match = re.fullmatch(rf'THMR {re.escape(version)}\+([0-9]+)', release['name'] or '')
        if not match or int(match[1]) >= int(build):
            raise ValueError('Expected a higher build number')
    elif release and not release['draft']:
        raise ValueError(f'{tag} already published. Use Finalize Existing Release for a higher build.')

    if tag.startswith('v'):
        source_tag = f'{tag}+{build}' if updating else tag
        if current_sha(f'refs/tags/{source_tag}') != sha:
            raise ValueError(f'Source tag changed: {source_tag}')
    elif release and release['target_commitish'] != sha:
        raise ValueError('Preview draft points to a different source')

    def superseded():
        if not recover and env['GITHUB_REF_TYPE'] == 'branch' and current_sha(env['GITHUB_REF']) != sha:
            print('::notice::Branch advanced. Packages retained in Actions, skipping outdated preview.')
            return True
        return False

    if superseded():
        return
    if release is None:
        try:
            release = api('releases', {
                'tag_name': tag, 'target_commitish': sha, 'name': title,
                'draft': True, 'prerelease': preview, 'make_latest': 'false',
            })
        except subprocess.CalledProcessError:
            # 创建草稿期间分支可能再次推进，其他发布错误必须正常上报。
            if superseded():
                return
            raise

    upload = ['gh', 'release', 'upload', tag, '--clobber']
    subprocess.run([*upload, *[p for p in files if p != manifest]], check=True)
    if manifest in files:
        subprocess.run([*upload, manifest], check=True)
    # 不改写原始标签的目标。只有完整上传后才将草稿设为公开。
    result = api(f"releases/{release['id']}", {
        'name': title, 'draft': False, 'prerelease': preview,
        'make_latest': 'false' if preview else 'true',
        'body': f'## 更新内容\n\n{notes}\n\n安装包见下方附件，macOS 首次安装使用 DMG。',
    })
    print(result['html_url'])


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--recover', action='store_true')
    publish(Path('release'), os.environ, parser.parse_args().recover)
