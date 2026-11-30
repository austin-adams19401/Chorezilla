import 'package:chorezilla/models/family.dart';

class Award {        
  final int xp;  
  final int coins;      

  const Award({         
    required this.xp,
    required this.coins,
  });
}

Award calcAwards({required int difficulty, required FamilySettings settings}) {
  if (difficulty == 0) return const Award(xp: 0, coins: 0);
  final safeDifficulty = difficulty.clamp(1, 5);
  final xp =
      settings.difficultyToXP[safeDifficulty] ??
      (safeDifficulty * 10);
  final coins = (xp * settings.coinPerPoint).round();

  return Award(xp: xp, coins: coins);
}

/// Coins to subtract when a parent undoes a completed assignment.
///
/// The amount that was actually granted is [storedCoinAward] on the
/// assignment (`coinAward`). Undo must reverse that, even if the family's
/// coin-per-point rate has changed since. A stored 0 is real and is reversed
/// as 0.
///
/// Documents written before `coinAward` existed omit the field. Approved
/// chores on those docs fall back to `xp * coinPerPoint`, which is what undo
/// used to subtract. Self-completed chores on those docs granted 0 coins
/// (`coinAward` missing was treated as 0), so they still reverse 0.
int coinsToRevertOnUndo({
  required Object? storedCoinAward,
  required bool requiresApproval,
  required int xp,
  required double coinPerPoint,
}) {
  if (storedCoinAward is num) return storedCoinAward.toInt();
  if (!requiresApproval) return 0;
  return (xp * coinPerPoint).round();
}
