/// Photo-proof rules for marking a chore done.
///
/// `requirePhoto` is an optional bool on chore and assignment documents.
/// 1.0.6 and 1.0.7 omit it. A missing value, or anything other than `true`,
/// means the kid can finish the chore the way those clients already do.
library;

/// Reads the optional flag. Only an actual `true` turns the requirement on.
bool readRequirePhoto(Object? value) => value == true;

class PhotoProofPolicy {
  const PhotoProofPolicy({
    required this.showPrompt,
    required this.allowSkip,
    required this.requirePhoto,
  });

  /// Show the existing camera / gallery prompt.
  final bool showPrompt;

  /// Offer "mark done without photo". Off when a photo is mandatory.
  final bool allowSkip;

  /// Effective require-photo flag for this completion.
  final bool requirePhoto;

  /// A missing or failed upload must not mark the chore done.
  bool get blockCompletionWithoutPhoto => requirePhoto;
}

/// [choreLoaded] prefers the live chore, so editing the toggle applies to a
/// chore the kid has not finished yet. When the chore is not in memory, the
/// assignment snapshot is used. A missing snapshot is not required.
PhotoProofPolicy photoProofPolicy({
  required bool requiresApproval,
  required bool choreLoaded,
  required bool choreRequirePhoto,
  required bool assignmentRequirePhoto,
}) {
  final requirePhoto = choreLoaded ? choreRequirePhoto : assignmentRequirePhoto;
  if (requirePhoto) {
    return const PhotoProofPolicy(
      showPrompt: true,
      allowSkip: false,
      requirePhoto: true,
    );
  }
  if (requiresApproval) {
    return const PhotoProofPolicy(
      showPrompt: true,
      allowSkip: true,
      requirePhoto: false,
    );
  }
  return const PhotoProofPolicy(
    showPrompt: false,
    allowSkip: true,
    requirePhoto: false,
  );
}
