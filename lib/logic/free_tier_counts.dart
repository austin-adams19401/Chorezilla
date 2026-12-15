import 'package:chorezilla/constants/default_chores.dart';
import 'package:chorezilla/constants/default_rewards.dart';
import 'package:chorezilla/models/chore.dart';
import 'package:chorezilla/models/reward.dart';

/// Cash rewards shipped in the app catalog that the server's
/// `DEFAULT_REWARD_TITLES` set does not list. `isCustom: false` does not
/// exclude them, so they count toward the free reward cap.
const rewardTitlesCountedDespiteCatalog = <String>{
  r'$5 Cash',
  r'$20 Cash',
  r'$100 Cash',
};

/// Titles the server treats as built-in chores (`DEFAULT_CHORE_TITLES`).
/// That set matches [kDefaultChores].
Set<String> get builtInChoreTitlesForFreeLimit => {
      for (final chore in kDefaultChores) chore.title,
    };

/// Titles the server treats as built-in rewards (`DEFAULT_REWARD_TITLES`).
Set<String> get builtInRewardTitlesForFreeLimit => {
      for (final reward in kDefaultRewards)
        if (!rewardTitlesCountedDespiteCatalog.contains(reward.title))
          reward.title,
    };

/// Same rule as the Cloud Function `countsAsCustom`.
///
/// `active` is ignored: hidden chores and rewards still count. `isCustom:
/// false` only excludes a title in [builtInTitles]. Anything else, including
/// a forged `isCustom: false` on a made-up title, counts.
bool countsAsCustomForFreeLimit({
  required bool isCustom,
  required String title,
  required Set<String> builtInTitles,
}) {
  if (!isCustom && builtInTitles.contains(title)) return false;
  return true;
}

int freeTierCustomChoreCount(Iterable<Chore> chores) {
  final builtIn = builtInChoreTitlesForFreeLimit;
  return chores
      .where(
        (chore) => countsAsCustomForFreeLimit(
          isCustom: chore.isCustom,
          title: chore.title,
          builtInTitles: builtIn,
        ),
      )
      .length;
}

int freeTierCustomRewardCount(Iterable<Reward> rewards) {
  final builtIn = builtInRewardTitlesForFreeLimit;
  return rewards
      .where(
        (reward) => countsAsCustomForFreeLimit(
          isCustom: reward.isCustom,
          title: reward.title,
          builtInTitles: builtIn,
        ),
      )
      .length;
}
