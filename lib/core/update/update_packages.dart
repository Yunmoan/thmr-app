import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart' as crypto;
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../platform/windows_process_exit.dart';
import '../platform/windows_update_process.dart';
import 'update_manifest.dart';

Future<Directory> updateCacheDirectory() async => Directory(p.join(
    (Platform.isLinux
            ? await getApplicationCacheDirectory()
            : await getTemporaryDirectory())
        .path,
    'thmr-updates'));

/// 安装包已被删除或校验失败，需要重新下载。
class UpdatePackageInvalidException extends UpdateCheckException {
  const UpdatePackageInvalidException(super.message);
}

String _randomToken() => List.generate(32, (_) => Random.secure().nextInt(256))
    .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
    .join();

/// 下载完成后，对照签名清单校验文件长度和 SHA-256，通过后才暂存安装包。
class UpdatePackageManager {
  UpdatePackageManager(
      {Dio? client,
      Future<Directory> Function()? cacheDirectory,
      String Function()? platform,
      Future<void> Function()? quit})
      : _client = client ??
            Dio(BaseOptions(
                connectTimeout: const Duration(seconds: 15),
                receiveTimeout: const Duration(seconds: 30))),
        _cacheDirectory = cacheDirectory ?? updateCacheDirectory,
        _platform = platform ?? currentUpdatePlatform,
        _quit = quit ?? (() async => terminateWindowsProcess());

  final Dio _client;
  final Future<Directory> Function() _cacheDirectory;
  final String Function() _platform;
  final Future<void> Function() _quit;
  CancelToken? _cancelToken;
  Future<void> _downloadDone = Future.value();
  void cancel() => _cancelToken?.cancel('Update download cancelled');
  void close() {
    cancel();
    _client.close(force: true);
  }

  Future<void> verifyFile(File file, UpdateArtifact artifact) async {
    if (!await file.exists()) {
      throw const UpdatePackageInvalidException('安装包已被删除，请重新下载');
    }
    if (await file.length() != artifact.size ||
        (await crypto.sha256.bind(file.openRead()).first).toString() !=
            artifact.sha256) {
      throw const UpdatePackageInvalidException('安装包完整性校验失败，请重新下载');
    }
  }

  Future<File> download(
      AppRelease release, void Function(double) progress) async {
    final artifact = release.artifactFor(_platform());
    if (artifact == null) throw const UpdateCheckException('此版本没有当前系统架构的自动更新包');
    cancel();
    final token = _cancelToken = CancelToken();
    // 重试可以立即受理，但必须等旧任务关闭文件并清理 .part 后再使用同一路径。
    final download =
        _downloadDone.then((_) => _download(artifact, progress, token));
    _downloadDone = download.then<void>((_) {}, onError: (Object _) {});
    try {
      return await download;
    } finally {
      if (identical(_cancelToken, token)) _cancelToken = null;
    }
  }

  Future<File> _download(UpdateArtifact artifact,
      void Function(double) progress, CancelToken token) async {
    void checkCancelled() {
      if (token.isCancelled) throw const UpdateCheckException('更新下载已取消');
    }

    checkCancelled();
    final cache = await _cacheDirectory();
    checkCancelled();
    await cache.create(recursive: true);
    final file =
        File(p.join(cache.path, '${artifact.sha256}.${artifact.format}'));
    if (await file.exists()) {
      try {
        await verifyFile(file, artifact);
        checkCancelled();
        progress(1);
        return file;
      } on UpdateCheckException {
        checkCancelled();
        await file.delete();
      }
    }
    final partial = File('${file.path}.part');
    IOSink? sink;
    try {
      checkCancelled();
      var url = artifact.url;
      Response<ResponseBody>? response;
      for (var redirects = 0; redirects <= 5; redirects++) {
        checkedUpdateUrl(url.toString());
        response = await _client.get<ResponseBody>(url.toString(),
            cancelToken: token,
            options: Options(
                responseType: ResponseType.stream,
                followRedirects: false,
                validateStatus: (status) =>
                    status != null && status >= 200 && status < 400,
                headers: {
                  'User-Agent': 'THMR-App',
                  'Accept-Encoding': 'identity'
                }));
        if (response.statusCode == 200) break;
        final location = response.headers.value('location');
        // 读完重定向响应的响应体，以释放 HTTP 连接。
        await response.data?.stream.drain<void>();
        if (![301, 302, 303, 307, 308].contains(response.statusCode) ||
            location == null ||
            redirects == 5) {
          throw const UpdateCheckException('更新包下载重定向无效');
        }
        url = checkedUpdateUrl(url.resolve(location).toString());
      }
      if (response?.statusCode != 200 || response?.data == null) {
        throw const UpdateCheckException('更新包下载失败');
      }
      final contentLength =
          int.tryParse(response!.headers.value('content-length') ?? '');
      if (contentLength != null && contentLength != artifact.size) {
        throw const UpdateCheckException('更新包大小与签名信息不一致');
      }
      checkCancelled();
      sink = partial.openWrite();
      var received = 0;
      await sink.addStream(response.data!.stream.map((bytes) {
        checkCancelled();
        received += bytes.length;
        if (received > artifact.size) {
          throw const UpdateCheckException('更新包超过声明大小，已停止下载');
        }
        progress(received / artifact.size);
        return bytes;
      }));
      await sink.flush();
      await sink.close();
      sink = null;
      checkCancelled();
      await verifyFile(partial, artifact);
      checkCancelled();
      return await partial.rename(file.path);
    } catch (error) {
      try {
        await sink?.close();
      } catch (_) {/* 仍需删除未下载完的文件。 */}
      if (await partial.exists()) await partial.delete();
      if (error is UpdateCheckException) rethrow;
      if (error is DioException && CancelToken.isCancel(error)) {
        throw const UpdateCheckException('更新下载已取消');
      }
      throw const UpdateCheckException('下载更新失败，请检查网络、磁盘空间后重试');
    }
  }

  Future<String?> previousInstallResult() async {
    try {
      final cache = await _cacheDirectory();
      final pointer =
          await File(p.join(cache.path, 'last-transaction')).readAsString();
      if (!RegExp(r'^tx-[a-f0-9]{64}$').hasMatch(pointer)) return null;
      final raw =
          await File(p.join(cache.path, pointer, 'result.json')).readAsString();
      final result = jsonDecode(raw.replaceFirst('\ufeff', '')) as Map;
      if (result['status'] == 'rollback') return '上次更新启动失败，已自动恢复原版本';
      if (result['status'] == 'failed') return '上次更新未能安装，原版本已保留';
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<void> install(AppRelease release, File file) async {
    final artifact = release.artifactFor(_platform());
    if (artifact == null) throw const UpdateCheckException('此架构不支持此更新包');
    await verifyFile(file, artifact);
    if (Platform.isAndroid) {
      final result = await const MethodChannel('thmr/updater')
          .invokeMethod<String>('installApk', {
        'path': file.path,
        'version': release.version.toString(),
        'buildNumber': release.buildNumber,
      });
      if (result == 'permission_required') {
        throw const UpdateCheckException('请在系统设置中允许 THMR 安装应用，返回后再次点击安装');
      }
      if (result != 'installer_started') {
        throw const UpdateCheckException('无法打开系统安装器');
      }
      return;
    }
    if (!Platform.isWindows && !Platform.isMacOS && !Platform.isLinux) {
      throw const UpdateCheckException('当前平台不支持应用内安装更新');
    }
    final executable =
        await File(Platform.resolvedExecutable).resolveSymbolicLinks();
    final target = Platform.isMacOS
        ? p.dirname(p.dirname(p.dirname(executable)))
        : p.dirname(executable);
    final relativeExe = Platform.isMacOS
        ? 'Contents/MacOS/THMR'
        : Platform.isWindows
            ? 'thmr_app.exe'
            : 'thmr_app';
    if (p.normalize(p.join(target, relativeExe)) != p.normalize(executable) ||
        !await Directory(p.join(
                target, Platform.isMacOS ? 'Contents' : 'data/flutter_assets'))
            .exists()) {
      throw const UpdateCheckException('请从完整的 THMR 应用目录运行，开发运行器不能执行自更新');
    }
    if (Platform.isWindows) {
      await _installWindows(release, file, artifact, target);
      return;
    }
    final parent = p.dirname(target);
    final token = _randomToken();
    final stage = Directory(p.join(parent, '.thmr-update-$token'));
    final unpack = Directory(p.join(parent, '.thmr-unpack-$token'));
    final backup = p.join(parent, '.thmr-backup-$token');
    var helperStarted = false;
    File? abortFile;
    try {
      await unpack.create(); // 退出前检查安装位置是否可写。
      await extractCheckedUpdate(file, artifact.format, unpack);
      final payload = Platform.isMacOS
          ? Directory(p.join(unpack.path, 'THMR.app'))
          : Platform.isLinux
              ? Directory(p.join(unpack.path, 'bundle'))
              : unpack;
      if (!await File(p.join(payload.path, relativeExe)).exists()) {
        throw const UpdateCheckException('更新包缺少 THMR 主程序');
      }
      if (Platform.isLinux) {
        final versionData = jsonDecode(
            await File(p.join(payload.path, 'data/flutter_assets/version.json'))
                .readAsString()) as Map;
        if (versionData['version'] != release.version.toString() ||
            versionData['build_number'].toString() !=
                '${release.buildNumber}') {
          throw const UpdateCheckException('更新包版本与签名信息不一致');
        }
      }
      if (Platform.isMacOS) {
        final checked = await Process.run('/usr/bin/codesign',
            ['--verify', '--deep', '--strict', payload.path]);
        final bundle = await Process.run('/usr/libexec/PlistBuddy', [
          '-c',
          'Print:CFBundleIdentifier',
          p.join(payload.path, 'Contents/Info.plist')
        ]);
        final version = await Process.run('/usr/libexec/PlistBuddy', [
          '-c',
          'Print:CFBundleShortVersionString',
          p.join(payload.path, 'Contents/Info.plist')
        ]);
        final build = await Process.run('/usr/libexec/PlistBuddy', [
          '-c',
          'Print:CFBundleVersion',
          p.join(payload.path, 'Contents/Info.plist')
        ]);
        if (checked.exitCode != 0 ||
            bundle.exitCode != 0 ||
            bundle.stdout.toString().trim() != 'cn.yunmoan.thmr.thmrApp') {
          throw const UpdateCheckException('macOS 应用签名或 Bundle ID 校验失败');
        }
        if (version.exitCode != 0 ||
            build.exitCode != 0 ||
            version.stdout.toString().trim() != release.version.toString() ||
            build.stdout.toString().trim() != '${release.buildNumber}') {
          throw const UpdateCheckException('更新包版本与签名信息不一致');
        }
      }
      await payload.rename(stage.path);
      if (await unpack.exists()) {
        await _removeStage(unpack, parent, '.thmr-unpack-');
      }
      final cache = await _cacheDirectory();
      final tx = await Directory(p.join(cache.path, 'tx-$token'))
          .create(recursive: true);
      final ack = p.join(tx.path, 'ack');
      abortFile = File(p.join(tx.path, 'cancel'));
      final ready = p.join(tx.path, 'ready');
      final result = p.join(tx.path, 'result.json');
      final plan = {
        'processId': pid,
        'parent': parent,
        'target': target,
        'stage': stage.path,
        'backup': backup,
        'ack': ack,
        'token': token,
        'ready': ready,
        'result': result,
        'timeout': 60,
        'identity': release.identity
      };
      await File(p.join(tx.path, 'plan.json'))
          .writeAsString(jsonEncode(plan), flush: true);
      final helper = File(p.join(tx.path, 'install.sh'));
      await helper.writeAsString(
          await rootBundle.loadString('assets/updater/install_unix.sh'),
          flush: true);
      await File(p.join(cache.path, 'last-transaction'))
          .writeAsString('tx-$token', flush: true);
      await Process.start(
          '/bin/sh',
          [
            helper.path,
            '$pid',
            target,
            stage.path,
            backup,
            ack,
            token,
            relativeExe,
            result,
            ready,
            '60',
            Platform.isMacOS ? 'macos' : 'linux'
          ],
          workingDirectory: parent,
          mode: ProcessStartMode.detached);
      for (var i = 0; i < 100; i++) {
        if (await File(ready).exists() &&
            await File(ready).readAsString() == token) {
          helperStarted = true;
          await _quit();
          return;
        }
        if (await File(result).exists()) {
          throw const UpdateCheckException('安装辅助程序拒绝了更新包，原版本保持可用');
        }
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      throw const UpdateCheckException('安装辅助程序未能启动，请检查目录权限和系统策略');
    } on UpdateCheckException {
      rethrow;
    } catch (_) {
      throw const UpdateCheckException('无法准备安装，请将应用放在当前用户可写的独立目录，并检查磁盘空间');
    } finally {
      if (!helperStarted) {
        await abortFile?.writeAsString('cancel', flush: true);
        if (await stage.exists()) {
          await _removeStage(stage, parent, '.thmr-update-');
        }
        if (await unpack.exists()) {
          await _removeStage(unpack, parent, '.thmr-unpack-');
        }
      }
    }
  }

  Future<void> _installWindows(AppRelease release, File file,
      UpdateArtifact artifact, String target) async {
    final parent = p.dirname(target);
    final token = _randomToken();
    final cache = await _cacheDirectory();
    final tx = await Directory(p.join(cache.path, 'tx-$token'))
        .create(recursive: true);
    final payload = await Directory(p.join(tx.path, 'payload')).create();
    final stage = Directory(p.join(parent, '.thmr-update-$token'));
    final cancel = File(p.join(tx.path, 'cancel'));
    final result = File(p.join(tx.path, 'result.json'));
    final ready = File(p.join(tx.path, 'ready'));
    WindowsUpdateProcess? process;
    var started = false;
    try {
      await extractCheckedUpdate(file, artifact.format, payload);
      if (!await File(p.join(payload.path, 'thmr_app.exe')).exists()) {
        throw const UpdateCheckException('更新包缺少 THMR 主程序');
      }
      var elevated = await windowsUpdateNeedsElevation(target, token);
      final plan = <String, Object>{
        'processId': pid,
        'parent': parent,
        'target': target,
        'source': payload.path,
        'stage': stage.path,
        'backup': p.join(parent, '.thmr-backup-$token'),
        'ack': p.join(tx.path, 'ack'),
        'token': token,
        'ready': ready.path,
        'result': result.path,
        'timeout': 60,
        'identity': release.identity,
        'requiresElevation': elevated,
      };
      final planFile = File(p.join(tx.path, 'plan.json'));
      final helper = File(p.join(tx.path, 'install.ps1'));
      // 保留 UTF-8 BOM，供 Windows PowerShell 5.1 识别脚本编码。
      final helperData =
          await rootBundle.load('assets/updater/install_windows.ps1');
      await helper.writeAsBytes(
          helperData.buffer
              .asUint8List(helperData.offsetInBytes, helperData.lengthInBytes),
          flush: true);
      await File(p.join(cache.path, 'last-transaction'))
          .writeAsString('tx-$token', flush: true);
      for (var attempt = 0; attempt < 2; attempt++) {
        plan['requiresElevation'] = elevated;
        await planFile.writeAsString(jsonEncode(plan), flush: true);
        if (await result.exists()) await result.delete();
        process?.close();
        // 未提权的监督进程保留原用户会话，用于重启播放器。只有写入安装目录需要更高权限时，
        // 安装子进程才请求 UAC 提权。
        process = await startWindowsUpdateProcess(
            helper: helper.path,
            plan: planFile.path,
            workingDirectory: tx.path,
            elevated: false);
        var retryElevated = false;
        for (var i = 0; i < 1200; i++) {
          if (await ready.exists() && await ready.readAsString() == token) {
            started = true;
            await _quit();
            return;
          }
          if (await result.exists()) {
            final status = jsonDecode(
                    (await result.readAsString()).replaceFirst('\ufeff', ''))
                as Map;
            final code = status['code'];
            if (code == 'permission_required' && !elevated) {
              elevated = retryElevated = true;
              await Future<void>.delayed(const Duration(milliseconds: 250));
              break;
            }
            if (code == 'authorization_cancelled') {
              throw const UpdateCheckException('已取消管理员授权，应用保持原版本。需要时可再次安装。');
            }
            if (code == 'shared_directory') {
              throw const UpdateCheckException(
                  '安装目录含有更新包以外的文件，已保留原版本。请将新版手动解压到单独的空目录。');
            }
            throw const UpdateCheckException('安装准备失败，原版本未改动。可查看安装诊断日志。');
          }
          final exitCode = process.exitCode;
          if (exitCode != null) {
            throw UpdateCheckException('安装程序提前退出（代码 $exitCode），请查看安装诊断日志后重试。');
          }
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
        if (!retryElevated) {
          throw const UpdateCheckException(
              '安装准备超时。请留意 Windows 授权提示，原版本仍可继续使用。');
        }
      }
    } on WindowsUpdateStartException catch (error) {
      throw UpdateCheckException(error.code == 1223
          ? '已取消管理员授权，应用保持原版本。'
          : 'Windows 无法启动安装程序（代码 ${error.code}），原版本未改动。');
    } on UpdateCheckException {
      rethrow;
    } catch (_) {
      throw const UpdateCheckException('无法准备安装，请检查磁盘空间与安装诊断日志，原版本未改动。');
    } finally {
      process?.close();
      if (!started) {
        await cancel.writeAsString('cancel', flush: true);
        if (await payload.exists()) await payload.delete(recursive: true);
        // 需要提权才能访问的相邻暂存目录，由已提权的安装子进程自行清理。
        try {
          if (await stage.exists()) {
            await _removeStage(stage, parent, '.thmr-update-');
          }
        } catch (_) {}
      }
    }
  }

  Future<void> _removeStage(
      Directory directory, String parent, String prefix) async {
    final path = p.normalize(p.absolute(directory.path));
    if (p.dirname(path) != p.normalize(p.absolute(parent)) ||
        !p.basename(path).startsWith(prefix) ||
        await FileSystemEntity.type(path, followLinks: false) !=
            FileSystemEntityType.directory ||
        p.normalize(await directory.resolveSymbolicLinks()) != path) {
      throw const UpdateCheckException('拒绝清理不安全的更新目录');
    }
    await directory.delete(recursive: true);
  }
}

/// 在后台 isolate 中校验归档，再让系统工具从同一份已校验文件恢复权限与链接。
Future<void> extractCheckedUpdate(
        File file, String format, Directory destination) =>
    Isolate.run(() => _extractArchive(file, format, destination));

Future<void> _extractArchive(
    File file, String format, Directory destination) async {
  Directory? scratch;
  var archiveFile = file;
  try {
    if (format == 'tar.gz') {
      scratch = await Directory.systemTemp.createTemp('thmr-archive-');
      archiveFile = File(p.join(scratch.path, 'payload.tar'));
      final output = archiveFile.openWrite();
      var total = 0;
      try {
        await output
            .addStream(file.openRead().transform(gzip.decoder).map((chunk) {
          total += chunk.length;
          if (total > 2 * 1024 * 1024 * 1024) {
            throw const FormatException('Archive too large');
          }
          return chunk;
        }));
      } finally {
        await output.close();
      }
    }
    final input = InputFileStream(archiveFile.path);
    try {
      final tarDecoder = TarDecoder();
      final archive = format == 'zip'
          ? ZipDecoder().decodeStream(input, verify: true)
          : tarDecoder.decodeStream(input, verify: true);
      if (tarDecoder.files
          .any((entry) => !['', '0', '2', '5'].contains(entry.typeFlag))) {
        throw const UpdateCheckException('更新包包含不支持的硬链接或特殊文件');
      }
      validateUpdateArchive(archive);
    } finally {
      await input.close();
    }
    final process = Platform.isMacOS && format == 'zip'
        ? await Process.run(
            '/usr/bin/ditto', ['-x', '-k', archiveFile.path, destination.path])
        : await Process.run(
            Platform.isWindows
                ? p.join(Platform.environment['SystemRoot'] ?? r'C:\Windows',
                    'System32/tar.exe')
                : Platform.isMacOS
                    ? '/usr/bin/tar'
                    : '/bin/tar',
            ['-xf', archiveFile.path, '-C', destination.path]);
    if (process.exitCode != 0) throw const UpdateCheckException('解压更新包失败');
  } finally {
    if (scratch != null) await scratch.delete(recursive: true);
  }
}

/// 使用随机命名的新条目探测写权限，避免碰触已有应用文件。
Future<bool> windowsUpdateNeedsElevation(String target, String token) async {
  final parentProbe =
      Directory(p.join(p.dirname(target), '.thmr-access-$token'));
  final appProbe = File(p.join(target, '.thmr-access-$token'));
  try {
    await parentProbe.create();
    await appProbe.writeAsString('permission check', flush: true);
    return false;
  } on FileSystemException catch (error) {
    if ([5, 1314].contains(error.osError?.errorCode)) return true;
    rethrow;
  } finally {
    if (await appProbe.exists()) await appProbe.delete();
    if (await parentProbe.exists()) await parentProbe.delete();
  }
}

void validateUpdateArchive(Archive archive) {
  var size = 0;
  final links = <String>{};
  final files = <String>{};
  final all = <String>{};
  for (final entry in archive) {
    final name = entry.name.replaceAll('\\', '/');
    final normalized = p.posix.normalize(name);
    if (name.isEmpty ||
        name.contains('\u0000') ||
        name.split('/').any((segment) =>
            segment.contains(':') ||
            segment == '..' ||
            segment.endsWith(' ') ||
            segment.endsWith('.')) ||
        p.posix.isAbsolute(name) ||
        RegExp(r'^[A-Za-z]:').hasMatch(name) ||
        normalized == '..' ||
        normalized.startsWith('../') ||
        !all.add(normalized)) {
      throw const UpdateCheckException('更新包包含不安全或重复的路径');
    }
    size += entry.size;
    if (size > 2 * 1024 * 1024 * 1024 || all.length > 100000) {
      throw const UpdateCheckException('更新包解压后过大');
    }
    if (entry.isSymbolicLink) {
      final target = entry.symbolicLink!.replaceAll('\\', '/');
      final resolved =
          p.posix.normalize(p.posix.join(p.posix.dirname(normalized), target));
      if (p.posix.isAbsolute(target) ||
          RegExp(r'^[A-Za-z]:').hasMatch(target) ||
          resolved == '..' ||
          resolved.startsWith('../')) {
        throw const UpdateCheckException('更新包包含越界链接');
      }
      links.add(normalized);
    } else {
      files.add(normalized);
    }
  }
  for (final name in files) {
    var parent = p.posix.dirname(name);
    while (parent != '.') {
      if (links.contains(parent)) {
        throw const UpdateCheckException('更新包尝试通过链接写入文件');
      }
      parent = p.posix.dirname(parent);
    }
  }
}

/// Flutter 首帧完成后，仅确认属于当前安装的更新事务。
Future<void> acknowledgeInstalledUpdate(List<String> args) async {
  try {
    final index = args.indexOf('--thmr-update-ack');
    final tokenIndex = args.indexOf('--thmr-update-token');
    final token = tokenIndex >= 0 && tokenIndex + 1 < args.length
        ? args[tokenIndex + 1]
        : Platform.environment['THMR_UPDATE_TOKEN'] ?? '';
    final ackPath = index >= 0 && index + 1 < args.length
        ? args[index + 1]
        : Platform.environment['THMR_UPDATE_ACK'] ?? '';
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(token)) return;
    final cache = await updateCacheDirectory();
    final expected = p.join(cache.path, 'tx-$token', 'ack');
    if (p.normalize(ackPath) != p.normalize(expected)) return;
    final plan = jsonDecode(
            await File(p.join(p.dirname(expected), 'plan.json')).readAsString())
        as Map;
    final executable =
        await File(Platform.resolvedExecutable).resolveSymbolicLinks();
    final target = Platform.isMacOS
        ? p.dirname(p.dirname(p.dirname(executable)))
        : p.dirname(executable);
    if (plan['token'] != token ||
        p.normalize(plan['target'] as String) != p.normalize(target)) {
      return;
    }
    await File(expected).writeAsString(token, flush: true);
  } catch (_) {/* 安装辅助程序等不到有效确认时会恢复上一版本。 */}
}
