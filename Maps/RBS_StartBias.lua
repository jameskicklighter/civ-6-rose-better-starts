-- ===========================================================================
-- Rose Better Starts
-- Start-bias enforcement for major civilizations, driven by the game's own
-- StartBias tables (StartBiasTerrains, StartBiasFeatures, StartBiasResources,
-- StartBiasRivers). Deterministic, runs once during map generation inside the
-- stock AssignStartingPlots flow.
-- ===========================================================================
--
-- How the stock script places majors: the engine divides the land into one
-- region per major civilization; the script picks the most fertile valid plot
-- of each region; only then does it match civilizations to those plots by
-- bias. A civilization gets its bias only when one of the already-chosen
-- plots happens to satisfy it, which is why Russia rarely sees tundra.
--
-- This module replaces the two steps that decide that outcome:
--   __SetStartMajor   the plot picked inside each region
--   __InitStartBias   the civilization-to-plot matching (majors only)
-- and the plot each city-state gets:
--   __SetStartMinor   placed by zone (the majors' regions), not by the
--                     engine's city-state regions
-- Everything else is the stock code: region division (replaced by
-- equal-area regions on the maps RBS_EqualRegions.lua lists), the validity checks
-- a start must pass, Balanced/Legendary resources, the order (city-states
-- after every major, as the stock script already does), the city-state
-- bias matching and ocean starts.
--
-- Rules:
--   * A civilization's tier 1 and tier 2 rows are REQUIRED, all of them
--     together, whenever at least one region has a valid plot that satisfies
--     them. A tier 3 row group is required only when it is the civilization's
--     strongest tier. If no region can satisfy every required tier, the
--     strongest tier alone is required; if no region can satisfy that
--     either, nothing is enforced. Tiers 4 and 5 are never required. Every
--     tier a plot satisfies adds a weight (5 for tier 1 down to 1 for tier 5)
--     to a preference score, except a tier 3 that is not the civilization's
--     strongest tier: in the game's data such rows are fallback terrain
--     lists (Maya's "any land"), not a wish for that terrain, so they are
--     neither required nor scored.
--   * Within a tier, rows of one kind are pooled (the stock matching treats a
--     tier's rows as alternatives): a tier is satisfied when its terrain rows
--     together, its feature rows together, its resource rows together, its
--     river row or its coast row reach the minimum for that kind. Measured
--     within the stock ranges (terrain and features within 3 tiles, resources
--     within 2, the river on the start plot itself); the start plot is not
--     counted. Terrain needs TERRAIN_MINIMUM tiles, one of them next to the
--     start plot (TERRAIN_ADJACENT_MINIMUM; a civilization listed in
--     CIV_TERRAIN_ADJACENT_MINIMUM, Mali, ranks a region that gives it
--     that many adjacent above a region that gives it the standard one,
--     and either above a region with nothing, in its own planning slot:
--     enforced=strict or all with level=strict or standard in the log; at
--     pick time, when spacing blocks every strict plot, the standard rule
--     decides) unless every terrain of the group
--     is a mountain (the stock validity check allows at most one impassable
--     neighbour, none on a Balanced start); TERRAIN_COAST needs the start
--     plot next to sea water (a body of at least COAST_MIN_SEA_PLOTS
--     connected non-lake water plots, so not a small inland sea, unless
--     the map has no body that large)
--     (so a Harbor fits at the capital); features need FEATURE_MINIMUM, one
--     of them adjacent (RARE_FEATURE_MINIMUM and no adjacency when the group
--     holds a rare feature; a civilization listed in CIV_FEATURE_MINIMUM,
--     Vietnam, asks for that many first, with the same strict fallback as
--     Mali); resources RESOURCE_MINIMUM. So Canada and
--     Russia start on the tundra edge and Vietnam inside its woods, not a
--     few tiles away from them.
--   * Civilizations with enforced tiers are placed first, human players
--     before AIs among them (a human Mali takes the better desert region
--     before an AI Nubia), then those with the fewest satisfying regions
--     before the others, then by strongest tier;
--     ties break by a key derived from the map seed and the player slot,
--     never with a draw from the map generator's random stream, so lobby
--     order alone does not decide. That greedy pass is then repaired by a
--     maximum matching (augmenting paths): when a civilization was left
--     without a satisfying region although one could be freed by moving
--     another civilization to a region that also satisfies it, the regions
--     are exchanged, so the number of civilizations with a satisfying
--     region is the largest the map allows.
--   * Among a region's plots that meet the enforced tiers (or, when none
--     does, the plots that meet the most of them), fertility decides
--     first. Fertility here is a neighbourhood value: the engine's per-plot
--     fertility (twice the plot's non-Gold yields plus its Gold, +2 with
--     fresh water, +1 on a river, +1 per adjacent mountain, +1 next to a
--     natural wonder, +5 for a luxury, -5 on tundra, 0 on snow, mountains
--     and next to ice) summed over the plot and the plots within
--     FERTILITY_RING_RADIUS, the plot and its first ring at double weight.
--     The stock major pick sorts by the single-plot value alone, with a
--     region weighting that is 0 near region borders (and, through a bug
--     in the engine's test, for whole regions), which is why stock starts
--     vary so much; the single-plot and weighted values are only logged.
--     The plots within PREFERENCE_BAND_PERCENT of the best fertility
--     form a band, and within the band the highest preference score wins,
--     then (CENTRE_PREFERENCE) the plot nearest the region's centre (the
--     region's passable land plot nearest the average of their hex
--     coordinates; within CENTRE_SLACK counts as at it), then fertility,
--     then plot index. Enforced tiers and the preference score rank first,
--     so the centre never costs a civilization its bias (a coastal civ
--     stays on the coast, Mali in the desert), and the band keeps the
--     quality; the balancing passes after the spreading (final top-up,
--     strategic top-up, luxury balance, bonus evening) read the final
--     plots. A preference can tilt a start within
--     the band but never pull it below the band. Each civilization takes the
--     free region whose best such plot ranks highest by (enforced tiers met,
--     number of satisfying plots up to REGION_ROBUSTNESS_CAP, the region's
--     best fertility, preference score; the lowest region index on a tie).
--     When the stock loop reaches that region, the civilization
--     gets the best such plot that keeps the stock distance from the starts
--     already placed; when none does, the stock pick decides, as without the
--     mod.
--   * Civilization tile bonuses. Three civilizations get yields from the
--     terrain their bias sends them to that the engine's plot value does
--     not know (it even clamps a tundra tile to 0): Mother Russia (+1
--     Production and +1 Faith on tundra, counted as the Production alone),
--     Laurier's farms on tundra (counted as +1 Food) and Mali's Songs of
--     the Jeli (+1 Food and +1 Faith on desert next to the City Center,
--     counted double for a stronger pull toward desert). CIV_TILE_BONUSES adds them,
--     in the engine's units, to that civilization's own view of a plot's
--     ring fertility, so its band and its best plot are judged with its
--     ability in mind; every other civilization sees the plain value.
--   * Mali's desert. The stock validity check rejects a major start with
--     more than 2 desert tiles among the capital and its six neighbours (1
--     on a Balanced start), so no civilization ever starts inside a desert.
--     For the civilizations in CIV_ADJACENT_DESERT_LIMIT (Mali) that one
--     rule is lifted up to the listed count: a plot that fails only the
--     desert cap stays a candidate that only they may take; every other
--     civilization and the stock fallback keep the game's cap.
--   * Tundra rows. The stock check also keeps a major out of the rows
--     within START_MIN_Y and START_MAX_Y percent of the map's edges (15 on
--     the stock scripts), which is where the tundra lies, so on a map with
--     little land near those rows Canada and Russia find no tundra start.
--     For the civilizations in CIV_START_EDGE_PERCENT the limit is that
--     percent instead; a plot outside the stock rows that passes every
--     other stock check stays a candidate only they may take, as with the
--     desert cap (and a plot outside both needs both exceptions).
--   * Crowding. Picks are made region by region, so a pick can leave a
--     later region with no satisfying plot outside the stock buffer (its
--     civilization then falls to the stock pick, whose fallback plot fails
--     a validity check). Among a civilization's equally good plots (same
--     level, within the band), one that would leave every other unplaced
--     region some satisfying plot (some valid plot, for a region with no
--     satisfying plot left) is preferred over one that would box a region
--     in; and after the preference score, when a region is down to
--     CROWDING_SCARCE_LIVE such plots or fewer, one that blocks fewer of
--     them. Otherwise fertility decides within the band as usual.
--   * Settling the plan. The look-ahead sees one pick at a time, so before
--     the first pick the whole plan is played through, the stock fallback
--     and the final re-matching included (SettlePlan). When a civilization
--     would end without its enforced bias, or a region would fall to the
--     stock fallback, the plan is played again with wide picks (where every
--     plot in the band boxes a region in, plots up to WIDE_BAND_PERCENT
--     below the best fertility that box in fewer are taken instead) and with
--     that civilization trading regions with each other one. A trial
--     replaces the plan only when it lowers one of these counts and raises
--     none: human players' unmet biases, all unmet biases, the tiles by
--     which starts fall short of the stock buffer, stock fallbacks; nor may
--     the closest pair within the buffer move closer. A plan that plays
--     through cleanly is not touched.
--   * Final re-matching. Once every region has its plot, civilizations whose
--     enforced tiers are unmet at their own plot look for another picked
--     plot that meets them, by augmenting paths: a civilization gives up its
--     plot only to move to one that also meets its own enforced tiers, or
--     when it has none to meet. The displaced civilizations take the plots
--     left over. The stock script matches this way too, over plots chosen
--     without any bias; here it only repairs what crowding spoiled.
--   * Spreading. Each pick takes the best plot of its region whatever its
--     place in the region, so some capitals sit at the stock minimum
--     distance from a neighbour while others are far apart. After the
--     re-matching, each civilization may move to another plot of the region
--     its final plot came from, when that spreads the capitals more evenly:
--     the list of every start's distance to its nearest neighbouring major,
--     sorted from the smallest, with every distance above a target spacing
--     counted as the target, must grow (compared from the smallest first,
--     so the closest pair is pushed apart before the rest is evened out).
--     The target is SPREAD_TARGET_PERCENT of the ideal spacing for the
--     passable land per major (at least the stock buffer plus one), so a
--     civilization already that far from every neighbour gains nothing
--     from this list by moving. When that list stays the same, a move may
--     still lower crowding (SPREAD_CROWDING): each start's crowding is the
--     sum, over every other major closer than the room (the ideal spacing,
--     rounded), of how much closer. Such a move must lower the crowding of
--     a start that has the largest crowding; the crowding of every start,
--     sorted from the largest, must shrink (compared from the largest
--     first); and it is made only while the largest crowding is at least
--     SPREAD_CROWDING_MIN_PERCENT of the room. So a start with neighbours
--     on every side is relieved, though its nearest neighbour is above the
--     target, while starts with only a little crowding stay where they
--     are rather than drifting toward the map's edges. A move never
--     lowers the capped list. A plot qualifies only if the civilization could have
--     picked it (the stock checks, with its own desert and edge
--     exceptions), it keeps the stock distance from every other major, and,
--     against the plot the civilization held before the pass, its ring
--     fertility (with its tile bonus) is at most SPREAD_FERTILITY_DROP
--     lower (SPREAD_CROWDING_FERTILITY_DROP for a move that only lowers
--     crowding), it meets at least as many enforced tiers and scores at least
--     as high a preference; and the plot holds no resource or only a
--     bonus resource (the final top-up removes it). Civilizations take
--     one move at a time: each step finds every civilization's best
--     qualifying plot and makes the single best move of them all (the
--     largest capped list, then the smallest crowding, then the plot
--     nearest the one the civilization
--     held before the pass, then more fertile, then lower plot index, then
--     plan order), so of two neighbours closer than the target the one
--     with the shorter fix moves; at most SPREAD_MAX_ROUNDS times as many steps as there
--     are civilizations that may move, ending when no qualifying move is
--     left. A
--     start on a stock fallback plot, or handed out as a leftover, stays
--     where it is. City-states are placed afterwards and see the moved
--     starts.
--   * Final top-up. The stock pick removes a bonus resource under the
--     start and tops up food and production next to it; here that waits
--     until every start is final, so it lands at the capital, not at a plot
--     the re-matching or the spreading left. For each final start except
--     a stock pick that passed every stock check, which the stock topped
--     up already and which gets the food check alone (the stock never adds
--     food); the stock fallback plot, which the stock does not top up, gets
--     all of it: a bonus
--     resource on the plot is removed; then, with the stock thresholds on
--     the six neighbours' yields read before anything is added (food below
--     7 or no neighbour with 3, production below 5 or no neighbour with 2),
--     one food bonus and one production bonus are placed on a neighbour
--     with no resource that is no start and may hold it. The stock food
--     top-up never places anything (it compares a resource's index with a
--     hash); here it works as intended. Food bonuses are those with the
--     CLASS_FOOD tag, production bonuses those with CLASS_PRODUCTION, kept
--     only when Resource_YieldChanges gives them that yield (the tags also
--     cover Crabs, Maize and Copper, which give Gold alone); a start whose
--     food and production within two tiles already score above the median
--     start's gets neither (TOP_UP_SKIP_ABOVE_MEDIAN); the pair is
--     chosen by a key derived from the map seed, then plot index, then
--     resource index, never with a draw from the map generator's random
--     stream. With FINAL_TOP_UP off, each pick is topped up by the stock
--     functions as before, and the spreading only moves to a plot with no
--     resource and enough food and production that the stock top-up would
--     add nothing there.
--   * City-states by zone. The stock script places each city-state in a
--     region the engine divides for city-states, at the region's most
--     fertile plot that passes every check (passable, land, the distance
--     from every major, the distance from every city-state, the adjacency
--     check, the natural wonder buffer, the resource check, no oasis), so
--     one civilization's land can hold several city-states and another's
--     none. Here city-states are shared out in proportion to land
--     (MINOR_PROPORTIONAL). The zones are the majors' regions and every
--     connected piece of land in no region with at least MINOR_OPEN_LAND_MIN
--     usable land (an island no civilization starts on). Usable land counts
--     2 for a passable tile, 1 for tundra and 0 for snow; equal-area regions
--     all count as their average, since they are equal by construction. Each
--     city-state goes to the zone with the largest usable land divided by
--     twice its city-states so far plus one (so twice the land gets twice
--     the city-states, rounded to the nearest), among the zones with a
--     plot passing every stock check, then the zone with the most such
--     plots, then the lower zone index, and takes that zone's such plot
--     that leaves the fewest other zones due a city-state before this zone's
--     next one without any such plot (every one within the city-state
--     distance of it), then one within MINOR_FERTILITY_BAND of the zone's most fertile
--     such plot (the ring fertility the majors use), then the most open (the
--     distance to the nearest major or city-state start, counted up to
--     MINOR_OPEN_CAP), so city-states fill empty land instead of the
--     fertile plots next to a capital, then the most fertile (lowest index
--     on a tie). When no zone has one, the land in no zone is
--     tried; then, by the same zone rule, the plots keeping both stock
--     distances but failing a later check (the same look-ahead, then the
--     most checks passed, then fertility); and when no land plot keeps both distances, the land
--     plot that ranks highest by: the smaller of its two shortfalls
--     against them (the tiles it is short of the distance from every major,
--     and of the distance from every city-state placed so far; a check that
--     passes is never short), then the larger, then the shortfall against
--     the majors alone, then the later checks, fertility, lowest index.
--     The stock loop still decides how many city-states are placed. This
--     applies with or without start biases (IGNORESTARTBIAS leaves it on);
--     without a recorded major region the stock pick decides, with that
--     shortfall rule replacing a fallback that fails a distance check.

RoseBetterStarts = RoseBetterStarts or {};
RoseBetterStarts.Bias = RoseBetterStarts.Bias or {};
local Bias = RoseBetterStarts.Bias;

local BIAS_VERSION = 15;
local ENFORCE_START_BIASES = true;
-- The spreading pass after the re-matching (see the header); false leaves
-- every start where the picks and the re-matching put it.
local SPREAD_STARTS = true;
-- The food and production top-up at each final start (see the header);
-- false applies the stock top-up at each pick instead.
local FINAL_TOP_UP = true;

-- For the parts.
Bias.BIAS_VERSION = BIAS_VERSION;
Bias.ENFORCE_START_BIASES = ENFORCE_START_BIASES;
Bias.FINAL_TOP_UP = FINAL_TOP_UP;

-- The parts, in load order: each takes what it needs from the ones before it
-- through RoseBetterStarts.Bias.
include "RBS_BiasRules";
include "RBS_BiasPlan";
include "RBS_BiasPlacement";
include "RBS_TopUp";
include "RBS_Spreading";
include "RBS_CityStates";
include "RBS_LegendaryExtras";

local AddChecksum = Bias.AddChecksum;
local RoseSetStartMajor = Bias.RoseSetStartMajor;
local RematchStarts = Bias.RematchStarts;
local SpreadStarts = Bias.SpreadStarts;
local FinalTopUp = Bias.FinalTopUp;
local RoseSetStartMinor = Bias.RoseSetStartMinor;
local PrintMinorEnd = Bias.PrintMinorEnd;
local RoseAddResourcesLegendary = Bias.RoseAddResourcesLegendary;

Bias.BaseSetStartMajor = nil;
local BaseInitStartBias = nil;
Bias.BaseSetStartMinor = nil;
local BaseRemoveBonus = nil;
Bias.BaseAddResourcesLegendary = nil;

-- Replaces AssignStartingPlots.__InitStartBias for majors: each civilization
-- gets the plot picked for it, after the final re-matching and the spreading
-- pass, and its food and production top-up there. The stock safety net is
-- kept: a start the plan did not assign goes to a civilization left without
-- one. Minors keep the stock matching.
local function RoseInitStartBias(self, minor)
  if minor == true or not ENFORCE_START_BIASES or self.noStartBiases or self.RoseStartPlan == nil then
    return BaseInitStartBias(self, minor);
  end

  local plan = self.RoseStartPlan;
  local assigned = {};
  local checksum = 17;
  local satisfiedCount = 0;
  local enforcedCount = 0;
  local unmetCount = 0;
  local baseCount = 0;

  local finalPlot = RematchStarts(plan);
  local rematchedCount = 0;
  local onFallbackCount = 0;

  -- The plots the stock pick chose (regions where no candidate kept the
  -- stock distance, so the stock pick ran: usually its fallback plot, which
  -- fails a validity check): whoever ends on one is counted, since the
  -- re-matching may hand such a plot to another civilization.
  -- Regions the plan did not see are included. The stock pick topped up
  -- only a plot that passed every stock check (failed_check none); the
  -- final top-up skips those and serves every other start, its fallback
  -- plots included.
  local fallbackPlots = {};
  local stockToppedUp = {};
  local baseEntries = {};
  for listIndex = 1, self.iNumMajorCivs do
    baseEntries[#baseEntries + 1] = plan.ByListIndex[listIndex];
  end
  for n = 1, #(plan.Unplanned or {}) do
    baseEntries[#baseEntries + 1] = plan.Unplanned[n];
  end
  for n = 1, #baseEntries do
    local entry = baseEntries[n];
    if entry ~= nil and entry.Mode == "BASE" and entry.BasePlot ~= nil then
      fallbackPlots[entry.BasePlot:GetIndex()] = true;
      if entry.FailedCheck == "none" then
        stockToppedUp[entry.BasePlot:GetIndex()] = true;
      end
    end
  end

  local spreadMoves = nil;
  local spreadMinimum = nil;
  if SPREAD_STARTS then
    spreadMoves, spreadMinimum = SpreadStarts(self, plan, finalPlot, fallbackPlots);
  end

  self.playerStarts = {};
  for listIndex = 1, self.iNumMajorCivs do
    local entry = plan.ByListIndex[listIndex];
    local plot = finalPlot[listIndex];
    self.playerStarts[listIndex] = {};
    if plot ~= nil then
      self.playerStarts[listIndex][1] = plot;
      assigned[plot:GetIndex()] = true;
      if fallbackPlots[plot:GetIndex()] == true then
        onFallbackCount = onFallbackCount + 1;
      end
    end
    if entry ~= nil then
      if entry.Mode == "BASE" then
        baseCount = baseCount + 1;
      end
      if #entry.Enforced > 0 then
        enforcedCount = enforcedCount + 1;
        if entry.Satisfied then
          satisfiedCount = satisfiedCount + 1;
        else
          unmetCount = unmetCount + 1;
        end
      end
      if entry.Rematched then
        rematchedCount = rematchedCount + 1;
      end
    end
  end

  local leftovers = {};
  for n = 1, #self.majorCopy do
    local plot = self.majorCopy[n];
    if assigned[plot:GetIndex()] ~= true then
      leftovers[#leftovers + 1] = plot;
    end
  end
  local leftoverNumber = 0;
  for listIndex = 1, self.iNumMajorCivs do
    if #self.playerStarts[listIndex] == 0 then
      leftoverNumber = leftoverNumber + 1;
      local plot = leftovers[leftoverNumber];
      if plot ~= nil then
        self.playerStarts[listIndex][1] = plot;
        print(
          "RBS_BIAS_LEFTOVER player=" .. tostring(self.majorList[listIndex])
          .. " plot=" .. tostring(plot:GetIndex())
        );
      else
        print(
          "RBS_BIAS_UNPLACED player=" .. tostring(self.majorList[listIndex])
        );
      end
    end
  end

  local topUpChecksum = nil;
  if FINAL_TOP_UP then
    topUpChecksum = FinalTopUp(self, stockToppedUp);
    self.RoseFinalTopUpDone = true;
  end

  for listIndex = 1, self.iNumMajorCivs do
    local plot = self.playerStarts[listIndex][1];
    local plotIndex = -1;
    if plot ~= nil then
      plotIndex = plot:GetIndex();
    end
    local entry = plan.ByListIndex[listIndex];
    local satisfied = 0;
    if entry ~= nil and entry.Satisfied then
      satisfied = 1;
    end
    checksum = AddChecksum(checksum, self.majorList[listIndex] + 1);
    checksum = AddChecksum(checksum, plotIndex + 1);
    checksum = AddChecksum(checksum, satisfied);
  end
  if spreadMoves ~= nil then
    checksum = AddChecksum(checksum, spreadMoves);
    checksum = AddChecksum(checksum, spreadMinimum);
  end
  if topUpChecksum ~= nil then
    checksum = AddChecksum(checksum, topUpChecksum);
  end

  RoseBetterStarts.BiasChecksum = checksum;
  print(
    "RBS_BIAS_END version=" .. tostring(BIAS_VERSION)
    .. " enforced=" .. tostring(enforcedCount)
    .. " satisfied=" .. tostring(satisfiedCount)
    .. " unmet=" .. tostring(unmetCount)
    .. " base=" .. tostring(baseCount)
    .. " rematched=" .. tostring(rematchedCount)
    .. " on_fallback=" .. tostring(onFallbackCount)
    .. " checksum=" .. tostring(checksum)
  );
end

local function RoseInitStartBiasAll(self, minor)
  if minor == true then
    PrintMinorEnd(self);
  end
  return RoseInitStartBias(self, minor);
end

-- The Balanced start's resource step (stock __AddResourcesBalanced) first
-- calls __RemoveBonus at every major start, which deletes the first
-- resource of any class within three tiles, in resource-table order: often
-- the final top-up's bonus or a luxury. Its luxury and bonus additions
-- compare one plot's fertility with thresholds no plot reaches, so nothing
-- comes back. When the final top-up ran in this generation the removal is
-- skipped; otherwise the stock removal runs.
local function RoseRemoveBonus(self, plot)
  if self.RoseFinalTopUpDone == true then
    print("RBS_BALANCED_REMOVE_SKIPPED plot=" .. tostring(plot ~= nil and plot:GetIndex() or -1));
    return;
  end
  return BaseRemoveBonus(self, plot);
end

function RoseBetterStarts.InstallStartBias()
  if RoseBetterStarts.StartBiasInstalled then
    return;
  end
  if AssignStartingPlots == nil
    or AssignStartingPlots.__SetStartMajor == nil
    or AssignStartingPlots.__InitStartBias == nil
    or AssignStartingPlots.__SetStartMinor == nil then
    error("Rose Better Starts could not find the AssignStartingPlots methods to override");
  end

  RoseBetterStarts.StartBiasInstalled = true;
  RoseBetterStarts.StartBiasEnabled = ENFORCE_START_BIASES;
  RoseBetterStarts.StartBiasVersion = BIAS_VERSION;
  Bias.BaseSetStartMajor = AssignStartingPlots.__SetStartMajor;
  BaseInitStartBias = AssignStartingPlots.__InitStartBias;
  Bias.BaseSetStartMinor = AssignStartingPlots.__SetStartMinor;
  AssignStartingPlots.__SetStartMajor = RoseSetStartMajor;
  AssignStartingPlots.__InitStartBias = RoseInitStartBiasAll;
  AssignStartingPlots.__SetStartMinor = RoseSetStartMinor;
  if AssignStartingPlots.__RemoveBonus ~= nil then
    BaseRemoveBonus = AssignStartingPlots.__RemoveBonus;
    AssignStartingPlots.__RemoveBonus = RoseRemoveBonus;
  end
  if AssignStartingPlots.__AddResourcesLegendary ~= nil then
    Bias.BaseAddResourcesLegendary = AssignStartingPlots.__AddResourcesLegendary;
    AssignStartingPlots.__AddResourcesLegendary = RoseAddResourcesLegendary;
  end
end
