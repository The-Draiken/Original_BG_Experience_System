# Original BG Experience System

Baldur's Gate 3 keeps every recruited companion level with you, whether they are standing next to you or sitting at camp, and a cleared fight pays well enough that killing everything you see is the fastest way to level. The original Baldur's Gate games did not work like that. Experience went to the people who were actually there, it was shared among them, and the story paid better than the fights.This mod is that rule, on its own. It is the experience system from my (to be released) Adventuring and Expanded Rest System Mod, split out of it (per request by Nexus User RastanC64).

This mod is that rule, on its own. It is the experience system from [Adventuring and Expanded Rest System](https://github.com/The-Draiken/Apcs_RestSystem), split out so you can use it without the rest of that mod.

## Requirements

- Baldur's Gate 3
- [BG3 Script Extender](https://github.com/Norbyte/bg3se)

## Do not use this with

- **Adventuring and Expanded Rest System** (`apcs_RestSystem`, including the Naked Start and No Supply Packs builds). That mod already contains this system. Loading both corrects every experience gain twice.
- **Sandi's XP Redistribution.** This mod already uses that reward table. You do not need both, and the two scripts will fight over the same gains.

## Who gains experience

- A character gains experience only while they are alive and in the active party.
- Downed still counts as alive. Dead does not.
- Summons are ignored. They are not paid, and they do not increase the number of people a reward is split across.
- A companion you send to camp keeps the exact progress they left with, including the experience they had already earned toward the next level. Bringing them back does not catch them up to you, and it does not wipe what they had.
- The first time a companion ever joins your party, the game's normal catch-up to your level is allowed through. Every later time they leave and come back, it is not.

## Combat

Kill rewards are lowered to roughly a fifth to an eighth of the base game, then shared among the living party members who are actually there.

How far a kill is split depends on what you killed:

- **Boss:** everyone present gets the full amount. Party size does not reduce it.
- **Miniboss:** split across at most 2 people. A larger party still divides it by 2, not by the full headcount.
- **Elite:** split across at most 3.
- **Combatant:** split across at most 4.
- **Pack** (ordinary enemies): always split across every living party member present. A party of six gets a sixth each.

Two people fighting ordinary enemies each get half. The same two fighting a boss each get the full boss reward.

## Quests, story and exploration

- A recognised quest, story or discovery reward is multiplied by 4, then split evenly across every living party member. Nobody's own level changes their share.
- A party of 4 gets the same amount per person as the base game. A smaller party gets more each. A larger party gets less each. One character alone gets four times the usual amount.
- An experience jump that is not a real kill and not a known quest reward is removed. That is what stops a benched companion from being dragged up to your level when they rejoin.

## Installing on a save you have already started

The mod does not rewrite experience you have already earned. From the moment it is installed, the rules above apply.

Companions who were already recruited before you installed this mod are not announced as new recruits when the mod loads. The next time one of them leaves and rejoins, the mod can mistake that for their first recruitment and allow a free catch-up. Before you next change your party, open the Script Extender console and run this once for each companion who is already with you:

```
obg_xp_mark_recruited <characterGuid>
```

That marks them as already recruited. No catch-up window opens for them after that.

## What this does not change

- The experience required to reach each level is unchanged. This mod changes who is paid, and how much each reward is worth. It does not replace the level curve with the original games' tables.
- Reward amounts are defined for levels 1 to 12. Past level 12, the level 12 amount is used.

## Known limitations

- A gain is treated as combat if it arrives during combat, or within a few seconds of a combat round starting. A kill that lands just outside that window can be treated as a quest reward instead.
- Quest experience is corrected on each character who actually receives the reward. If a quest only pays the character in the conversation, and the game was relying on its old roster sync to pay everyone else, the other party members are not paid their share. Combat does not have this problem: each person present is paid directly.
