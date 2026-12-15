/// Stands in for a parent's name until the real one is known.
const String placeholderParentName = 'Parent';

bool isPlaceholderParentName(String? name) {
  final trimmed = name?.trim() ?? '';
  return trimmed.isEmpty || trimmed == placeholderParentName;
}

/// "Sam Rivera" gives "Sam's Family". No name gives "Parent's Family".
String defaultFamilyName(String? parentName) {
  final trimmed = parentName?.trim() ?? '';
  final name = trimmed.isEmpty ? placeholderParentName : trimmed;
  return "${name.split(RegExp(r'\s+')).first}'s Family";
}

/// True only for the name the app made up. A name the family chose is theirs.
bool isPlaceholderFamilyName(String? name) => name == defaultFamilyName(null);
