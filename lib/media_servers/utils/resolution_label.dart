String? resolutionLabelFromHeight(int? height) {
  if (height == null) return null;
  if (height >= 2160) return '4k';
  if (height >= 1080) return '1080';
  if (height >= 720) return '720';
  if (height >= 480) return '480';
  return height.toString();
}

String? resolutionLabelFromDimensions(int? width, int? height) {
  if ((width != null && width >= 3840) || (height != null && height >= 2160)) return '4k';
  if ((width != null && width >= 1920) || (height != null && height >= 1080)) return '1080';
  if ((width != null && width >= 1280) || (height != null && height >= 720)) return '720';
  if ((width != null && width >= 854) || (height != null && height >= 480)) return '480';
  return resolutionLabelFromHeight(height);
}

final _numericResolutionValue = RegExp(r'^(\d+)(?:p)?$');

String resolutionDisplayLabel(String value) {
  final normalized = value.trim().toLowerCase();
  if (normalized == '4k' || normalized == 'uhd') return '4K';
  if (normalized == 'sd') return 'SD';

  final numeric = _numericResolutionValue.firstMatch(normalized);
  if (numeric != null) {
    final height = int.tryParse(numeric.group(1)!);
    if (height != null && height >= 2160) return '4K';
    return '${numeric.group(1)}p';
  }

  return value.trim().toUpperCase();
}
