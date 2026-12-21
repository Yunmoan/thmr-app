import '../config.dart';
import 'network_probe.dart';

enum RadioSourcePreference { automatic, source1, source2 }

extension RadioSourcePreferenceLabel on RadioSourcePreference {
  String get label => switch (this) {
        RadioSourcePreference.automatic => '自动测速',
        RadioSourcePreference.source1 => '源 1',
        RadioSourcePreference.source2 => '源 2',
      };
}

String retargetRadioUrl(String currentUrl, String baseUrl,
    {AppConfig config = appConfig}) {
  final current = Uri.parse(currentUrl);
  final target = Uri.parse(baseUrl);
  final query = <String, dynamic>{
    for (final entry in current.queryParametersAll.entries)
      if (entry.key != 'token') entry.key: entry.value,
    ...config.radioTokenQuery(target),
  };
  return Uri(
    scheme: target.scheme,
    host: target.host,
    port: target.port,
    path: current.path,
    queryParameters: query.isEmpty ? null : query,
  ).toString();
}

class RadioSource {
  const RadioSource(this.id, this.label, this.baseUrl);
  final RadioSourcePreference id;
  final String label;
  final String baseUrl;
}

final radioSources = List<RadioSource>.unmodifiable([
  RadioSource(RadioSourcePreference.source1, '源 1', appConfig.radioBaseUrl),
  const RadioSource(
      RadioSourcePreference.source2, '源 2', 'https://radio.zyghit.cn'),
]);

class SourceMeasurement {
  const SourceMeasurement(this.source, this.probe);
  final RadioSource source;
  final NetworkProbeResult probe;

  bool get usable =>
      probe.successful && probe.audio && probe.bytesRead >= 32768;
  double? get kilobitsPerSecond => usable && probe.elapsed.inMicroseconds > 0
      ? probe.bytesRead * 8 * 1000 / probe.elapsed.inMicroseconds
      : null;
}

RadioSource? fastestRadioSource(List<SourceMeasurement> measurements) {
  final usable = measurements.where((result) => result.usable).toList()
    ..sort((a, b) => a.probe.elapsed.compareTo(b.probe.elapsed));
  return usable.isEmpty ? null : usable.first.source;
}

/// [current] 不可用时优先选最快的可用源。当前源仍可用时，候选源的探测用时
/// 默认要少至少 10% 才切换，以免短时波动导致直播重连。
RadioSource chooseRadioSource(
  List<SourceMeasurement> measurements,
  RadioSource current, {
  double minImprovement = 0.1,
}) {
  final fastest = fastestRadioSource(measurements);
  if (fastest == null || fastest.id == current.id) return current;
  SourceMeasurement? currentMeasurement;
  SourceMeasurement? fastestMeasurement;
  for (final result in measurements) {
    if (!result.usable) continue;
    if (result.source.id == current.id) currentMeasurement = result;
    if (result.source.id == fastest.id) fastestMeasurement = result;
  }
  if (currentMeasurement == null || fastestMeasurement == null) {
    return currentMeasurement == null ? fastest : current;
  }
  final elapsed = currentMeasurement.probe.elapsed.inMicroseconds;
  if (elapsed <= 0) return fastest;
  final improvement =
      1 - fastestMeasurement.probe.elapsed.inMicroseconds / elapsed;
  return improvement >= minImprovement ? fastest : current;
}

class RadioSourceTester {
  RadioSourceTester({NetworkProbe? probe, AppConfig config = appConfig})
      : _probe = probe ?? NetworkProbe(),
        _config = config;
  final NetworkProbe _probe;
  final AppConfig _config;

  Future<List<SourceMeasurement>> measure({
    String? stationId,
    String profileId = '128k',
    List<RadioSource>? sources,
  }) =>
      Future.wait((sources ?? radioSources).map((source) async {
        final uri = Uri.parse(source.baseUrl).resolve(
          '/radio/${Uri.encodeComponent(stationId ?? _config.stationId)}/${Uri.encodeComponent(profileId)}',
        );
        final query = _config.radioTokenQuery(uri);
        final authenticated =
            query.isEmpty ? uri : uri.replace(queryParameters: query);
        return SourceMeasurement(
            source,
            await _probe.get(
              authenticated,
              maxBytes: 32768,
              resolveDns: false,
            ));
      }));

  void close() => _probe.close();
}
