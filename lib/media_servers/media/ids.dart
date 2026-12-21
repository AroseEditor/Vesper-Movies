library;

extension type const ServerId._(String value) implements String {
  factory ServerId(String value) {
    if (value.trim().isEmpty) {
      throw ArgumentError.value(value, 'value', 'ServerId cannot be empty or blank');
    }
    return ServerId._(value);
  }

  static ServerId? tryParse(String? value) {
    if (value == null || value.trim().isEmpty) return null;
    return ServerId(value);
  }
}

ServerId? serverIdOrNull(String? value) => ServerId.tryParse(value);
