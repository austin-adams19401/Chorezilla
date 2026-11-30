const FREE_KIDS = 2;
const FREE_CUSTOM_CHORES = 3;
const FREE_CUSTOM_REWARDS = 3;

const DEFAULT_CHORE_TITLES = new Set([
  "Do the Dishes",
  "Load the Dishwasher",
  "Unload the Dishwasher",
  "Wipe Down Counters",
  "Wipe the Stove",
  "Clean the Microwave",
  "Set the Table",
  "Clear the Table",
  "Sweep the Floor",
  "Mop the Floor",
  "Vacuum",
  "Take Out the Trash",
  "Take Out the Recycling",
  "Start the Laundry",
  "Fold the Laundry",
  "Put Away Laundry",
  "Make Your Bed",
  "Clean Your Room",
  "Clean the Toilet",
  "Clean the Shower",
  "Clean the Bathroom Sink",
  "Wipe the Mirrors",
  "Water the Plants",
  "Mow the Lawn",
  "Rake Leaves",
  "Pull Weeds",
  "Feed the Dog",
  "Walk the Dog",
  "Clean the Litter Box",
  "Feed the Fish",
  "Feed the Cat",
  "Do Homework",
  "Read for 30 Minutes",
  "Pack Your Backpack",
  "Brush Your Teeth",
  "Take a Shower",
  "Brush Your Hair",
  "Get Dressed",
]);

const DEFAULT_REWARD_TITLES = new Set([
  "Candy",
  "Choose Dessert",
  "Ice Cream",
  "Bake Cookies Together",
  "Gas Station Treat",
  "Choose Dinner",
  "Pizza Night",
  "Bedtime Story",
  "Choose Car Music",
  "Extra Screen Time",
  "Stay Up 30 Minutes Late",
  "Skip a Chore",
  "Breakfast in Bed",
  "Build a Fort",
  "Park Trip",
  "Backyard Campfire",
  "Game Night",
  "Movie Night",
  "Pool or Splash Pad",
  "Bowling Trip",
  "Go to the Movies",
  "Go to Arcade",
  "Go to a Sports Game",
  "New Book",
  "New Toy",
  "New Video Game",
]);

/**
 * Built-in chores/rewards are not custom. A client-forged isCustom:false
 * still counts as custom when the title is not a built-in.
 * @param {object} data
 * @param {Set<string>} defaults
 * @return {boolean}
 */
function countsAsCustom(data, defaults) {
  const title = data && data.title;
  if (data && data.isCustom === false && defaults.has(title)) return false;
  return true;
}

/**
 * Kind stored on a join-code document. Missing kind is the legacy kid/QR code.
 * @param {object} data
 * @return {"parent"|"child"}
 */
function joinCodeKind(data) {
  return data && data.kind === "parent" ? "parent" : "child";
}

/**
 * @param {Array<{id: string, role?: string, active?: boolean, displayName?: string, name?: string, avatarKey?: string}>} members
 * @return {Array<{id: string, displayName: string, avatarKey: string|null}>}
 */
function previewKids(members) {
  return (members || [])
      .filter((member) => isKidRole(member.role) && member.active !== false)
      .map((member) => ({
        id: member.id,
        displayName: member.displayName || member.name || "Kid",
        avatarKey: member.avatarKey || null,
      }));
}

function isKidRole(role) {
  return role === "kid" || role === "child";
}

/**
 * A kid counts toward the free cap when role is child/kid and active is not
 * explicitly false. Missing `active` is active, matching the app.
 * @param {object|null|undefined} data
 * @return {boolean}
 */
function isActiveKid(data) {
  if (!data || typeof data !== "object") return false;
  if (!isKidRole(data.role)) return false;
  return data.active !== false;
}

/**
 * True only when this write is what made the member an active kid.
 * Already-active updates (XP, coins) and the revert to active:false are false,
 * so the revert write does not run the guard again.
 * @param {object|null|undefined} before null on create
 * @param {object|null|undefined} after null on delete
 * @return {boolean}
 */
function newlyActiveKid(before, after) {
  if (!isActiveKid(after)) return false;
  return !isActiveKid(before);
}

/**
 * XP on a member doc. Missing or non-numeric counts as none.
 * @param {object|null|undefined} data
 * @return {number}
 */
function memberXp(data) {
  const xp = Number(data && data.xp);
  if (!Number.isFinite(xp) || xp <= 0) return 0;
  return xp;
}

/**
 * What the kid-limit guard should do for one member write.
 *
 * Call only after a transactional recount. [activeKidCount] includes this
 * member when they are currently an active kid. Two activations that both
 * see a count over the cap each return an action; after the first commit the
 * recount sees the lower count and the second returns "noop" when a free
 * slot is left.
 *
 * Brand-new over-limit kids with no XP are deleted. A brand-new doc that
 * already has XP, and every existing doc, is set back to active:false so a
 * profile is not deleted. "noop" covers premium families, writes that do not
 * newly activate a kid, and families still within [freeKids].
 *
 * @param {object|null|undefined} before
 * @param {object|null|undefined} after
 * @param {number} activeKidCount
 * @param {boolean} premium
 * @param {number=} freeKids
 * @return {"noop"|"delete"|"deactivate"}
 */
function kidLimitAction(before, after, activeKidCount, premium, freeKids) {
  const cap = freeKids == null ? FREE_KIDS : freeKids;
  if (!newlyActiveKid(before, after)) return "noop";
  if (premium) return "noop";
  const count = Number(activeKidCount);
  if (!Number.isFinite(count) || count <= cap) return "noop";
  const brandNew = before == null;
  if (brandNew && memberXp(after) <= 0) return "delete";
  return "deactivate";
}

/**
 * @param {string|null|undefined} existingUid
 * @param {string} callerUid
 * @return {"taken"|"claim"|"same"}
 */
function kidProfileClaim(existingUid, callerUid) {
  if (existingUid && existingUid !== callerUid) return "taken";
  if (!existingUid) return "claim";
  return "same";
}

/**
 * A parent invite must not promote a login that already has a kid profile.
 * @param {string|null|undefined} existingRole
 * @return {"create"|"already-parent"|"blocked"}
 */
function parentJoinDecision(existingRole) {
  if (!existingRole) return "create";
  if (isKidRole(existingRole)) return "blocked";
  return "already-parent";
}

module.exports = {
  FREE_KIDS,
  FREE_CUSTOM_CHORES,
  FREE_CUSTOM_REWARDS,
  DEFAULT_CHORE_TITLES,
  DEFAULT_REWARD_TITLES,
  countsAsCustom,
  isKidRole,
  isActiveKid,
  newlyActiveKid,
  kidLimitAction,
  joinCodeKind,
  previewKids,
  kidProfileClaim,
  parentJoinDecision,
};
