class HubFocusMemory {
  final Map<String, int> _perHubMemory = {};
  int _lastColumnHint = 0;

  void setForHub(String hubKey, int index) {
    _perHubMemory[hubKey] = index;
    _lastColumnHint = index;
  }

  int getForHub(String hubKey, int itemCount) {
    if (itemCount <= 0) return 0;

    if (_perHubMemory.containsKey(hubKey)) {
      return _perHubMemory[hubKey]!.clamp(0, itemCount - 1);
    }

    return _lastColumnHint.clamp(0, itemCount - 1);
  }

  int getForHubOnly(String hubKey, int itemCount, {int fallback = 0}) {
    if (itemCount <= 0) return 0;
    final remembered = _perHubMemory[hubKey];
    return (remembered ?? fallback).clamp(0, itemCount - 1);
  }

  void remapForHub(String hubKey, int index) {
    if (_perHubMemory.containsKey(hubKey)) _perHubMemory[hubKey] = index;
  }
}
