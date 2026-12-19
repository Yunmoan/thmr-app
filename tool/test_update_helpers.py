"""使用隔离的测试应用包验证实际的系统安装辅助程序。"""
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import time
import unittest

ROOT = Path(__file__).resolve().parent.parent


class UpdateHelperTests(unittest.TestCase):
    def run_scenario(self, succeeds, native_launcher=False, cache_source=False,
                     simulate_uac=False, personal_file=None, late_write=False):
        with tempfile.TemporaryDirectory(prefix="thmr update smoke-") as temporary:
            parent = Path(temporary).resolve()
            token = "ab" * 32
            target = parent / "THMR"
            stage = parent / f".thmr-update-{token}"
            backup = parent / f".thmr-backup-{token}"
            tx = parent / "transaction"
            for directory in (target, stage, tx):
                directory.mkdir()
            payload = stage
            if cache_source:
                stage.rmdir()
                payload = tx / 'payload'
                payload.mkdir()
            (target / "marker").write_text("old")
            (payload / "marker").write_text("new")
            if personal_file:
                document = target / personal_file
                document.parent.mkdir(parents=True, exist_ok=True)
                document.write_text("keep me")
            plan = dict(parent=str(parent), target=str(target), stage=str(stage),
                        backup=str(backup), ack=str(tx / "ack"), ready=str(tx / "ready"),
                        result=str(tx / "result.json"), processId=2147483000,
                        token=token, timeout=2, identity="0.2.0+2")
            if cache_source:
                plan.update(source=str(payload), requiresElevation=simulate_uac)
            if os.name == "nt":
                csc = Path(os.environ["WINDIR"]) / "Microsoft.NET/Framework64/v4.0.30319/csc.exe"
                if not csc.exists():
                    self.skipTest("C# fixture compiler is unavailable")
                for directory, good in ((target, False), (payload, succeeds)):
                    (directory / "data/flutter_assets").mkdir(parents=True)
                    source = tx / (directory.name + ".cs")
                    source.write_text('using System; using System.IO; using System.Reflection; '
                        '[assembly: AssemblyInformationalVersion("0.2.0+2")] '
                        'class Fixture { static void Main(string[] args) { '
                        + (f'File.WriteAllText(@"{backup / "late.txt"}","keep me");'
                           if good and late_write else '')
                        + ('if(args.Length==4) File.WriteAllText(args[1],args[3]);' if good else '')
                        + ' } }')
                    subprocess.run([str(csc), "/nologo", "/target:winexe",
                        f"/out:{directory / 'thmr_app.exe'}", str(source)], check=True, capture_output=True)
                plan_path = tx / "plan.json"
                plan_path.write_text(json.dumps(plan), encoding="utf-8")
                helper = ROOT / 'assets/updater/install_windows.ps1'
                if native_launcher or simulate_uac:
                    # 仅模拟操作系统提权边界，使用真实的监督进程和安装子进程验证通信协议，
                    # 无需触发 UAC。
                    helper_source = helper.read_text(encoding='utf-8-sig')
                    helper = tx / 'install.ps1'
                    if simulate_uac:
                        helper_source = helper_source.replace(' -Verb RunAs', '')
                    # 只记录辅助进程的 PID，使清理逻辑能等它完成最后一次事务写入并退出。
                    helper_source = helper_source.replace('$plan = $null', "$plan = $null\nif (-not $ElevatedWorker) { [IO.File]::WriteAllText((Join-Path $transaction 'helper.pid'), [string]$PID) }")
                    helper.write_text(helper_source, encoding='utf-8-sig')
                command = ["powershell.exe", "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass",
                           "-File", str(helper), "-PlanPath", str(plan_path)]
                if native_launcher:
                    dart = shutil.which('dart')
                    if not dart:
                        self.skipTest('Dart SDK is unavailable')
                    if Path(dart).suffix.lower() in ['.bat', '.cmd']:
                        dart = str(Path(dart).parent / 'cache/dart-sdk/bin/dart.exe')
                    # 用已解析的依赖直接运行 Dart VM。dart run 在干净的 runner 上会先触发无关的
                    # Flutter 原生构建钩子。
                    command = [dart, f'--packages={ROOT / ".dart_tool/package_config.json"}',
                               str(ROOT / 'tool/run_windows_update_helper.dart'), str(helper), str(plan_path)]
            else:
                for directory, good in ((target, False), (stage, succeeds)):
                    exe = directory / "thmr_app"
                    exe.write_text('#!/bin/sh\n' + ('[ "$#" = 4 ] && printf "%s" "$4" > "$2"\n' if good else 'exit 0\n'))
                    exe.chmod(0o755)
                # macOS 可能需要几秒才能启动刚写入的可执行文件。
                startup_timeout = "10" if succeeds else "2"
                command = ["/bin/sh", str(ROOT / "assets/updater/install_unix.sh"), str(plan["processId"]),
                           str(target), str(stage), str(backup), plan["ack"], token, "thmr_app",
                           plan["result"], plan["ready"], startup_timeout, "linux"]
            result = subprocess.run(command, capture_output=True, text=True, timeout=50)
            if native_launcher:
                diagnostics = f'Launcher exited {result.returncode}\nstdout:\n{result.stdout}\nstderr:\n{result.stderr}'
                for name in ('helper.log', 'worker.log', 'helper-error.log', 'result.json'):
                    if (tx / name).exists():
                        diagnostics += f'\n{name}:\n' + (tx / name).read_text(encoding='utf-8-sig', errors='replace')
                self.assertEqual(result.returncode, 0, diagnostics)
                self.assertTrue((tx / 'helper.pid').exists(), diagnostics)
                deadline = time.monotonic() + 15
                while (not Path(plan['result']).exists() or not (tx / 'helper.done').exists()) and time.monotonic() < deadline:
                    time.sleep(.1)
                self.assertTrue(Path(plan['result']).exists(), diagnostics)
                self.assertTrue((tx / 'helper.done').exists(), diagnostics)
                import ctypes
                kernel = ctypes.WinDLL('kernel32', use_last_error=True)
                kernel.OpenProcess.restype = ctypes.c_void_p
                kernel.WaitForSingleObject.argtypes = [ctypes.c_void_p, ctypes.c_uint32]
                kernel.CloseHandle.argtypes = [ctypes.c_void_p]
                helper_pid = int((tx / 'helper.pid').read_text())
                handle = kernel.OpenProcess(0x100000, False, helper_pid)
                if handle:
                    try:
                        self.assertEqual(kernel.WaitForSingleObject(handle, 5000), 0)
                    finally:
                        kernel.CloseHandle(handle)
            status = json.loads(Path(plan["result"]).read_text(encoding="utf-8-sig"))
            if personal_file:
                self.assertTrue(document.is_file(), status)
                self.assertEqual(document.read_text(), "keep me")
                self.assertEqual((target / "marker").read_text(), "old")
                self.assertEqual(status["code"], "shared_directory")
                self.assertFalse(Path(plan["ready"]).exists())
                self.assertFalse(backup.exists())
                self.assertNotEqual(result.returncode, 0)
                return
            self.assertEqual(status["status"], "success" if succeeds else "rollback", result.stderr)
            self.assertEqual((target / "marker").read_text(), "new" if succeeds else "old")
            if late_write:
                self.assertEqual((backup / "late.txt").read_text(), "keep me")
            else:
                self.assertFalse(backup.exists())
            self.assertEqual(result.returncode, 0 if succeeds or native_launcher else 1)

    def test_successful_start_commits_update(self):
        self.run_scenario(True)

    @unittest.skipUnless(os.name == 'nt', 'Windows installation directory')
    def test_unrelated_files_block_directory_replacement(self):
        for name in ("notes.txt", "data/recordings/live.flac"):
            with self.subTest(name=name):
                self.run_scenario(True, cache_source=True, personal_file=name)

    @unittest.skipUnless(os.name == 'nt', 'Windows backup cleanup')
    def test_new_files_in_backup_survive_startup_confirmation(self):
        self.run_scenario(True, cache_source=True, late_write=True)

    def test_failed_start_restores_previous_bundle(self):
        self.run_scenario(False)

    @unittest.skipUnless(os.name == 'nt', 'Windows ShellExecute integration')
    def test_native_launcher_survives_gui_exit_and_installs_cached_payload(self):
        self.run_scenario(True, native_launcher=True, cache_source=True)

    @unittest.skipUnless(os.name == 'nt', 'Windows ShellExecute integration')
    def test_native_launcher_survives_gui_exit_and_rolls_back_failed_start(self):
        self.run_scenario(False, native_launcher=True, cache_source=True)

    @unittest.skipUnless(os.name == 'nt', 'Windows elevation protocol')
    def test_supervisor_restarts_in_original_session_after_worker_install(self):
        self.run_scenario(True, native_launcher=True, cache_source=True, simulate_uac=True)

    @unittest.skipUnless(os.name == 'nt', 'Windows drive-root paths')
    def test_drive_root_is_preserved_when_validating_siblings(self):
        helper = str(ROOT / 'assets/updater/install_windows.ps1').replace("'", "''")
        script = f"""
        $tokens=$null; $errors=$null
        $ast=[System.Management.Automation.Language.Parser]::ParseFile('{helper}',[ref]$tokens,[ref]$errors)
        $ast.FindAll({{param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -in @('Normalize-Directory','Assert-Sibling')}},$false) | ForEach-Object {{ Invoke-Expression $_.Extent.Text }}
        $root=[IO.Path]::GetPathRoot($env:TEMP)
        $parent=Normalize-Directory $root
        if ($parent -ne $root) {{ throw 'Drive root was truncated' }}
        $expected=Join-Path $root '.thmr-update-path-test'
        if ((Assert-Sibling $expected '.thmr-update-') -ne $expected) {{ throw 'Drive-root sibling rejected' }}
        """
        result = subprocess.run(['powershell.exe', '-NoProfile', '-NonInteractive', '-Command', script], capture_output=True, text=True, timeout=15)
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_helper_rejects_paths_outside_the_installation_parent(self):
        with tempfile.TemporaryDirectory(prefix="thmr-path-test-") as temporary:
            root = Path(temporary).resolve()
            parent = root / "install"
            parent.mkdir()
            target = parent / "THMR"
            target.mkdir()
            (target / "marker").write_text("untouched")
            external = root / ".thmr-backup-external"
            external.mkdir()
            (external / "marker").write_text("do not touch")
            stage = parent / ".thmr-update-test"
            stage.mkdir()
            plan = dict(parent=str(parent), target=str(target), stage=str(stage),
                backup=str(external), ack=str(root / "ack"), ready=str(root / "ready"),
                result=str(root / "result"), processId=2147483000, token="ab" * 32,
                timeout=2, identity="0.2.0+2")
            if os.name == "nt":
                plan_path = root / "plan.json"
                plan_path.write_text(json.dumps(plan))
                command = ["powershell.exe", "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass",
                    "-File", str(ROOT / "assets/updater/install_windows.ps1"), "-PlanPath", str(plan_path)]
            else:
                command = ["/bin/sh", str(ROOT / "assets/updater/install_unix.sh"), str(plan["processId"]),
                    str(target), str(stage), str(external), plan["ack"], plan["token"], "thmr_app",
                    plan["result"], plan["ready"], "2", "linux"]
            result = subprocess.run(command, capture_output=True, text=True, timeout=10)
            self.assertNotEqual(result.returncode, 0)
            self.assertEqual((external / "marker").read_text(), "do not touch")
            self.assertEqual((target / "marker").read_text(), "untouched")


if __name__ == "__main__":
    unittest.main()
