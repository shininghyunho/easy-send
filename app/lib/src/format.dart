String formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
  }
  return '${(bytes / 1024 / 1024 / 1024).toStringAsFixed(1)} GB';
}

double transferRatio(int bytes, int totalBytes) =>
    totalBytes > 0 ? (bytes / totalBytes).clamp(0.0, 1.0) : 0;

String shortFingerprint(String fingerprint) =>
    '${fingerprint.substring(0, 12)}…';

/// 받기 탭과 설정 탭에 함께 쓰는 안내.
const saveFolderUnavailableMessage =
    '고른 폴더에 저장할 수 없어 Downloads에 저장합니다. 설정 탭에서 폴더를 다시 골라 주세요.';
