"""在普通发布和补发前核对同一批桌面与 Android 安装包。"""

import argparse
import json
import os
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import tarfile
import zipfile

WINDOWS = 'thmr-app-windows-x64.zip'
LINUX = 'thmr-app-linux-x64.tar.gz'
MAC = 'thmr-app-macos-universal.zip'
DMG = 'thmr-app-macos-universal.dmg'
APK = 'thmr-app-android.apk'
PACKAGES = {WINDOWS, LINUX, MAC, DMG, APK}


def android_tool(name):
    direct = shutil.which(name)
    if direct:
        return direct
    sdk = os.environ.get('ANDROID_HOME') or os.environ.get('ANDROID_SDK_ROOT')
    if sdk:
        tools = Path(sdk, 'build-tools').glob(f'*/{name}')
        candidates = [p for p in tools if re.fullmatch(r'\d+\.\d+\.\d+', p.parent.name)]
        if candidates:
            return max(candidates, key=lambda p: tuple(map(int, p.parent.name.split('.'))))
    raise RuntimeError(f'Install Android SDK Build Tools or put {name} on PATH')


def check_android(path, version, build, stable):
    output = subprocess.check_output([android_tool('aapt'), 'dump', 'badging', path], text=True)
    package = next(line for line in output.splitlines() if line.startswith('package: '))
    fields = dict(re.findall(r"(\w+)='([^']*)'", package))
    if (fields.get('name'), fields.get('versionName'), fields.get('versionCode')) != (
        'cn.yunmoan.thmr.thmr_app', version, build
    ):
        raise ValueError(f'Unexpected APK identity: {package}')
    certs = subprocess.check_output(
        [android_tool('apksigner'), 'verify', '--print-certs', path], text=True,
    )
    if stable and re.search(r'CN\s*=\s*Android Debug(?:,|$)', certs, re.MULTILINE | re.IGNORECASE):
        raise ValueError('Cannot promote a debug-signed APK to a stable release')


def verify(root, version, build, stable=False):
    actual = {p.name for p in root.iterdir()}
    if actual != PACKAGES:
        raise ValueError(f'Unexpected or missing packages: {sorted(actual ^ PACKAGES)}')
    for name in PACKAGES:
        path = root / name
        if not path.is_file() or path.is_symlink() or not path.stat().st_size:
            raise ValueError(f'Invalid package: {name}')
    with tarfile.open(root / LINUX) as archive:
        data = json.load(archive.extractfile('bundle/data/flutter_assets/version.json'))
        if (data['version'], str(data['build_number'])) != (version, build):
            raise ValueError('Linux package does not match this build')
    # DMG 内的应用由 macOS 任务挂载验证。
    with zipfile.ZipFile(root / MAC) as archive:
        info = plistlib.loads(archive.read('THMR.app/Contents/Info.plist'))
        if (info['CFBundleShortVersionString'], info['CFBundleVersion']) != (version.split('-')[0], build):
            raise ValueError('macOS package does not match this build')
    with zipfile.ZipFile(root / WINDOWS) as archive:
        expected = (version + '+' + build + '\0').encode('utf-16-le')
        if expected not in archive.read('thmr_app.exe'):
            raise ValueError('Windows package does not match this build')
    check_android(root / APK, version, build, stable)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('root', type=Path)
    parser.add_argument('version')
    parser.add_argument('build')
    parser.add_argument('--stable', action='store_true')
    args = parser.parse_args()
    verify(args.root, args.version, args.build, args.stable)
    print(f'Verified release packages for {args.version}+{args.build}')
