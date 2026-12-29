import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

/// GitHub 릴리스 하나에서 업데이트에 필요한 값만 꺼낸 것.
class Release {
  const Release(
      {required this.version, required this.url, required this.sha256});

  /// [extension]으로 끝나는 첨부 파일을 고른다. 파일이나 SHA-256 값이 없으면 실패한다.
  factory Release.fromJson(Map<String, dynamic> json,
      {required String extension}) {
    final asset = (json['assets'] as List)
        .cast<Map<String, dynamic>>()
        .firstWhere((a) => (a['name'] as String).endsWith(extension));
    const prefix = 'sha256:';
    final digest = asset['digest'] as String?;
    if (digest == null || !digest.startsWith(prefix)) {
      throw const FormatException('릴리스 파일의 SHA-256 값이 없음');
    }
    return Release(
      version: (json['tag_name'] as String).replaceFirst('v', ''),
      url: Uri.parse(asset['browser_download_url'] as String),
      sha256: digest.substring(prefix.length),
    );
  }

  final String version;
  final Uri url;
  final String sha256;
}

/// 숫자 부분을 먼저 비교하고, 같으면 `-beta`처럼 뒤에 붙은 쪽을 정식 버전보다 낮게 본다.
bool isNewer(String candidate, String current) {
  List<int> parse(String version) {
    final parts = version.split('-');
    return [...parts.first.split('.').map(int.parse), parts.length > 1 ? 0 : 1];
  }

  final a = parse(candidate);
  final b = parse(current);
  for (var i = 0; i < a.length && i < b.length; i++) {
    if (a[i] != b[i]) return a[i] > b[i];
  }
  return false;
}

Future<Release> fetchRelease(Uri url, {required String extension}) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  try {
    final response = await _get(client, url);
    final body = await utf8.decodeStream(response).timeout(_stallTimeout);
    return Release.fromJson(jsonDecode(body) as Map<String, dynamic>,
        extension: extension);
  } finally {
    client.close(force: true);
  }
}

/// SHA-256이 맞는 파일만 [dest]에 남긴다. 이미 받아 둔 파일이 맞으면 다시 받지 않는다.
Future<void> downloadRelease(Release release, File dest,
    {required void Function(int percent) onProgress}) async {
  if (dest.existsSync() && await _sha256Of(dest) == release.sha256) return;
  // 받다가 끊긴 파일이 완성본으로 쓰이지 않게 임시 이름으로 받고, 검사한 뒤 바꾼다
  final part = File('${dest.path}.part');
  dest.parent.createSync(recursive: true);
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  try {
    final response = await _get(client, release.url);
    final total = response.contentLength;
    var received = 0;
    var lastPercent = 0;
    await response.timeout(_stallTimeout).map((chunk) {
      received += chunk.length;
      final percent = total > 0 ? received * 100 ~/ total : 0;
      if (percent != lastPercent) onProgress(lastPercent = percent);
      return chunk;
    }).pipe(part.openWrite());
    if (await _sha256Of(part) != release.sha256) {
      throw const FormatException('SHA-256 불일치');
    }
    part.renameSync(dest.path);
  } finally {
    client.close(force: true);
    if (part.existsSync()) part.deleteSync();
  }
}

const _stallTimeout = Duration(seconds: 30);

Future<HttpClientResponse> _get(HttpClient client, Uri url) async {
  final request = await client.getUrl(url);
  final response = await request.close().timeout(_stallTimeout);
  if (response.statusCode != HttpStatus.ok) {
    throw HttpException('HTTP ${response.statusCode}', uri: url);
  }
  return response;
}

Future<String> _sha256Of(File file) async =>
    '${await sha256.bind(file.openRead()).first}';
