-- Original_BG_Experience_System :: party-based experience redistribution
--
-- The experience system from apcs_RestSystem (Shared/ExperienceRedistribution.lua),
-- copied here so it can be installed on its own. Behavior is the same.
-- Do not load this together with apcs_RestSystem: both correct the same
-- Experience changes, and the two corrections would stack.
--
-- Implements the design agreed in Commoner_Design_Spec.md section 13:
--   1. Vanilla's continuous "keep every recruited companion in lockstep
--      with Tav's level" auto-sync is blocked. A character who is not
--      currently ALIVE and in the active party gains no experience at all,
--      no matter what vanilla tries to give them -- their progress freezes
--      the moment they leave the party or die, and only resumes once
--      they're back and alive. EXCEPTION, per your explicit follow-up: the
--      very FIRST time a given character ever joins the party, the normal
--      vanilla catch-up-to-Tav's-level IS allowed through untouched --
--      only every subsequent leave/rejoin after that first recruitment is
--      blocked. See FIRST-RECRUITMENT EXCEPTION below.
--   2. Combat kills: each present, eligible character already receives
--      their own full, undivided, level-scaled award from the
--      ExperienceRewards table (confirmed via EasyCheat's own
--      PlayerLevel.ChangeExpAndLevelSafely -- vanilla does NOT pool and
--      split combat XP, every present character gets their own
--      independent grant). That grant is now capped by a per-tier
--      divisor: Boss uncapped (every member gets the full amount no
--      matter the party size), Miniboss capped at 2, Elite at 3,
--      Combatant at 4, Pack always divided by the true number of living
--      party members present (never capped).
--   3. Quest / story / discovery rewards (anything non-combat that matches
--      a known quest tier -- see QUEST_TIER_VALUES below): the raw amount
--      is multiplied by QUEST_XP_MULTIPLIER (4) and then split evenly
--      across every currently alive, in-party member -- not scaled by
--      individual level, not tier-capped. The x4 constant is deliberate,
--      not arbitrary: at the game's base party size of 4, x4-then-
--      divide-by-4 nets out to exactly vanilla's normal per-person amount
--      (e.g. a 60 XP discovery stays 60 each for a 4-person party); a
--      smaller party gets MORE than vanilla per person (240/2 = 120 each
--      for a duo), and a larger party gets LESS (240/6 = 40 each for six).
--      This replaced an earlier x2 version that wrongly left a 4-person
--      party worse off than vanilla for every quest/discovery reward --
--      see your own correction after the first live test below.
--
-- DEPENDS ON Public/Original_BG_Experience_System/Levelmaps/ExperienceRewards.lsx,
-- which the game loads with this mod, for the actual in-game combat/quest XP
-- values this file's tier-matching logic assumes -- see the COMBAT TIER
-- VALUES section below for why that data is ALSO duplicated here in Lua,
-- and the risk that duplication carries.
--
-- ARCHITECTURE / KNOWN LIMITATIONS (read before touching the correction
-- logic -- this system touches save-game character progression, which is
-- much higher-stakes than a scroll-casting DC roll):
--   1. NO STORY COMPILER, same constraint as the rest of this mod. Vanilla's
--      auto-level/auto-sync behavior cannot be intercepted or cancelled at
--      its source -- there is no Lua hook that fires BEFORE it happens.
--      Instead this file lets it happen, observes the result via
--      Ext.Entity.OnChange("Experience", ...), and corrects it after the
--      fact -- the same "can't prevent it, undo it" technique already
--      proven in ScrollSystem.lua's Wizard-scribing handler. Concretely:
--      Osi.AddExplorationExperience(character, delta) -- a real, confirmed
--      Osiris call (verified via EasyCheat's own GiveExperience cheat,
--      Shared/Classes/CheatDefinitions.lua) -- is used to apply whatever
--      correction (positive or negative) turns "what vanilla just granted"
--      into "what our rules say this character should actually get."
--   2. PARTY / ALIVE DETECTION is copied verbatim from this mod's OWN
--      already-proven RestCore.lua (IsTrackedPartyMember / CanProcessFood):
--      a character counts as a trackable party member if
--      Osi.IsCharacter==1, Osi.IsSummon==0, and either
--      Osi.IsPartyMember(character,1)==1 or Osi.IsPlayer(character)==1;
--      the candidate pool is enumerated the same way RestCore.lua's
--      ForEachTrackedActivePartyMember does, via Osi.DB_Players,
--      Osi.DB_Origins, and Osi.DB_PartOfTheTeam. "Alive" is Osi.IsDead==0
--      -- per your explicit call, Downed still counts as alive for XP
--      purposes; only actually Dead excludes someone.
--   3. COMBAT vs. QUEST DETECTION is a heuristic, not a certainty -- flagged
--      to you directly before building this, and you accepted the
--      trade-off. Osi.IsInCombat(character) (confirmed real, already used
--      in this mod's own RestCore.lua) is checked at the moment the
--      Experience change is observed; a short grace window (currently 4
--      real seconds, tracked via Ext.Utils.MonotonicTime the same way
--      ScrollSystem.lua's setTimer does) refreshed on every
--      "CombatRoundStarted" (confirmed real, already used in this mod's
--      own Stress.lua) keeps a kill that lands right as combat state
--      flips from being misclassified as a quest reward. Anything outside
--      combat and outside that grace window is treated as quest/story XP.
--   4. THE BIGGEST UNVERIFIED ASSUMPTION: quest/story XP is assumed to
--      reach every present, eligible character independently, the same
--      confirmed way combat XP does (each character already gets their
--      own full, level-scaled grant, not a single grant that vanilla then
--      propagates). If that assumption is wrong -- if only ONE character
--      (say, whoever is in the dialogue) actually receives a quest XP
--      grant and vanilla's roster-sync is what spreads it to everyone
--      else -- then this file's per-character correction formula still
--      corrects that one character's own share correctly, but does NOT
--      separately grant the quest-multiplier-and-split share to every OTHER eligible
--      party member, since it never observes a grant event for them. This
--      needs an actual in-game quest completion to verify. If it turns
--      out wrong, the fix is a second code path that explicitly grants
--      the computed per-person share to every other eligible member when
--      a quest-XP event fires, rather than relying on each of them
--      generating their own independent OnChange event.
--      UPDATE (added alongside the first-recruitment exception below): to
--      close a real gap identified while designing that exception, a
--      non-combat XP jump is no longer automatically assumed to be quest
--      XP. It's now matched against QUEST_TIER_VALUES -- the other 17
--      non-combat tiers from Sandi's own data (RecruitCompanion,
--      CloseMain, ProgressMain, BackgroundGoal, and so on) -- the same way
--      a combat grant is matched against the 5 combat tiers. Only a jump
--      that actually matches one of those 17 known values at the
--      character's level gets the quest-multiplier-and-split treatment
--      (matchQuestTier below); an out-of-combat jump that matches NONE of
--      them is treated as an unrecognized jump (most likely vanilla's
--      roster-sync trying to catch an ineligible companion back up to
--      Tav's level on a routine rejoin, not a real quest reward) and is
--      blocked outright, same as any other ineligible gain. This is still
--      a heuristic, not a certainty -- a real quest reward from a modded
--      quest whose amount happens to match none of Sandi's 17 values would
--      currently be blocked too -- so it needs the same in-game
--      verification as the paragraph above.
--   5. LEVELS ABOVE 12: Sandi's ExperienceRewards table (ported into
--      Public/Original_BG_Experience_System/Levelmaps/ExperienceRewards.lsx) only
--      defines Level1 through Level12 for every tier, same as vanilla --
--      it was never extended for Expansion's level-20 curve. Above level
--      12, this file's tier-matching clamps to the Level12 value (assumed
--      fallback behavior, NOT confirmed against how the live game
--      actually resolves an out-of-range level lookup). This is a real
--      gap for anyone leveling past 12 with Expansion installed; extending
--      the table with your own values for levels 13-20 is a clean
--      follow-up once you've decided what those should be.
--   6. THE COMBAT TIER VALUES TABLE BELOW IS DUPLICATE DATA. The LSX file
--      is what the game engine actually reads to compute a raw grant;
--      this Lua table is what this file reads to figure out, after the
--      fact, WHICH tier a raw grant came from (by matching the amount
--      against a character's own level row -- see matchCombatTier).
--      If you ever retune the LSX values, this table has to be updated to
--      match by hand, or tier-matching will silently misidentify kills.
--   7. UNDOING A LEVEL-UP: a negative correction can leave
--      Experience.CurrentLevelExperience below zero if it crosses a level
--      boundary (e.g. clawing back a multi-level roster-sync jump for a
--      companion who's been out of the party a long time). Ported
--      directly from EasyCheat's own CheatUtils.lua
--      PlayerLevel.ChangeExpAndLevelSafely correction branch, generalized
--      into a loop (their version only walks down one level per call) --
--      see walkAvailableLevelDown below.
--   8. REENTRANCY: applying our own correction via
--      Osi.AddExplorationExperience fires ANOTHER Experience OnChange
--      event. This file updates its own "last known" snapshot for a
--      character to the CORRECTED (post-fix) values before that second
--      event can arrive, so the follow-up event sees (approximately) zero
--      further delta and does nothing. A small epsilon tolerance absorbs
--      rounding noise so this doesn't oscillate.
--   9. FIRST-RECRUITMENT EXCEPTION (added per your explicit follow-up,
--      after the rest of this system was already built and delivered):
--      the very first time the confirmed real "CharacterJoinedParty"
--      Osiris event (arity 1, "after" -- already used elsewhere in this
--      project, e.g. Expansion's own BootstrapServer.lua) ever fires for a
--      given character, tracked permanently via
--      PersistentVars.apcs_XP_FirstRecruitDone[characterGuid], a short
--      grace window opens (FIRST_RECRUIT_GRACE_MS, currently 10 real
--      seconds, tracked via Ext.Utils.MonotonicTime the same way the
--      combat grace window is) during which correctExperienceChange skips
--      ALL of its normal logic for that character and lets whatever raw
--      Experience gain vanilla applies through completely untouched --
--      this is what actually allows vanilla's natural
--      catch-up-to-Tav's-level to happen on a companion's first-ever
--      recruitment, exactly as you asked. Because the
--      apcs_XP_FirstRecruitDone flag is set permanently the first time it
--      fires and checked before the grace window is ever opened, every
--      LATER CharacterJoinedParty for that same character -- i.e. every
--      subsequent leave/rejoin -- is a no-op against an already-true flag,
--      so no further bypass window opens for them again and the normal
--      alive+in-party blocking rules apply from then on, matching your
--      "only the first time" instruction exactly.
--      CAVEAT for an ongoing save this mod is installed into mid-
--      playthrough: a companion already recruited before this mod was
--      ever active won't get a fresh CharacterJoinedParty fire just from
--      the mod loading (they're already in the party; nothing rejoins
--      them), so their flag stays unset. The NEXT time that companion
--      happens to leave and rejoin your party, they'd be incorrectly
--      treated as a brand-new first recruitment and get a free, uncorrected
--      catch-up they don't actually deserve. The obg_xp_mark_recruited
--      console command (see below, near the end of this file) lets you
--      manually pre-mark any companion already recruited in your existing
--      save so this doesn't happen -- run it once per existing companion
--      after installing this update, before you next shuffle your party.
--  10. FROZEN PROGRESS FOR CAMPED COMPANIONS (bug fix: "camping a companion
--      and re-adding them later wipes their current-level XP progress").
--      The original design only ever tracked TotalExperience and only ever
--      reacted to a GAIN: any change that was not a gain (rawDelta <= 0)
--      was accepted as the new baseline, and a gain on a camped companion
--      was clawed back with a negative Osi.AddExplorationExperience, which
--      restores the total but gives no guarantee about
--      CurrentLevelExperience. So whatever reset a companion's in-level
--      progress across a camp trip was either invisible to this file (a
--      reset is a loss, not a gain) or caused by its own claw-back. Now the
--      exact progress a companion had at the moment they left the party
--      (TotalExperience, CurrentLevelExperience, NextLevelExperience,
--      AvailableLevel) is stored in PersistentVars.apcs_XP_Frozen and
--      written straight back whenever it drifts in EITHER direction while
--      they are out of the party, and again for REJOIN_RESTORE_MS after
--      they come back. See FROZEN PROGRESS below.

local LOG_PREFIX = "[OBG_XP] "

local function log(message)
    local text = LOG_PREFIX .. tostring(message)
    if Ext ~= nil and Ext.Utils ~= nil and Ext.Utils.Print ~= nil then
        Ext.Utils.Print(text)
    elseif print ~= nil then
        print(text)
    end
end

local function runSafely(context, callback)
    local traceback = debug ~= nil and debug.traceback or function(err) return err end
    local ok, err = xpcall(callback, traceback)
    if not ok then
        log(context .. " failed: " .. tostring(err))
    end
end

local function registerOsirisListener(eventName, arity, timing, callback)
    if Ext == nil or Ext.Osiris == nil or Ext.Osiris.RegisterListener == nil then
        return
    end
    Ext.Osiris.RegisterListener(eventName, arity, timing, function(...)
        local args = {...}
        runSafely(eventName, function() callback(table.unpack(args)) end)
    end)
end

--============================================================================
-- PARTY / ALIVE TRACKING -- copied verbatim (not re-derived) from this
-- mod's own proven RestCore.lua IsTrackedPartyMember / CanProcessFood /
-- ForEachTrackedActivePartyMember. See header note 2.
--============================================================================

local function isTrackedPartyMember(character)
    return Osi.IsCharacter(character) == 1
        and Osi.IsSummon(character) == 0
        and (Osi.IsPartyMember(character, 1) == 1 or Osi.IsPlayer(character) == 1)
end

local function isAliveForXP(character)
    -- Downed still counts as alive for XP purposes per your explicit call;
    -- only actually Dead excludes someone.
    return Osi.IsDead(character) == 0
end

local function isEligibleForXP(character)
    return isTrackedPartyMember(character) and isAliveForXP(character)
end

local function getLivingPartyMembers()
    local candidates = {}
    for _, entry in pairs(Osi.DB_Players:Get(nil) or {}) do candidates[entry[1]] = true end
    for _, entry in pairs(Osi.DB_Origins:Get(nil) or {}) do candidates[entry[1]] = true end
    for _, entry in pairs(Osi.DB_PartOfTheTeam:Get(nil) or {}) do candidates[entry[1]] = true end

    local members = {}
    for character, _ in pairs(candidates) do
        if isEligibleForXP(character) then
            table.insert(members, character)
        end
    end
    return members
end

--============================================================================
-- COMBAT-STATE DETECTION (header note 3). Osi.IsInCombat is the primary
-- signal; a short grace window refreshed on every CombatRoundStarted
-- covers a kill landing right as combat state flips off.
--============================================================================

local COMBAT_GRACE_MS = 4000

local combatGraceUntil = {} -- character -> MonotonicTime() deadline

registerOsirisListener("CombatRoundStarted", 2, "after", function(character, _)
    combatGraceUntil[character] = Ext.Utils.MonotonicTime() + COMBAT_GRACE_MS
end)

local function isCombatXPFor(character)
    if Osi.IsInCombat(character) == 1 then
        return true
    end
    local deadline = combatGraceUntil[character]
    return deadline ~= nil and Ext.Utils.MonotonicTime() < deadline
end

--============================================================================
-- LEVEL CURVE -- read live from whatever mod supplies it (vanilla's 12
-- levels, or Expansion's 20), rather than hardcoding it. Ported from
-- EasyCheat's own PlayerLevel.GetLevelTable (Shared/Helpers/CheatUtils.lua).
--============================================================================

local function getLevelXpTable()
    local t = {}
    local statsManager = Ext.Stats.GetStatsManager()
    for i = 1, 1000, 1 do
        local xp = statsManager.ExtraData["Level" .. i]
        if xp ~= nil then
            t[i] = xp
        else
            break
        end
    end
    return t
end

--============================================================================
-- COMBAT TIER VALUES + DIVISOR CAPS (header notes 5 and 6). Ported
-- verbatim from Sandi's XP Redistribution / this mod's own
-- Public/Original_BG_Experience_System/Levelmaps/ExperienceRewards.lsx -- KEEP IN SYNC
-- WITH THAT FILE BY HAND if the values are ever retuned.
--============================================================================

local COMBAT_TIER_VALUES = {
    Pack      = {2, 3, 5, 10, 20, 25, 30, 38, 55, 68, 85, 105},
    Combatant = {5, 8, 10, 20, 38, 45, 55, 70, 100, 125, 160, 200},
    Elite     = {8, 13, 20, 38, 45, 75, 90, 110, 158, 200, 255, 320},
    Miniboss  = {10, 20, 25, 50, 75, 115, 140, 175, 250, 320, 400, 500},
    Boss      = {15, 38, 50, 75, 125, 160, 200, 250, 350, 438, 560, 700},
}

-- Boss is deliberately uncapped (divisor 1 -- every member gets the full
-- tier amount no matter how large the party is). Pack is deliberately
-- uncapped the OTHER direction (math.huge -- always divided by the true
-- living headcount, never capped, so a big party fully dilutes trash
-- kills). Miniboss/Elite/Combatant are the tiered floors from your design.
local COMBAT_TIER_DIVISOR_CAP = {
    Boss = 1,
    Miniboss = 2,
    Elite = 3,
    Combatant = 4,
    Pack = math.huge,
}

-- Order matters only for tie-breaking on an exact match against multiple
-- tiers, which shouldn't happen (Sandi's five combat tiers never collide
-- in value at any level 1-12), but Boss-first means an accidental
-- collision resolves toward the more generous (less-capped) tier rather
-- than the harsher one.
local COMBAT_TIER_ORDER = {"Boss", "Miniboss", "Elite", "Combatant", "Pack"}

-- Given the raw amount a character was just granted and their own current
-- level, find which of the 5 combat tiers produced it. Clamps to the
-- Level12 column above level 12 (header note 5). Returns nil if nothing
-- matches closely enough to trust (falls back to "no cap" -- see caller).
local function matchCombatTier(rawAmount, level)
    local idx = math.max(1, math.min(12, math.floor(level or 1)))
    local bestTier, bestDiff = nil, nil
    for _, tierName in ipairs(COMBAT_TIER_ORDER) do
        local value = COMBAT_TIER_VALUES[tierName][idx]
        if value ~= nil then
            local diff = math.abs(value - rawAmount)
            if diff == 0 then
                return tierName
            end
            if bestDiff == nil or diff < bestDiff then
                bestTier, bestDiff = tierName, diff
            end
        end
    end
    -- Allow a small tolerance for rounding (e.g. a modifier elsewhere
    -- nudging the raw grant by a point or two) before giving up entirely.
    if bestDiff ~= nil and bestDiff <= 2 then
        return bestTier
    end
    return nil
end

--============================================================================
-- QUEST TIER VALUES (header notes 4-update and 6). The other 17 non-combat
-- tiers from Sandi's own Public/.../Levelmaps/ExperienceRewards.lsx (same
-- source, same UUIDs, ported the same way as COMBAT_TIER_VALUES above --
-- see that section's header for why this is duplicate data and the risk
-- that carries). Two tiers (RecruitCompanion, RecruitCompanion_Shadowheart)
-- only define values through Level6 in Sandi's own source data -- that's
-- not a mistake here, it's copied verbatim; matchQuestTier below already
-- skips a nil entry the same way matchCombatTier does.
--============================================================================

-- Header note 3: multiplier applied to a recognized quest/story/discovery
-- grant before splitting across the living party. Chosen so a full
-- base-game party of 4 nets out to exactly vanilla's normal per-person
-- amount (x4, /4 living members = x1); a smaller party ends up ahead of
-- vanilla per person, a larger one ends up behind -- your own explicit
-- correction after the first live test of the earlier x2 version, which
-- left a 4-person party worse off than vanilla for every quest/discovery
-- reward.
local QUEST_XP_MULTIPLIER = 4

local QUEST_TIER_VALUES = {
    CombatcloseBooster           = {3, 3, 3, 3, 5, 5, 5, 5, 5, 5, 5, 5},
    CombatCloseMajor             = {3, 5, 5, 5, 10, 13, 15, 18, 20, 23, 25, 30},
    CombatcloseMain              = {8, 15, 15, 15, 30, 35, 40, 55, 80, 100, 125, 150},
    BypassedCombatMedium         = {15, 25, 35, 50, 100, 120, 145, 180, 263, 200, 250, 320},
    BackgroundGoal               = {45, 60, 75, 90, 150, 180, 225, 285, 405, 510, 660, 825},
    Small                        = {8, 15, 45, 60, 120, 143, 173, 225, 315, 390, 495, 630},
    Medium                       = {15, 30, 90, 113, 225, 270, 315, 413, 600, 750, 945, 1170},
    Big                          = {23, 45, 135, 180, 360, 420, 450, 555, 795, 990, 1275, 1500},
    ProgressMain                 = {15, 30, 90, 180, 360, 435, 525, 675, 960, 1200, 1500, 1920},
    CloseMain                    = {150, 150, 225, 300, 600, 720, 870, 1080, 1575, 1950, 2520, 3000},
    CloseBoosterEasy             = {8, 15, 23, 38, 53, 60, 75, 98, 135, 165, 210, 263},
    ProgressBooster              = {8, 15, 23, 30, 45, 53, 68, 83, 98, 113, 128, 143},
    CloseBoosterHard             = {8, 23, 53, 75, 120, 143, 173, 218, 300, 375, 480, 600},
    ProgressMajor                = {8, 15, 23, 30, 45, 53, 68, 83, 98, 113, 128, 143},
    CloseMajor                   = {30, 45, 68, 90, 180, 218, 263, 338, 480, 600, 750, 960},
    RecruitCompanion              = {15, 15, 15, 15, 15, 15},
    RecruitCompanion_Shadowheart  = {15, 15, 15, 15, 15, 15},
}

local QUEST_TIER_ORDER = {
    "CombatcloseBooster", "CombatCloseMajor", "CombatcloseMain",
    "BypassedCombatMedium", "BackgroundGoal", "Small", "Medium", "Big",
    "ProgressMain", "CloseMain", "CloseBoosterEasy", "ProgressBooster",
    "CloseBoosterHard", "ProgressMajor", "CloseMajor", "RecruitCompanion",
    "RecruitCompanion_Shadowheart",
}

-- Same technique as matchCombatTier, over the 17 non-combat tiers instead
-- of the 5 combat ones. Used only to CLASSIFY a non-combat jump as
-- recognized quest/story XP or not -- unlike matchCombatTier, the specific
-- tier name that matched isn't otherwise used (quest XP isn't divisor-
-- capped by tier, only multiplied-and-split), so a same-value collision
-- between two quest tiers (ProgressBooster and ProgressMajor happen to be
-- identical at every level in Sandi's own data) is harmless here.
local function matchQuestTier(rawAmount, level)
    local idx = math.max(1, math.min(12, math.floor(level or 1)))
    local bestTier, bestDiff = nil, nil
    for _, tierName in ipairs(QUEST_TIER_ORDER) do
        local value = QUEST_TIER_VALUES[tierName][idx]
        if value ~= nil then
            local diff = math.abs(value - rawAmount)
            if diff == 0 then
                return tierName
            end
            if bestDiff == nil or diff < bestDiff then
                bestTier, bestDiff = tierName, diff
            end
        end
    end
    if bestDiff ~= nil and bestDiff <= 2 then
        return bestTier
    end
    return nil
end

--============================================================================
-- PERSISTENT "LAST KNOWN" SNAPSHOT -- what we expect a character's
-- Experience fields to read as, used both to compute the raw delta on the
-- next change and (header note 8) to absorb our own correction's follow-up
-- OnChange event without re-correcting it.
--============================================================================

local function ensurePersistentVars()
    PersistentVars.apcs_XP_LastKnown = PersistentVars.apcs_XP_LastKnown or {}
end

local function snapshotExperience(entity)
    return {
        Total = entity.Experience.TotalExperience,
        Current = entity.Experience.CurrentLevelExperience,
        Next = entity.Experience.NextLevelExperience,
        AvailableLevel = entity.AvailableLevel.Level,
    }
end

local function recordLastKnown(characterGuid, snapshot)
    ensurePersistentVars()
    PersistentVars.apcs_XP_LastKnown[characterGuid] = snapshot
end

--============================================================================
-- FIRST-RECRUITMENT EXCEPTION (header note 9). The very first time a given
-- character ever joins the party, vanilla's natural catch-up-to-Tav's-level
-- is allowed through completely uncorrected; every later rejoin is blocked
-- as normal. See header note 9 for the full reasoning and the ongoing-save
-- caveat that obg_xp_mark_recruited (near the end of this file) exists for.
--============================================================================

local FIRST_RECRUIT_GRACE_MS = 10000

local firstRecruitGraceUntil = {} -- character -> MonotonicTime() deadline

local function ensureFirstRecruitVars()
    PersistentVars.apcs_XP_FirstRecruitDone = PersistentVars.apcs_XP_FirstRecruitDone or {}
end

local function isFirstRecruitBypassFor(character)
    local deadline = firstRecruitGraceUntil[character]
    return deadline ~= nil and Ext.Utils.MonotonicTime() < deadline
end

registerOsirisListener("CharacterJoinedParty", 1, "after", function(character)
    ensureFirstRecruitVars()
    if PersistentVars.apcs_XP_FirstRecruitDone[character] then
        -- Not this character's first time -- a routine leave/rejoin, no
        -- bypass window opens, the normal blocking rules apply.
        return
    end
    PersistentVars.apcs_XP_FirstRecruitDone[character] = true
    firstRecruitGraceUntil[character] = Ext.Utils.MonotonicTime() + FIRST_RECRUIT_GRACE_MS
    log("first-ever recruitment detected for " .. tostring(character)
        .. " -- vanilla's catch-up-to-Tav's-level will be allowed through uncorrected for "
        .. tostring(FIRST_RECRUIT_GRACE_MS) .. "ms")
end)

-- Console command for the ongoing-save caveat in header note 9: manually
-- mark a character as having already had their first-recruit catch-up, so
-- a companion recruited before this mod was ever active doesn't get an
-- undeserved free catch-up the next time they happen to leave and rejoin.
-- Usage: obg_xp_mark_recruited <characterGuid>
Ext.RegisterConsoleCommand("obg_xp_mark_recruited", function(_, characterGuidArg)
    if characterGuidArg == nil or characterGuidArg == "" then
        log("obg_xp_mark_recruited: usage: obg_xp_mark_recruited <characterGuid>")
        return
    end
    ensureFirstRecruitVars()
    PersistentVars.apcs_XP_FirstRecruitDone[characterGuidArg] = true
    firstRecruitGraceUntil[characterGuidArg] = nil
    log("obg_xp_mark_recruited: marked " .. tostring(characterGuidArg)
        .. " as already having had their first-recruit catch-up; no bypass window will open for them going forward")
end)

--============================================================================
-- FROZEN PROGRESS FOR CAMPED COMPANIONS (header note 10). A companion who
-- leaves the party has their exact progress stored; it is put back
-- whenever anything moves it while they are away, and once more over a
-- short window after they rejoin. Progress is restored by writing the
-- stored values directly, not by a negative XP grant, so the in-level
-- amount comes back exactly as it was.
--============================================================================

local REJOIN_RESTORE_MS = 5000

local rejoinRestoreUntil = {} -- characterGuid -> MonotonicTime() deadline

-- Osiris hands characters over as "Name_<guid>"; the Experience listener
-- identifies them by bare guid. Everything in this section is keyed by the
-- bare guid.
local function toGuid(character)
    local text = tostring(character or "")
    if #text > 36 then
        return string.sub(text, -36)
    end
    return text
end

local function ensureFrozenVars()
    PersistentVars.apcs_XP_Frozen = PersistentVars.apcs_XP_Frozen or {}
end

local function getProgressEntity(characterGuid)
    local entity = Ext.Entity.Get(characterGuid)
    if entity == nil or entity.Experience == nil or entity.AvailableLevel == nil then
        return nil
    end
    return entity
end

local function isInActiveParty(characterGuid)
    return Osi.IsPartyMember(characterGuid, 1) == 1
end

local function freezeProgress(characterGuid, reason)
    ensureFrozenVars()
    if PersistentVars.apcs_XP_Frozen[characterGuid] ~= nil then return end
    local entity = getProgressEntity(characterGuid)
    if entity == nil then return end
    local snapshot = snapshotExperience(entity)
    PersistentVars.apcs_XP_Frozen[characterGuid] = snapshot
    log(string.format("%s: progress frozen (%s) at level %s, %s XP into the level, %s total",
        tostring(characterGuid), tostring(reason), tostring(snapshot.AvailableLevel),
        tostring(snapshot.Current), tostring(snapshot.Total)))
end

-- Writes the frozen values back if the live ones have drifted. Returns
-- true if anything had to be changed.
local function restoreFrozenProgress(entity, characterGuid, frozen, reason)
    local experience = entity.Experience
    if experience.TotalExperience == frozen.Total
        and experience.CurrentLevelExperience == frozen.Current
        and entity.AvailableLevel.Level == frozen.AvailableLevel then
        return false
    end

    -- The character has really levelled past the stored level (their
    -- actual class level is above it). Writing the old values back would
    -- undo that, so adopt what they have now instead.
    local actualLevel = entity.EocLevel ~= nil and tonumber(entity.EocLevel.Level) or nil
    if actualLevel ~= nil and actualLevel > frozen.AvailableLevel then
        local snapshot = snapshotExperience(entity)
        PersistentVars.apcs_XP_Frozen[characterGuid] = snapshot
        recordLastKnown(characterGuid, snapshot)
        log(string.format("%s: frozen progress is older than their actual level %s -- re-frozen at current values",
            tostring(characterGuid), tostring(actualLevel)))
        return false
    end

    log(string.format("%s: restoring frozen progress (%s): level %s -> %s, in-level XP %s -> %s, total %s -> %s",
        tostring(characterGuid), tostring(reason),
        tostring(entity.AvailableLevel.Level), tostring(frozen.AvailableLevel),
        tostring(experience.CurrentLevelExperience), tostring(frozen.Current),
        tostring(experience.TotalExperience), tostring(frozen.Total)))

    experience.TotalExperience = frozen.Total
    experience.CurrentLevelExperience = frozen.Current
    if frozen.Next ~= nil then
        experience.NextLevelExperience = frozen.Next
    end
    entity.AvailableLevel.Level = frozen.AvailableLevel
    entity:Replicate("Experience")
    pcall(function() entity:Replicate("AvailableLevel") end)

    recordLastKnown(characterGuid, {
        Total = frozen.Total,
        Current = frozen.Current,
        Next = frozen.Next,
        AvailableLevel = frozen.AvailableLevel,
    })
    return true
end

local function releaseFrozenProgress(characterGuid, frozen)
    ensureFrozenVars()
    PersistentVars.apcs_XP_Frozen[characterGuid] = nil
    rejoinRestoreUntil[characterGuid] = nil
    -- Whatever they earn from here on is measured from the restored total.
    recordLastKnown(characterGuid, {
        Total = frozen.Total,
        Current = frozen.Current,
        Next = frozen.Next,
        AvailableLevel = frozen.AvailableLevel,
    })
end

local function recheckFrozenProgress(characterGuid, reason, releaseAfter)
    runSafely("recheckFrozenProgress", function()
        ensureFrozenVars()
        local frozen = PersistentVars.apcs_XP_Frozen[characterGuid]
        if frozen == nil then return end
        local entity = getProgressEntity(characterGuid)
        if entity ~= nil then
            restoreFrozenProgress(entity, characterGuid, frozen, reason)
        end
        if releaseAfter and isInActiveParty(characterGuid) then
            frozen = PersistentVars.apcs_XP_Frozen[characterGuid] or frozen
            releaseFrozenProgress(characterGuid, frozen)
        end
    end)
end

-- Starts (or restarts) the short period after a rejoin during which the
-- frozen values are still enforced, then lets go at the end of it.
local function openRejoinWindow(characterGuid, reason)
    local deadline = Ext.Utils.MonotonicTime() + REJOIN_RESTORE_MS
    rejoinRestoreUntil[characterGuid] = deadline
    recheckFrozenProgress(characterGuid, reason, false)
    if Ext.Timer ~= nil and Ext.Timer.WaitFor ~= nil then
        Ext.Timer.WaitFor(500, function() recheckFrozenProgress(characterGuid, reason .. " +0.5s", false) end)
        Ext.Timer.WaitFor(2000, function() recheckFrozenProgress(characterGuid, reason .. " +2s", false) end)
        Ext.Timer.WaitFor(REJOIN_RESTORE_MS, function()
            -- Only let go if this is still the same window (they have not
            -- been sent back to camp and re-added in the meantime).
            if rejoinRestoreUntil[characterGuid] == deadline and isInActiveParty(characterGuid) then
                recheckFrozenProgress(characterGuid, "rejoin window closing", true)
            end
        end)
    end
end

-- Called from correctExperienceChange for every Experience change. Returns
-- true if the change was fully dealt with here.
local function handleFrozenProgress(entity, characterGuid)
    ensureFrozenVars()
    local frozen = PersistentVars.apcs_XP_Frozen[characterGuid]
    if frozen == nil then return false end

    if not isInActiveParty(characterGuid) then
        restoreFrozenProgress(entity, characterGuid, frozen, "out of party")
        return true
    end

    local deadline = rejoinRestoreUntil[characterGuid]
    if deadline == nil then
        -- In the party with frozen progress but no window running: the
        -- game changed their XP before announcing the rejoin (or the save
        -- was reloaded mid-window). Treat this as the rejoin.
        openRejoinWindow(characterGuid, "rejoined party (XP changed first)")
        return true
    end
    if Ext.Utils.MonotonicTime() < deadline then
        restoreFrozenProgress(entity, characterGuid, frozen, "just rejoined")
        return true
    end

    -- Window over. A total BELOW the frozen one is never legitimate
    -- (spending a level-up does not lower it), so put it back one last
    -- time before letting go.
    local lost = entity.Experience.TotalExperience < frozen.Total
    if lost then
        restoreFrozenProgress(entity, characterGuid, frozen, "late loss after rejoin")
        frozen = PersistentVars.apcs_XP_Frozen[characterGuid] or frozen
    end
    releaseFrozenProgress(characterGuid, frozen)
    return lost
end

registerOsirisListener("CharacterLeftParty", 1, "after", function(character)
    if Osi.IsCharacter(character) ~= 1 or Osi.IsSummon(character) == 1 then return end
    local characterGuid = toGuid(character)
    rejoinRestoreUntil[characterGuid] = nil
    freezeProgress(characterGuid, "left party")
end)

registerOsirisListener("CharacterJoinedParty", 1, "after", function(character)
    local characterGuid = toGuid(character)
    ensureFrozenVars()
    if PersistentVars.apcs_XP_Frozen[characterGuid] == nil then return end
    openRejoinWindow(characterGuid, "rejoined party")
end)

-- Companions who were already sitting in camp when this fix was installed
-- (or when the save was made) never fired CharacterLeftParty under it, so
-- freeze them where they stand when the level starts. Only characters this
-- file has already seen recruited are considered.
registerOsirisListener("LevelGameplayStarted", 2, "after", function(_, _)
    ensureFirstRecruitVars()
    for character, done in pairs(PersistentVars.apcs_XP_FirstRecruitDone) do
        if done then
            local characterGuid = toGuid(character)
            if Osi.IsCharacter(characterGuid) == 1
                and Osi.IsDead(characterGuid) == 0
                and not isInActiveParty(characterGuid) then
                freezeProgress(characterGuid, "found in camp on load")
            end
        end
    end
end)

--============================================================================
-- UNDO-A-LEVEL-UP CORRECTION (header note 7). Generalizes EasyCheat's own
-- PlayerLevel.ChangeExpAndLevelSafely correction branch (which only walks
-- down one level per call) into a loop, since our corrections can need to
-- claw back several levels at once (a companion recruited very late, whose
-- roster-sync catch-up we're now reverting in one shot).
--============================================================================

local function walkAvailableLevelDown(entity)
    local levelTable = getLevelXpTable()
    local guard = 0
    while entity.Experience.CurrentLevelExperience < 0 and entity.AvailableLevel.Level > 1 and guard < 40 do
        guard = guard + 1
        local expToCorrect = math.abs(entity.Experience.CurrentLevelExperience)
        entity.AvailableLevel.Level = entity.AvailableLevel.Level - 1
        local newLevel = entity.AvailableLevel.Level
        entity.Experience.CurrentLevelExperience = (levelTable[newLevel] or 0) - expToCorrect
    end
    -- Floor at 0 if we somehow still can't resolve it cleanly (e.g. level 1
    -- with nowhere further down to go) -- never leave negative XP standing.
    if entity.Experience.CurrentLevelExperience < 0 then
        entity.Experience.CurrentLevelExperience = 0
    end
    local expUpToCurrent = 0
    for i = 1, entity.AvailableLevel.Level - 1 do
        expUpToCurrent = expUpToCurrent + (levelTable[i] or 0)
    end
    entity.Experience.NextLevelExperience = expUpToCurrent + entity.Experience.CurrentLevelExperience
    entity.Experience.TotalExperience = expUpToCurrent + entity.Experience.CurrentLevelExperience
end

--============================================================================
-- THE CORE CORRECTION HANDLER
--============================================================================

local EPSILON = 1 -- ignore corrections this small; rounding noise, not a real drift

local processingGuard = {} -- characterGuid -> true while we're mid-correction for it

local function correctExperienceChange(entity)
    if entity == nil or entity.Experience == nil or entity.AvailableLevel == nil then return end
    local characterGuid = entity.Uuid and entity.Uuid.EntityUuid
    if characterGuid == nil then return end

    -- Header note 10: a companion with frozen progress (out of the party,
    -- or only just back) is held at exactly what they left with. This runs
    -- ahead of the mid-correction guard because it is safe to repeat.
    if handleFrozenProgress(entity, characterGuid) then return end

    if processingGuard[characterGuid] then return end -- our own correction's follow-up event

    ensurePersistentVars()
    local last = PersistentVars.apcs_XP_LastKnown[characterGuid]
    local current = snapshotExperience(entity)

    if last == nil then
        -- First time we've ever seen this character -- just establish a
        -- baseline, don't correct anything retroactively (we don't know
        -- their history before this mod was active).
        recordLastKnown(characterGuid, current)
        return
    end

    local rawDelta = current.Total - last.Total
    if rawDelta <= 0 then
        -- Not a gain (or our own correction settling back to baseline) --
        -- just refresh the snapshot and move on.
        recordLastKnown(characterGuid, current)
        return
    end

    if isFirstRecruitBypassFor(characterGuid) then
        -- Header note 9: this character's very first recruitment catch-up
        -- window is open -- let vanilla's natural jump to Tav's level
        -- through completely untouched, no correction at all.
        recordLastKnown(characterGuid, current)
        log(string.format("%s: first-recruit catch-up of %d XP allowed through uncorrected",
            tostring(characterGuid), rawDelta))
        return
    end

    local eligible = isEligibleForXP(characterGuid)
    local desiredDelta

    if not eligible then
        desiredDelta = 0
    elseif isCombatXPFor(characterGuid) then
        local tierName = matchCombatTier(rawDelta, current.AvailableLevel)
        local livingCount = math.max(1, #getLivingPartyMembers())
        local cap = tierName ~= nil and COMBAT_TIER_DIVISOR_CAP[tierName] or livingCount
        local divisor = math.min(livingCount, cap)
        desiredDelta = rawDelta / divisor
    else
        -- Quest / story / discovery XP vs. an unrecognized out-of-combat
        -- jump (header note 4-update): only apply the quest-multiplier-
        -- and-split treatment if the raw amount actually matches one of
        -- Sandi's known 17 quest/story tier values at this character's
        -- level. Anything that matches none of them is most likely
        -- vanilla's roster-sync trying to catch an ineligible companion
        -- back up to Tav's level -- not a real quest reward -- so it's
        -- blocked outright instead.
        local questTier = matchQuestTier(rawDelta, current.AvailableLevel)
        if questTier ~= nil then
            local livingCount = math.max(1, #getLivingPartyMembers())
            desiredDelta = (rawDelta * QUEST_XP_MULTIPLIER) / livingCount
        else
            desiredDelta = 0
        end
    end

    desiredDelta = math.floor(desiredDelta + 0.5)
    local correction = desiredDelta - rawDelta

    if math.abs(correction) < EPSILON then
        recordLastKnown(characterGuid, current)
        return
    end

    processingGuard[characterGuid] = true

    -- INFINITE-LOOP FIX: record the baseline the correction is expected to
    -- land on immediately and arithmetically, right here -- not from a
    -- live re-read of entity.Experience deferred to Ext.OnNextTick (the
    -- original approach). The original version waited one tick and
    -- trusted the entity's fields to already reflect
    -- Osi.AddExplorationExperience's effect by then; in practice that
    -- call's actual write to the ECS Experience component does not
    -- reliably land within a single tick, so the deferred re-read was
    -- capturing the PRE-correction total, recording THAT as the new
    -- baseline, and clearing processingGuard before the real correction
    -- had landed. When the correction's effect finally did show up (a
    -- tick or more later, guard already cleared), it looked exactly like
    -- a brand-new raw XP gain equal to the correction itself -- which got
    -- "corrected" again, forever, in lockstep across party members, each
    -- pass handing out real additional XP rather than just reprinting a
    -- log line. Computing the expected total arithmetically and recording
    -- it now, before Osi.AddExplorationExperience is even called, closes
    -- that race: whenever the entity's fields do settle, the next
    -- OnChange compares against the correct baseline and resolves to ~0
    -- (absorbed by the rawDelta <= 0 guard above), not another apparent
    -- gain. Only .Total is ever read back off a recorded "last known"
    -- snapshot (see rawDelta above) -- Current/Next/AvailableLevel are
    -- carried over as observed for hygiene, not because anything reads
    -- them back.
    recordLastKnown(characterGuid, {
        Total = current.Total + correction,
        Current = current.Current,
        Next = current.Next,
        AvailableLevel = current.AvailableLevel,
    })

    local ok, err = pcall(function()
        Osi.AddExplorationExperience(characterGuid, correction)
    end)
    if not ok then
        log("AddExplorationExperience correction failed for " .. tostring(characterGuid) .. ": " .. tostring(err))
    end

    -- A genuine level-boundary crossing (CurrentLevelExperience going
    -- negative within the level we already knew about) is the one case
    -- that still needs a deferred, live re-read: walkAvailableLevelDown
    -- recomputes TotalExperience/AvailableLevel.Level directly off the
    -- level table, which the arithmetic estimate above can't anticipate.
    -- Re-recording the baseline from a fresh read here is correct rather
    -- than racy, because it's reacting to the game's own recomputed
    -- values instead of guessing when Osi.AddExplorationExperience's
    -- effect will show up.
    Ext.OnNextTick(function()
        runSafely("walkAvailableLevelDown", function()
            if entity.Experience.CurrentLevelExperience < 0 then
                walkAvailableLevelDown(entity)
                entity:Replicate("Experience")
                recordLastKnown(characterGuid, snapshotExperience(entity))
            end
            processingGuard[characterGuid] = nil
        end)
    end)

    log(string.format("%s: raw=%d eligible=%s combat=%s corrected=%d (delta %d)",
        tostring(characterGuid), rawDelta, tostring(eligible), tostring(isCombatXPFor(characterGuid)), desiredDelta, correction))
end

if Ext ~= nil and Ext.Events ~= nil and Ext.Events.SessionLoaded ~= nil then
    Ext.Events.SessionLoaded:Subscribe(function()
        runSafely("RegisterExperienceRedistributionListener", function()
            if Ext.Entity == nil or Ext.Entity.OnChange == nil then return end
            Ext.Entity.OnChange("Experience", function(entity)
                runSafely("correctExperienceChange", function() correctExperienceChange(entity) end)
            end)
        end)
    end)
end

log("ExperienceRedistribution module loaded")
