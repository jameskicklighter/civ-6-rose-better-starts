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
--     holds a rare feature); resources RESOURCE_MINIMUM. So Canada and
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
--     cover Crabs, Maize and Copper, which give Gold alone); the pair is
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
--     none. Here the zones are the majors' regions: each city-state goes to
--     the zone holding the fewest city-states so far among those with a
--     plot passing every stock check, then the zone with the most such
--     plots, then the lower region index, and takes that zone's such plot
--     that leaves the fewest other zones holding no more city-states
--     without any such plot (every one within the city-state distance of
--     it), then one within MINOR_FERTILITY_BAND of the zone's most fertile
--     such plot (the ring fertility the majors use), then the most open (the
--     distance to the nearest major or city-state start, counted up to
--     MINOR_OPEN_CAP), so city-states fill empty land instead of the
--     fertile plots next to a capital, then the most fertile (lowest index
--     on a tie). When no zone has one, the land outside every region is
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

local BIAS_VERSION = 12;
local ENFORCE_START_BIASES = true;
-- The spreading pass after the re-matching (see the header); false leaves
-- every start where the picks and the re-matching put it.
local SPREAD_STARTS = true;
-- Spreading: the most a moved civilization's ring fertility (with its tile
-- bonus, in the engine's units) may drop below the plot it held before the
-- pass, and the step limit: at most SPREAD_MAX_ROUNDS times as many moves as
-- there are civilizations that may move. The drop allows a less fertile plot
-- because the normalizer evens the yields around every final start after
-- this pass; it does not even the land beyond them, so the drop stays capped,
-- and a move that only lowers crowding (SPREAD_CROWDING) may drop at most
-- SPREAD_CROWDING_FERTILITY_DROP: relieving a little crowding is not worth
-- poorer land for the civilization's later cities.
local SPREAD_FERTILITY_DROP = 30;
local SPREAD_CROWDING_FERTILITY_DROP = 15;
local SPREAD_MAX_ROUNDS = 8;
-- Spreading: the target spacing, as a percentage of the ideal spacing (the
-- distance between neighbouring centres when every major's share of the
-- passable land is a perfect hexagon). Distances at or above the target count
-- as the target, so only civilizations closer than it to a neighbour gain
-- from that list (crowding moves are separate, see SPREAD_CROWDING).
local SPREAD_TARGET_PERCENT = 75;
-- Spreading: when the capped list stays the same, a move may lower crowding
-- (see the header); false leaves only the capped list. The room is
-- SPREAD_ROOM_PERCENT of the ideal spacing, rounded to the nearest tile, and
-- such a move is made only while the largest crowding is at least
-- SPREAD_CROWDING_MIN_PERCENT of the room.
local SPREAD_CROWDING = true;
local SPREAD_ROOM_PERCENT = 100;
local SPREAD_CROWDING_MIN_PERCENT = 25;
-- The food and production top-up at each final start (see the header);
-- false applies the stock top-up at each pick instead.
local FINAL_TOP_UP = true;
-- Added to a resource index in the top-up's tie-break key, so its keys never
-- repeat those of the normalizer's placements (resource indices and 1000 +
-- index).
local TOP_UP_KEY_OFFSET = 2000;

-- Tiers 1 and 2 are always required, all of them together; tier 3 only when
-- it is the civilization's strongest tier; tiers 4 and 5 never.
local ALWAYS_REQUIRED_MAX_TIER = 2;
local STRONGEST_REQUIRED_MAX_TIER = 3;
-- Among plots that meet the enforced tiers, a preference may choose any plot
-- whose fertility is within this share of the best such plot's fertility.
local PREFERENCE_BAND_PERCENT = 15;
local TERRAIN_RANGE = 3;
local RESOURCE_RANGE = 2;
-- Plots within this distance of a start count toward its fertility (0: the
-- engine's single-plot value alone).
local FERTILITY_RING_RADIUS = 2;
-- Yields a civilization's ability adds to tiles its bias sends it to, which
-- the engine's plot fertility does not know. Values are in the engine's
-- units (2 per Food, Production, Faith or Science), added per matching tile
-- to that civilization's ring fertility with the ring weights (the plot and
-- its first ring double), within MaxDistance of the plot.
local CIV_TILE_BONUSES = {
  -- Mother Russia: +1 Production and +1 Faith on tundra tiles, counted as
  -- the Production alone (tundra stays weaker for growth than Canada's
  -- farmed tundra).
  CIVILIZATION_RUSSIA = { MaxDistance = 2, Terrains = { TERRAIN_TUNDRA = 2, TERRAIN_TUNDRA_HILLS = 2 } },
  -- The Last Best West: farms on tundra, counted as +1 Food.
  CIVILIZATION_CANADA = { MaxDistance = 2, Terrains = { TERRAIN_TUNDRA = 2, TERRAIN_TUNDRA_HILLS = 2 } },
  -- Songs of the Jeli: +1 Food and +1 Faith on desert tiles next to the
  -- City Center (the centre tile counted too), counted double for a
  -- stronger pull toward desert.
  CIVILIZATION_MALI = { MaxDistance = 1, Terrains = { TERRAIN_DESERT = 8, TERRAIN_DESERT_HILLS = 8 } }
};
-- A terrain bias needs TERRAIN_ADJACENT_MINIMUM matching tiles next to the
-- start plot; a civilization listed here first asks for this many (its
-- strict profile) and falls back to the standard rule when no region, or
-- at pick time no plot, can give it. With the stock desert cap lifted for
-- Mali, three adjacent desert tiles are possible.
local CIV_TERRAIN_ADJACENT_MINIMUM = {
  CIVILIZATION_MALI = 3
};
-- The stock start check allows at most 2 desert tiles among the capital and
-- its six neighbours (1 on a Balanced start). A civilization listed here may
-- start on a plot with up to this many instead, when the plot passes every
-- other stock check; 7 lifts the cap entirely.
local CIV_ADJACENT_DESERT_LIMIT = {
  CIVILIZATION_MALI = 7
};
-- The stock start check keeps a major out of the rows within START_MIN_Y and
-- START_MAX_Y percent of the bottom and top edges (15 on the stock scripts),
-- which is where the tundra lies. A civilization listed here may start
-- outside those rows but within this percent of the edge, when the plot
-- passes every other stock check (the snow cap still keeps it off the ice).
local CIV_START_EDGE_PERCENT = {
  CIVILIZATION_CANADA = 5,
  CIVILIZATION_RUSSIA = 5
};
-- Valid plots kept per region, in fertility order. The stock pick walks the
-- whole region until one plot clears every check, so a low cap would leave
-- the plan without a plot that keeps the stock distance from its neighbours
-- while the stock pick would still find one; 400 covers a Huge map's regions.
local MAX_CANDIDATES_PER_REGION = 400;
-- Centre preference (see the header): among a civilization's best plots
-- (its enforced tiers, the fertility band, the crowding look-ahead and its
-- preference score already decided), the one nearer its region's centre
-- wins before the more fertile one. Plots within CENTRE_SLACK tiles of the
-- centre count as at it. false ranks by fertility there, as before.
local CENTRE_PREFERENCE = true;
local CENTRE_SLACK = 2;

local TERRAIN_MINIMUM = 4;
local TERRAIN_ADJACENT_MINIMUM = 1;
local FEATURE_MINIMUM = 5;
local FEATURE_ADJACENT_MINIMUM = 1;
local RARE_FEATURE_MINIMUM = 1;
local RESOURCE_MINIMUM = 1;
local COAST_MINIMUM = 1;
-- On a Balanced start (Start Position 1) a civilization avoids plots within
-- this many tiles of a natural wonder whenever it has a plot as good for
-- its enforced tiers farther away (the stock buffer is 2, measured over a
-- square window, and Legendary has none, which stays so); biases outrank
-- the distance. 0 keeps the stock buffer alone.
local BALANCED_NATURAL_WONDER_DISTANCE = 4;
-- A coast bias counts only water of a body of at least this many connected
-- non-lake water plots, so a small enclosed inland sea (the engine calls a
-- body a lake only below OCEAN_MIN_WATER_SIZE, 10) is not the sea a coastal
-- civilization wants. 0 counts every non-lake water plot, as before; so
-- does a map whose largest such body is smaller (EffectiveSeaMinimum), so
-- coastal civilizations there still get the seas the map has.
local COAST_MIN_SEA_PLOTS = 30;

-- Regions are compared by how many satisfying plots they hold, capped here,
-- so a region with one lone satisfying plot loses to one with several while
-- fertility still decides between well-stocked regions.
local REGION_ROBUSTNESS_CAP = 4;

-- Look-ahead at pick time: the share of a region's remaining plots a
-- candidate would block, in thousandths, summed over the unplaced regions
-- that are down to CROWDING_SCARCE_LIVE such plots or fewer (a region with
-- more to spare costs nothing, so fertility keeps deciding within the band).
local CROWDING_SCALE = 1000;
local CROWDING_SCARCE_LIVE = 8;

local TIER_WEIGHT_BASE = 6;
local SCORE_SCALE = 1000;
local CHECKSUM_MODULUS = 2147483647;

local COAST_TERRAIN = "TERRAIN_COAST";
local RARE_FEATURES = {
  FEATURE_GEOTHERMAL_FISSURE = true,
  FEATURE_VOLCANO = true
};

local EMPTY_PROFILE = { CivType = "NONE", Tiers = {}, RequiredTiers = {}, StrongestTier = nil };

local BaseSetStartMajor = nil;
local BaseInitStartBias = nil;
local BaseSetStartMinor = nil;
local BaseRemoveBonus = nil;
local BaseAddResourcesLegendary = nil;

local function AddChecksum(checksum, value)
  return (checksum * 31 + value) % CHECKSUM_MODULUS;
end

local function YesNo(flag)
  if flag then
    return "yes";
  end
  return "no";
end

-- The size of each body of connected non-lake water, by plot index, built
-- on first use (plot index order, neighbours in direction order) and reset
-- when the regions are planned. Lakes and land read 0.
local SeaSizes = nil;
local EffectiveSeaMinimum = 0;

local function SeaSizeAt(plotIndex)
  if SeaSizes == nil then
    SeaSizes = {};
    local largest = 0;
    local label = {};
    local count = Map.GetPlotCount();
    for first = 0, count - 1 do
      local plot = Map.GetPlotByIndex(first);
      if label[first] == nil and plot ~= nil and plot:IsWater() and not plot:IsLake() then
        local body = { first };
        label[first] = true;
        local head = 1;
        while head <= #body do
          local current = Map.GetPlotByIndex(body[head]);
          head = head + 1;
          for direction = 0, DirectionTypes.NUM_DIRECTION_TYPES - 1, 1 do
            local adjacent = Map.GetAdjacentPlot(current:GetX(), current:GetY(), direction);
            if adjacent ~= nil then
              local adjacentIndex = adjacent:GetIndex();
              if label[adjacentIndex] == nil and adjacent:IsWater() and not adjacent:IsLake() then
                label[adjacentIndex] = true;
                body[#body + 1] = adjacentIndex;
              end
            end
          end
        end
        for n = 1, #body do
          SeaSizes[body[n]] = #body;
        end
        if #body > largest then
          largest = #body;
        end
      end
    end
    EffectiveSeaMinimum = 0;
    if largest >= COAST_MIN_SEA_PLOTS then
      EffectiveSeaMinimum = COAST_MIN_SEA_PLOTS;
    end
  end
  return SeaSizes[plotIndex] or 0;
end

-- Whether a plot is water a coast bias counts: non-lake water of a body of
-- at least EffectiveSeaMinimum plots (the sizes are built first, which sets
-- that minimum).
local function IsSeaWater(plot, plotIndex)
  if not plot:IsWater() or plot:IsLake() then
    return false;
  end
  local size = SeaSizeAt(plotIndex);
  return size >= EffectiveSeaMinimum;
end

-- The largest body of non-lake water next to a plot (0 when none).
local function AdjacentSeaSize(plot)
  local largest = 0;
  for direction = 0, DirectionTypes.NUM_DIRECTION_TYPES - 1, 1 do
    local adjacent = Map.GetAdjacentPlot(plot:GetX(), plot:GetY(), direction);
    if adjacent ~= nil then
      local size = SeaSizeAt(adjacent:GetIndex());
      if size > largest then
        largest = size;
      end
    end
  end
  return largest;
end

-- Plots within radius of a plot, the plot itself excluded, with the tile
-- attributes the bias rules read, so later evaluations make no engine calls.
-- The square offset window contains every plot within that hex distance;
-- GetPlotDistance does the real filtering and the seen set guards wrapped
-- duplicates. Counting is order-independent, so the list is not sorted.
local function CollectWithin(centerPlot, radius)
  local centerIndex = centerPlot:GetIndex();
  local centerX = centerPlot:GetX();
  local centerY = centerPlot:GetY();
  local nearby = {};
  local seen = {};

  for dy = -radius, radius do
    for dx = -radius, radius do
      local plot = Map.GetPlotXY(centerX, centerY, dx, dy, radius * 2);
      if plot ~= nil then
        local plotIndex = plot:GetIndex();
        if seen[plotIndex] ~= true then
          seen[plotIndex] = true;
          local distance = Map.GetPlotDistance(centerIndex, plotIndex);
          if distance >= 1 and distance <= radius then
            local resource = -1;
            if plot:GetResourceCount() > 0 then
              resource = plot:GetResourceType();
            end
            nearby[#nearby + 1] = {
              PlotIndex = plotIndex,
              Distance = distance,
              Terrain = plot:GetTerrainType(),
              Feature = plot:GetFeatureType(),
              Resource = resource,
              SeaWater = IsSeaWater(plot, plotIndex)
            };
          end
        end
      end
    end
  end

  return nearby;
end

local function BuildIndexByType(rows, field)
  local byType = {};
  for row in rows() do
    if row[field] ~= nil then
      byType[row[field]] = row.Index;
    end
  end
  return byType;
end

local function AddBiasRow(profiles, civType, tier, kind, name, index, passable)
  if civType == nil or tier == nil then
    return;
  end
  -- A type missing from this ruleset (content not enabled) cannot be matched.
  if kind ~= "RIVER" and index == nil then
    return;
  end
  if kind == "TERRAIN" and name == COAST_TERRAIN then
    kind = "COAST";
  end

  local profile = profiles[civType];
  if profile == nil then
    profile = { CivType = civType, TierRows = {} };
    profiles[civType] = profile;
  end

  local rows = profile.TierRows[tier];
  if rows == nil then
    rows = {};
    profile.TierRows[tier] = rows;
  end

  rows[#rows + 1] = { Kind = kind, Name = name, Index = index, Passable = (passable ~= false) };
end

local function CompareRows(left, right)
  if left.Kind ~= right.Kind then
    return left.Kind < right.Kind;
  end
  return left.Name < right.Name;
end

-- One group per kind in a tier: the indices its rows match, pooled, with the
-- minimum count that satisfies the group. Kinds: TERRAIN, COAST, FEATURE,
-- RESOURCE, RIVER.
local function BuildGroups(rows)
  local byKind = {};
  local kinds = {};
  for r = 1, #rows do
    local row = rows[r];
    local group = byKind[row.Kind];
    if group == nil then
      group = { Kind = row.Kind, Indices = {}, Rare = false, Passable = false, Count = 0 };
      byKind[row.Kind] = group;
      kinds[#kinds + 1] = row.Kind;
    end
    if row.Index ~= nil then
      group.Indices[row.Index] = true;
    end
    if row.Kind == "FEATURE" and RARE_FEATURES[row.Name] == true then
      group.Rare = true;
    end
    if row.Passable then
      group.Passable = true;
    end
    group.Count = group.Count + 1;
  end
  table.sort(kinds);

  local groups = {};
  for k = 1, #kinds do
    local group = byKind[kinds[k]];
    group.AdjacentMinimum = 0;
    if group.Kind == "TERRAIN" then
      group.Minimum = TERRAIN_MINIMUM;
      -- A group of mountains cannot ask for an adjacent one: the stock
      -- validity check allows at most one impassable neighbour, none on a
      -- Balanced start.
      if group.Passable then
        group.AdjacentMinimum = TERRAIN_ADJACENT_MINIMUM;
      end
    elseif group.Kind == "COAST" then
      group.Minimum = COAST_MINIMUM;
    elseif group.Kind == "FEATURE" then
      if group.Rare then
        group.Minimum = RARE_FEATURE_MINIMUM;
      else
        group.Minimum = FEATURE_MINIMUM;
        group.AdjacentMinimum = FEATURE_ADJACENT_MINIMUM;
      end
    elseif group.Kind == "RESOURCE" then
      group.Minimum = RESOURCE_MINIMUM;
    else
      group.Minimum = 1;
    end
    groups[k] = group;
  end
  return groups;
end

local function TierLabel(profile)
  local parts = {};
  for t = 1, #profile.Tiers do
    local tier = profile.Tiers[t];
    local names = {};
    for r = 1, #tier.Rows do
      names[r] = tier.Rows[r].Name;
    end
    parts[t] = "T" .. tostring(tier.Tier) .. ":" .. table.concat(names, "/");
  end
  if #parts == 0 then
    return "none";
  end
  return table.concat(parts, ",");
end

-- One profile per civilization type with bias rows: the tiers sorted by tier
-- number, each with its rows (sorted, for the log) and its groups, the
-- strongest tier (when it is tier 1 to 3) and the required tiers.
local function LoadBiasProfiles()
  local terrainIndex = BuildIndexByType(GameInfo.Terrains, "TerrainType");
  local terrainMountain = {};
  for row in GameInfo.Terrains() do
    if row.TerrainType ~= nil then
      terrainMountain[row.TerrainType] = (row.Mountain == true or row.Mountain == 1);
    end
  end
  local featureIndex = BuildIndexByType(GameInfo.Features, "FeatureType");
  local resourceIndex = BuildIndexByType(GameInfo.Resources, "ResourceType");
  local profiles = {};
  local civTypes = {};

  for row in GameInfo.StartBiasTerrains() do
    AddBiasRow(profiles, row.CivilizationType, row.Tier, "TERRAIN", row.TerrainType, terrainIndex[row.TerrainType], terrainMountain[row.TerrainType] ~= true);
  end
  for row in GameInfo.StartBiasFeatures() do
    AddBiasRow(profiles, row.CivilizationType, row.Tier, "FEATURE", row.FeatureType, featureIndex[row.FeatureType]);
  end
  for row in GameInfo.StartBiasResources() do
    AddBiasRow(profiles, row.CivilizationType, row.Tier, "RESOURCE", row.ResourceType, resourceIndex[row.ResourceType]);
  end
  for row in GameInfo.StartBiasRivers() do
    AddBiasRow(profiles, row.CivilizationType, row.Tier, "RIVER", "RIVER", 0);
  end

  for civType, _ in pairs(profiles) do
    civTypes[#civTypes + 1] = civType;
  end
  table.sort(civTypes);

  for c = 1, #civTypes do
    local profile = profiles[civTypes[c]];
    local tiers = {};
    local tierNumbers = {};
    for tier, _ in pairs(profile.TierRows) do
      tierNumbers[#tierNumbers + 1] = tier;
    end
    table.sort(tierNumbers);
    for t = 1, #tierNumbers do
      local rows = profile.TierRows[tierNumbers[t]];
      table.sort(rows, CompareRows);
      tiers[t] = { Tier = tierNumbers[t], Rows = rows, Groups = BuildGroups(rows) };
    end
    profile.Tiers = tiers;
    profile.TierRows = nil;
    profile.StrongestTier = nil;
    profile.RequiredTiers = {};
    if #tiers > 0 then
      local strongest = tiers[1].Tier;
      if strongest <= STRONGEST_REQUIRED_MAX_TIER then
        profile.StrongestTier = strongest;
      end
      for t = 1, #tiers do
        local tier = tiers[t].Tier;
        if tier <= ALWAYS_REQUIRED_MAX_TIER or (tier == strongest and tier <= STRONGEST_REQUIRED_MAX_TIER) then
          profile.RequiredTiers[#profile.RequiredTiers + 1] = tier;
        end
      end
    end
  end

  -- Tile bonuses, by terrain index; a civilization without bias rows still
  -- gets a profile for its bonus.
  local bonusCivs = {};
  for civType, _ in pairs(CIV_TILE_BONUSES) do
    bonusCivs[#bonusCivs + 1] = civType;
  end
  table.sort(bonusCivs);
  for n = 1, #bonusCivs do
    local civType = bonusCivs[n];
    local bonus = CIV_TILE_BONUSES[civType];
    local names = {};
    for name, _ in pairs(bonus.Terrains) do
      names[#names + 1] = name;
    end
    table.sort(names);
    local byIndex = {};
    local any = false;
    for k = 1, #names do
      local index = terrainIndex[names[k]];
      if index ~= nil then
        byIndex[index] = bonus.Terrains[names[k]];
        any = true;
      end
    end
    if any then
      local profile = profiles[civType];
      if profile == nil then
        profile = { CivType = civType, Tiers = {}, RequiredTiers = {}, StrongestTier = nil };
        profiles[civType] = profile;
      end
      profile.TileBonus = { MaxDistance = bonus.MaxDistance, ByIndex = byIndex };
    end
  end

  -- Desert limits: a civilization without bias rows still gets a profile.
  local desertCivs = {};
  for civType, _ in pairs(CIV_ADJACENT_DESERT_LIMIT) do
    desertCivs[#desertCivs + 1] = civType;
  end
  table.sort(desertCivs);
  for n = 1, #desertCivs do
    local civType = desertCivs[n];
    local profile = profiles[civType];
    if profile == nil then
      profile = { CivType = civType, Tiers = {}, RequiredTiers = {}, StrongestTier = nil };
      profiles[civType] = profile;
    end
    profile.DesertLimit = CIV_ADJACENT_DESERT_LIMIT[civType];
  end

  -- Edge rows: likewise.
  local edgeCivs = {};
  for civType, _ in pairs(CIV_START_EDGE_PERCENT) do
    edgeCivs[#edgeCivs + 1] = civType;
  end
  table.sort(edgeCivs);
  for n = 1, #edgeCivs do
    local civType = edgeCivs[n];
    local profile = profiles[civType];
    if profile == nil then
      profile = { CivType = civType, Tiers = {}, RequiredTiers = {}, StrongestTier = nil };
      profiles[civType] = profile;
    end
    profile.EdgePercent = CIV_START_EDGE_PERCENT[civType];
  end

  -- Strict profiles: a copy with the raised adjacency minimum on the
  -- passable terrain groups, tried before the standard profile; Base points
  -- back to the standard one for the fallback. Built last so the copy
  -- carries the tile bonus, the desert limit and the edge rows.
  local strictCivs = {};
  for civType, _ in pairs(CIV_TERRAIN_ADJACENT_MINIMUM) do
    strictCivs[#strictCivs + 1] = civType;
  end
  table.sort(strictCivs);
  for n = 1, #strictCivs do
    local civType = strictCivs[n];
    local profile = profiles[civType];
    local adjacentMinimum = CIV_TERRAIN_ADJACENT_MINIMUM[civType];
    if profile ~= nil and #profile.Tiers > 0 then
      local strict = {
        CivType = civType, Tiers = {}, RequiredTiers = profile.RequiredTiers, StrongestTier = profile.StrongestTier,
        TileBonus = profile.TileBonus, DesertLimit = profile.DesertLimit, EdgePercent = profile.EdgePercent,
        Base = profile
      };
      local raised = false;
      for t = 1, #profile.Tiers do
        local tier = profile.Tiers[t];
        local groups = {};
        for g = 1, #tier.Groups do
          local group = tier.Groups[g];
          local copy = {
            Kind = group.Kind, Indices = group.Indices, Rare = group.Rare, Passable = group.Passable,
            Count = group.Count, Minimum = group.Minimum, AdjacentMinimum = group.AdjacentMinimum
          };
          if copy.Kind == "TERRAIN" and copy.Passable and copy.AdjacentMinimum < adjacentMinimum then
            copy.AdjacentMinimum = adjacentMinimum;
            raised = true;
          end
          groups[g] = copy;
        end
        strict.Tiers[t] = { Tier = tier.Tier, Rows = tier.Rows, Groups = groups };
      end
      if raised then
        profile.Strict = strict;
      end
    end
  end

  return profiles;
end

-- Matching tiles of a group around a plot: the total within the group's
-- range and the number of them adjacent to the plot.
local function CountGroup(group, plot, nearby)
  if group.Kind == "RIVER" then
    if plot:IsRiver() then
      return 1, 1;
    end
    return 0, 0;
  end

  local count = 0;
  local adjacent = 0;
  if group.Kind == "COAST" then
    for n = 1, #nearby do
      local entry = nearby[n];
      if entry.Distance == 1 and entry.SeaWater then
        count = count + 1;
      end
    end
    return count, count;
  end

  local maxDistance = TERRAIN_RANGE;
  if group.Kind == "RESOURCE" then
    maxDistance = RESOURCE_RANGE;
  end
  local indices = group.Indices;

  for n = 1, #nearby do
    local entry = nearby[n];
    if entry.Distance <= maxDistance then
      local matches = false;
      if group.Kind == "TERRAIN" then
        matches = (indices[entry.Terrain] == true);
      elseif group.Kind == "FEATURE" then
        matches = (indices[entry.Feature] == true);
      else
        matches = (entry.Resource >= 0 and indices[entry.Resource] == true);
      end
      if matches then
        count = count + 1;
        if entry.Distance == 1 then
          adjacent = adjacent + 1;
        end
      end
    end
  end

  return count, adjacent;
end

-- Evaluates a plot against a profile. Returns the satisfied tiers (tier
-- number -> true), the preference score (an integer: the tier weights of
-- every satisfied tier) and each tier's best group count (for the log).
local function EvaluatePlot(profile, plot, nearby)
  local flags = {};
  local counts = {};
  local score = 0;

  for t = 1, #profile.Tiers do
    local tier = profile.Tiers[t];
    local tierSatisfied = false;
    local tierBest = 0;

    for g = 1, #tier.Groups do
      local group = tier.Groups[g];
      local count, adjacent = CountGroup(group, plot, nearby);
      if count >= group.Minimum and adjacent >= group.AdjacentMinimum then
        tierSatisfied = true;
      end
      if count > tierBest then
        tierBest = count;
      end
    end

    if tierSatisfied then
      flags[tier.Tier] = true;
      local weight = TIER_WEIGHT_BASE - tier.Tier;
      if weight < 1 then
        weight = 1;
      end
      -- A tier 3 below a stronger tier is a fallback list, not a wish.
      if tier.Tier == STRONGEST_REQUIRED_MAX_TIER and profile.StrongestTier ~= tier.Tier then
        weight = 0;
      end
      score = score + weight * SCORE_SCALE;
    end
    counts[tier.Tier] = tierBest;
  end

  return flags, score, counts;
end

-- True when every tier in the list is satisfied (an empty list is met), and
-- the number of listed tiers that are.
local function TiersMet(flags, tiers)
  local met = 0;
  for n = 1, #tiers do
    if flags[tiers[n]] == true then
      met = met + 1;
    end
  end
  return met == #tiers, met;
end

local function TierListLabel(tiers)
  if tiers == nil or #tiers == 0 then
    return "none";
  end
  local parts = {};
  for n = 1, #tiers do
    parts[n] = "T" .. tostring(tiers[n]);
  end
  return table.concat(parts, "+");
end

-- A plot is within the preference band when its fertility is at least
-- (100 - PREFERENCE_BAND_PERCENT) percent of the best fertility; with a best
-- fertility of zero or less there is no band.
local function InBand(fertility, bestFertility)
  if bestFertility <= 0 then
    return fertility >= bestFertility;
  end
  return fertility * 100 >= bestFertility * (100 - PREFERENCE_BAND_PERCENT);
end

-- The stock row limit of a major start: a plot within minPercent of the
-- bottom edge or maxPercent of the top edge is rejected, and so is every
-- plot when both limits are 0 rows (the stock expression).
local function RowsAllowed(y, gridHeight, minPercent, maxPercent)
  local maxRows = math.ceil(gridHeight * maxPercent / 100);
  local minRows = math.ceil(gridHeight * minPercent / 100);
  return not (y <= minRows or y > gridHeight - maxRows or (maxRows == 0 and minRows == 0));
end

-- The map script's row limits (START_MIN_Y, START_MAX_Y), read when the plan
-- is made; the edge exception never widens a limit beyond them.
local StockStartRows = { Min = 0, Max = 0 };

-- Whether a plot's row is open to a civilization with this edge percent.
local function EdgeRowsAllowed(y, percent)
  local _, gridHeight = Map.GetGridSize();
  return RowsAllowed(y, gridHeight, math.min(StockStartRows.Min, percent), math.min(StockStartRows.Max, percent));
end

-- The smallest edge percent any listed civilization has (nil: none).
local function SmallestEdgePercent()
  local smallest = nil;
  for _, percent in pairs(CIV_START_EDGE_PERCENT) do
    if smallest == nil or percent < smallest then
      smallest = percent;
    end
  end
  return smallest;
end

-- The stock __GetValidAdjacent for a major start (minor 0), with the row
-- limit and the desert rule separated: returns whether the plot passes the
-- other rules, whether it passes the desert cap, whether its row is within
-- the stock limits, and the desert count (the plot and its six neighbours).
-- The stock function passes a plot only when all three pass. Kept in step
-- with it: the row limits, the impassable and water limits, the desert and
-- snow caps, and the Balanced start's stricter values.
local function ValidAdjacentDetail(self, plot)
  local impassable = 0;
  local water = 0;
  local desert = 0;
  local snow = 0;
  local gridWidth, gridHeight = Map.GetGridSize();
  local terrainType = plot:GetTerrainType();
  if terrainType == g_TERRAIN_TYPE_SNOW or terrainType == g_TERRAIN_TYPE_SNOW_HILLS then
    snow = snow + 1;
  end
  if terrainType == g_TERRAIN_TYPE_DESERT or terrainType == g_TERRAIN_TYPE_DESERT_HILLS then
    desert = desert + 1;
  end
  local rowsOk = RowsAllowed(plot:GetY(), gridHeight, self.uiStartMinY, self.uiStartMaxY);
  for direction = 0, DirectionTypes.NUM_DIRECTION_TYPES - 1, 1 do
    local adjacentPlot = Map.GetAdjacentPlot(plot:GetX(), plot:GetY(), direction);
    if adjacentPlot ~= nil then
      if adjacentPlot:GetX() >= 0 and adjacentPlot:GetY() < gridHeight then
        local adjacentTerrain = adjacentPlot:GetTerrainType();
        if adjacentPlot:IsImpassable() == true then
          impassable = impassable + 1;
        end
        if adjacentPlot:IsWater() == true then
          water = water + 1;
        end
        if adjacentTerrain == g_TERRAIN_TYPE_SNOW or adjacentTerrain == g_TERRAIN_TYPE_SNOW_HILLS then
          snow = snow + 1;
        end
        if adjacentTerrain == g_TERRAIN_TYPE_DESERT or adjacentTerrain == g_TERRAIN_TYPE_DESERT_HILLS then
          desert = desert + 1;
        end
      else
        impassable = impassable + 1;
      end
    end
  end
  local balancedStart = 0;
  if self.uiStartConfig == 1 then
    balancedStart = 1;
  end
  local rejected = false;
  if (impassable >= 2 - balancedStart or (self.landMap == true and impassable >= 2)) and self.waterMap == false then
    rejected = true;
  elseif self.waterMap == true and impassable >= 2 - balancedStart then
    rejected = true;
  elseif water + impassable >= 4 - balancedStart and self.waterMap == false then
    rejected = true;
  elseif water >= 3 - balancedStart then
    rejected = true;
  elseif water >= 4 and self.waterMap == true then
    rejected = true;
  elseif snow > 1 - balancedStart then
    rejected = true;
  end
  local desertRejected = (desert > 2 - balancedStart);
  return not rejected, not desertRejected, rowsOk, desert;
end

-- The natural wonder plots, in index order, read on first use and reset when
-- the regions are planned (natural wonders are placed before the starts).
local NaturalWonderPlots = nil;

-- Whether this generation is a Balanced start (set when the regions are
-- planned; read by the placed line).
local BalancedStart = false;

-- Whether a plot lies within the Balanced natural wonder distance (always
-- false on other starts). self may be nil (the log): BalancedStart decides.
local function NearNaturalWonder(self, plot)
  local balanced = BalancedStart;
  if self ~= nil then
    balanced = (self.uiStartConfig == 1);
  end
  if not balanced or BALANCED_NATURAL_WONDER_DISTANCE <= 0 then
    return false;
  end
  if NaturalWonderPlots == nil then
    NaturalWonderPlots = {};
    for plotIndex = 0, Map.GetPlotCount() - 1 do
      local other = Map.GetPlotByIndex(plotIndex);
      if other ~= nil and other:IsNaturalWonder() then
        NaturalWonderPlots[#NaturalWonderPlots + 1] = plotIndex;
      end
    end
  end
  local plotIndex = plot:GetIndex();
  for n = 1, #NaturalWonderPlots do
    if Map.GetPlotDistance(plotIndex, NaturalWonderPlots[n]) <= BALANCED_NATURAL_WONDER_DISTANCE then
      return true;
    end
  end
  return false;
end

-- The stock __SetStartMajor checks, in the stock order, without the distance
-- check against other majors (applied at pick time against the starts
-- already placed). Returns "ok", "restricted" (fails only the desert cap or
-- the row limit of the adjacency check, or both, usable by a civilization
-- in CIV_ADJACENT_DESERT_LIMIT or CIV_START_EDGE_PERCENT that covers it) or
-- "fail", the desert count, and whether the plot is desert-only and
-- edge-only.
local function CheckPlot(self, plot)
  if plot:IsImpassable() == true then
    return "fail", 0, false, false;
  end
  if plot:IsWater() == true then
    return "fail", 0, false, false;
  end
  if (math.ceil(self.iDefaultNumberMajor * 1.25) + self.iDefaultNumberMinor > self.iNumMinorCivs + self.iNumMajorCivs) then
    if self:__LuxuryBuffer(plot) == false then
      return "fail", 0, false, false;
    end
  end
  if self:__GetWaterCheck(plot) == false then
    return "fail", 0, false, false;
  end
  local rulesOk, desertOk, rowsOk, desert = ValidAdjacentDetail(self, plot);
  if not rulesOk then
    return "fail", desert, false, false;
  end
  if not rowsOk then
    local smallest = SmallestEdgePercent();
    if smallest == nil or not EdgeRowsAllowed(plot:GetY(), smallest) then
      return "fail", desert, false, false;
    end
  end
  if self:__NaturalWonderBuffer(plot, false) == false then
    return "fail", desert, false, false;
  end
  if plot:GetResourceCount() > 0 and not self:__BonusResource(plot) then
    return "fail", desert, false, false;
  end
  if plot:GetFeatureType() == g_FEATURE_OASIS then
    return "fail", desert, false, false;
  end
  if desertOk and rowsOk then
    if self:__GetValidAdjacent(plot, 0) ~= true and RoseBetterStarts.AdjacencyMismatchPrinted ~= true then
      -- The ported check and the instance's own disagree: another mod may
      -- have replaced __GetValidAdjacent. Printed once; the port stands.
      RoseBetterStarts.AdjacencyMismatchPrinted = true;
      print("RBS_BIAS_CHECK_MISMATCH plot=" .. tostring(plot:GetIndex()));
    end
    return "ok", desert, false, false;
  end
  return "restricted", desert, not desertOk, not rowsOk;
end

-- The stock __MajorCivBuffer rejects a plot within this distance of another
-- major's start (distance <= limit).
local function MajorBufferLimit()
  local maxStart = GlobalParameters.START_DISTANCE_MAJOR_CIVILIZATION or 9;
  local range = GlobalParameters.START_DISTANCE_RANGE_MAJOR or 2;
  return maxStart - range;
end

local function FarFromPlaced(plotIndex, placedPlots, limit)
  for n = 1, #placedPlots do
    if Map.GetPlotDistance(plotIndex, placedPlots[n]:GetIndex()) <= limit then
      return false;
    end
  end
  return true;
end

-- The neighbourhood fertility of a plot: the engine's per-plot fertility of
-- the plot and of every plot within FERTILITY_RING_RADIUS, the plot and its
-- first ring at double weight. Water plots count with their own (small)
-- value. Read once per candidate at planning time; nothing the picks change
-- (a bonus resource removed under a start, food and production added next
-- to it) lies within reach of a candidate that keeps the stock distance.
local function RingFertility(self, plot)
  local centerIndex = plot:GetIndex();
  local total = 2 * self:__BaseFertility(centerIndex);
  if FERTILITY_RING_RADIUS <= 0 then
    return total;
  end
  local centerX = plot:GetX();
  local centerY = plot:GetY();
  local seen = {};
  seen[centerIndex] = true;
  for dy = -FERTILITY_RING_RADIUS, FERTILITY_RING_RADIUS do
    for dx = -FERTILITY_RING_RADIUS, FERTILITY_RING_RADIUS do
      local other = Map.GetPlotXY(centerX, centerY, dx, dy, FERTILITY_RING_RADIUS * 2);
      if other ~= nil then
        local otherIndex = other:GetIndex();
        if seen[otherIndex] ~= true then
          seen[otherIndex] = true;
          local distance = Map.GetPlotDistance(centerIndex, otherIndex);
          if distance >= 1 and distance <= FERTILITY_RING_RADIUS then
            local weight = 1;
            if distance == 1 then
              weight = 2;
            end
            total = total + weight * self:__BaseFertility(otherIndex);
          end
        end
      end
    end
  end
  return total;
end

-- The centre of a region: the region's passable land plot nearest the
-- average of their hex coordinates, the lower plot index on a tie; nil when
-- the region has no passable land. On a map that wraps east-west the columns
-- are read from just after the widest run of columns holding none of the
-- region's land (the lowest such run on a tie), so a region across the seam
-- averages as one piece and a wide region is never folded; on a map that
-- does not wrap they are read as they are. All in integers (distances to the
-- average are compared multiplied by the plot count), so every machine
-- agrees.
local function RegionCentre(plotIndices)
  if plotIndices == nil then
    return nil;
  end
  local width = Map.GetGridSize();
  local wraps = true;
  if Map.IsWrapX ~= nil then
    wraps = (Map.IsWrapX() == true);
  end
  local plots = {};
  local used = {};
  for n = 1, #plotIndices do
    local plot = Map.GetPlotByIndex(plotIndices[n]);
    if plot ~= nil and plot:IsWater() ~= true and plot:IsImpassable() ~= true then
      plots[#plots + 1] = { PlotIndex = plotIndices[n], X = plot:GetX(), Y = plot:GetY() };
      used[plot:GetX()] = true;
    end
  end
  -- The column the unwrapped reading starts from.
  local cut = 0;
  if wraps then
    local bestStart = nil;
    local bestLength = 0;
    for start = 0, width - 1 do
      local before = (start - 1 + width) % width;
      if used[start] ~= true and used[before] == true then
        local length = 0;
        while length < width and used[(start + length) % width] ~= true do
          length = length + 1;
        end
        if length > bestLength then
          bestLength = length;
          bestStart = start;
        end
      end
    end
    if bestStart ~= nil then
      cut = (bestStart + bestLength) % width;
    end
  end
  local land = {};
  local sumQ = 0;
  local sumR = 0;
  for n = 1, #plots do
    local entry = plots[n];
    local x = entry.X;
    if wraps then
      x = (x - cut + width) % width;
    end
    local q = x - math.floor(entry.Y / 2);
    land[#land + 1] = { PlotIndex = entry.PlotIndex, Q = q, R = entry.Y };
    sumQ = sumQ + q;
    sumR = sumR + entry.Y;
  end
  local count = #land;
  local best = nil;
  local bestDistance = nil;
  for n = 1, count do
    local entry = land[n];
    local dq = count * entry.Q - sumQ;
    local dr = count * entry.R - sumR;
    local distance = math.max(math.abs(dq), math.abs(dr), math.abs(dq + dr));
    if bestDistance == nil or distance < bestDistance
      or (distance == bestDistance and entry.PlotIndex < best) then
      best = entry.PlotIndex;
      bestDistance = distance;
    end
  end
  return best;
end

-- For the offline tests.
RoseBetterStarts.RegionCentre = RegionCentre;
-- The neighbours of a plot a coast bias counts (sea water of a large enough
-- body), through the same tile reading the bias rules use.
RoseBetterStarts.CoastNeighbourCount = function(plotIndex)
  local nearby = CollectWithin(Map.GetPlotByIndex(plotIndex), 1);
  local count = 0;
  for n = 1, #nearby do
    if nearby[n].Distance == 1 and nearby[n].SeaWater then
      count = count + 1;
    end
  end
  return count;
end;

-- The region centres PlanMajorRegions found, by region index (for the log).
local RegionCentres = {};

-- A plot's distance from a region's recorded centre; -1 without one.
local function CentreDistanceOf(regionIndex, plotIndex)
  local centre = nil;
  if regionIndex ~= nil then
    centre = RegionCentres[regionIndex];
  end
  if centre == nil or plotIndex == nil then
    return -1;
  end
  return Map.GetPlotDistance(plotIndex, centre);
end

-- Valid plots of one region by neighbourhood fertility, then plot index; at
-- most MAX_CANDIDATES_PER_REGION of them. The engine's single-plot value
-- and its region-weighted value are kept for the log; each candidate's
-- distance from the region's centre (CentreDistance, 0 without a centre)
-- serves the centre preference. Returns the candidates and the centre.
local function CollectRegionCandidates(self, regionIndex, plotIndices)
  local candidates = {};
  if plotIndices == nil then
    return candidates, nil;
  end
  local centre = RegionCentre(plotIndices);

  -- Validity first (cheap engine checks), the ring value only for the
  -- plots that pass.
  local valid = {};
  for n = 1, #plotIndices do
    local plotIndex = plotIndices[n];
    local plot = Map.GetPlotByIndex(plotIndex);
    if plot ~= nil then
      local status, desert, desertOnly, edgeOnly = CheckPlot(self, plot);
      if status ~= "fail" then
        valid[#valid + 1] = {
          Plot = plot,
          PlotIndex = plotIndex,
          Y = plot:GetY(),
          Terrain = plot:GetTerrainType(),
          Fertility = RingFertility(self, plot),
          PlotFertility = self:__BaseFertility(plotIndex),
          Weighted = self:__WeightedFertility(plotIndex, regionIndex, true),
          Nearby = nil,
          Blocked = false,
          DesertOnly = desertOnly,
          DesertCount = desert,
          EdgeOnly = edgeOnly,
          NearWonder = NearNaturalWonder(self, plot),
          CentreDistance = (centre ~= nil) and Map.GetPlotDistance(plotIndex, centre) or 0
        };
      end
    end
  end
  table.sort(valid, function(left, right)
    if left.Fertility == right.Fertility then
      return left.PlotIndex < right.PlotIndex;
    end
    return left.Fertility > right.Fertility;
  end);

  for n = 1, #valid do
    if #candidates >= MAX_CANDIDATES_PER_REGION then
      break;
    end
    candidates[#candidates + 1] = valid[n];
  end

  return candidates, centre;
end

local function RobustnessKey(best)
  local count = best.SatisfyingCount or 0;
  if count > REGION_ROBUSTNESS_CAP then
    count = REGION_ROBUSTNESS_CAP;
  end
  return count;
end

-- Whether a civilization may take a candidate: every civilization may take
-- a plot that passes the stock checks; a plot that fails the stock desert
-- cap is open to a civilization whose DesertLimit covers its count, and a
-- plot outside the stock rows to one whose EdgePercent covers its row (a
-- plot failing both needs both).
local function AllowedFor(profile, candidate)
  if candidate.DesertOnly == true then
    local limit = profile.DesertLimit;
    if limit == nil or (candidate.DesertCount or 0) > limit then
      return false;
    end
  end
  if candidate.EdgeOnly == true then
    local percent = profile.EdgePercent;
    if percent == nil or not EdgeRowsAllowed(candidate.Y, percent) then
      return false;
    end
  end
  return true;
end

-- A civilization's tile bonus at a candidate: its bonus value for the plot's
-- own terrain (double weight) and for each plot within the bonus distance
-- (double weight in the first ring), from the cached nearby tiles.
local function TileBonusFor(profile, candidate)
  local bonus = profile.TileBonus;
  if bonus == nil then
    return 0;
  end
  local total = 0;
  local own = bonus.ByIndex[candidate.Terrain];
  if own ~= nil then
    total = total + 2 * own;
  end
  local nearby = candidate.Nearby or {};
  for n = 1, #nearby do
    local entry = nearby[n];
    if entry.Distance <= bonus.MaxDistance and entry.Distance <= FERTILITY_RING_RADIUS then
      local value = bonus.ByIndex[entry.Terrain];
      if value ~= nil then
        local weight = 1;
        if entry.Distance == 1 then
          weight = 2;
        end
        total = total + weight * value;
      end
    end
  end
  return total;
end

-- A candidate's distance from its region's centre, less CENTRE_SLACK.
local function CentreKey(entry)
  local distance = entry.Candidate.CentreDistance or 0;
  if distance <= CENTRE_SLACK then
    return 0;
  end
  return distance - CENTRE_SLACK;
end

-- The best candidate for a profile with the given enforced tiers; with
-- placedPlots, only candidates that keep the stock distance from them.
-- Plots meeting the most enforced tiers come first (all of them when
-- possible); among them, the plots within the preference band of the best
-- fertility compete by preference score, then (CENTRE_PREFERENCE) nearness
-- to the region's centre, then fertility, then plot index.
-- The result carries BestFertility (the fertility the civilization could
-- have had without preferences), MetCount (the enforced tiers met) and
-- SatisfyingCount (plots at that level). With a crowding function (pick
-- time), the plots within the band are compared by the regions they would
-- box in before the preference score, and by the share of other regions'
-- satisfying plots they block after it.
local function BestCandidateForCiv(profile, candidates, placedPlots, limit, enforcedTiers, crowding)
  local evaluated = {};
  local bestMet = -1;

  for n = 1, #candidates do
    local candidate = candidates[n];
    if AllowedFor(profile, candidate) and (placedPlots == nil or FarFromPlaced(candidate.PlotIndex, placedPlots, limit)) then
      if candidate.Nearby == nil then
        candidate.Nearby = CollectWithin(candidate.Plot, TERRAIN_RANGE);
      end
      local flags, score, counts = EvaluatePlot(profile, candidate.Plot, candidate.Nearby);
      local satisfied, met = TiersMet(flags, enforcedTiers);
      if met > bestMet then
        bestMet = met;
      end
      local requiredCount = 0;
      if enforcedTiers[1] ~= nil then
        requiredCount = counts[enforcedTiers[1]] or 0;
      end
      local bonus = TileBonusFor(profile, candidate);
      evaluated[#evaluated + 1] = {
        Candidate = candidate,
        Satisfied = satisfied,
        MetCount = met,
        Score = score,
        Fertility = candidate.Fertility + bonus,
        Bonus = bonus,
        PlotIndex = candidate.PlotIndex,
        RequiredCount = requiredCount
      };
    end
  end
  if #evaluated == 0 then
    return nil;
  end

  local satisfyingCount = 0;
  for n = 1, #evaluated do
    local entry = evaluated[n];
    if entry.MetCount == bestMet then
      satisfyingCount = satisfyingCount + 1;
    end
  end

  -- On a Balanced start, plots near a natural wonder count only when no plot
  -- at the best level is clear of one (biases outrank the distance).
  local clearAtLevel = false;
  for n = 1, #evaluated do
    local entry = evaluated[n];
    if entry.MetCount == bestMet and entry.Candidate.NearWonder ~= true then
      clearAtLevel = true;
      break;
    end
  end
  local function AtLevel(entry)
    return entry.MetCount == bestMet and (not clearAtLevel or entry.Candidate.NearWonder ~= true);
  end

  local bestFertility = nil;
  for n = 1, #evaluated do
    local entry = evaluated[n];
    if AtLevel(entry) and (bestFertility == nil or entry.Fertility > bestFertility) then
      bestFertility = entry.Fertility;
    end
  end

  local contenders = {};
  for n = 1, #evaluated do
    local entry = evaluated[n];
    if AtLevel(entry) and InBand(entry.Fertility, bestFertility) then
      entry.Boxes = 0;
      entry.Damage = 0;
      if crowding ~= nil then
        entry.Boxes, entry.Damage = crowding(entry.Candidate);
      end
      contenders[#contenders + 1] = entry;
    end
  end

  local best = nil;
  for n = 1, #contenders do
    local entry = contenders[n];
    local better = false;
    if best == nil then
      better = true;
    elseif entry.Boxes ~= best.Boxes then
      better = entry.Boxes < best.Boxes;
    elseif entry.Score ~= best.Score then
      better = entry.Score > best.Score;
    elseif entry.Damage ~= best.Damage then
      better = entry.Damage < best.Damage;
    elseif CENTRE_PREFERENCE and CentreKey(entry) ~= CentreKey(best) then
      better = CentreKey(entry) < CentreKey(best);
    elseif entry.Fertility ~= best.Fertility then
      better = entry.Fertility > best.Fertility;
    else
      better = entry.PlotIndex < best.PlotIndex;
    end
    if better then
      best = entry;
    end
  end
  best.BestFertility = bestFertility;
  best.SatisfyingCount = satisfyingCount;
  return best;
end

-- The greedy region comparison: true when left ranks above right.
local function BetterRegion(left, right)
  if left.Satisfied ~= right.Satisfied then
    return left.Satisfied == true;
  elseif (left.Level or 0) ~= (right.Level or 0) then
    return (left.Level or 0) > (right.Level or 0);
  elseif left.MetCount ~= right.MetCount then
    return left.MetCount > right.MetCount;
  elseif RobustnessKey(left) ~= RobustnessKey(right) then
    return RobustnessKey(left) > RobustnessKey(right);
  elseif left.BestFertility ~= right.BestFertility then
    return left.BestFertility > right.BestFertility;
  elseif left.Score ~= right.Score then
    return left.Score > right.Score;
  elseif left.Fertility ~= right.Fertility then
    return left.Fertility > right.Fertility;
  end
  return false;
end

local function CompareCivs(left, right)
  local leftRequired = (#left.Enforced > 0);
  local rightRequired = (#right.Enforced > 0);
  if leftRequired ~= rightRequired then
    return leftRequired;
  end
  if leftRequired then
    -- A human with a bias to meet picks before an AI with one.
    if left.Human ~= right.Human then
      return left.Human;
    end
    if left.Options ~= right.Options then
      return left.Options < right.Options;
    end
    if left.Profile.StrongestTier ~= right.Profile.StrongestTier then
      return left.Profile.StrongestTier < right.Profile.StrongestTier;
    end
  end
  if left.Key ~= right.Key then
    return left.Key < right.Key;
  end
  return left.PlayerID < right.PlayerID;
end

local function GetSeed()
  if RoseBetterStarts.GetMapSeed ~= nil then
    return RoseBetterStarts.GetMapSeed();
  end
  return 0;
end

local function GetKey(seed, playerID, listIndex)
  if RoseBetterStarts.GetTieBreakKey ~= nil then
    return RoseBetterStarts.GetTieBreakKey(seed, playerID + 1, 7, listIndex);
  end
  return listIndex;
end

-- Plans every major's region. Called once, from the first __SetStartMajor
-- call, when the stock script has built majorList and divided the regions
-- but placed nobody yet. The plot inside each region is chosen later, when
-- the stock loop reaches that region (RoseSetStartMajor), so the stock
-- distance check sees exactly the starts the stock pick would have seen.
local function PlanMajorRegions(self, firstRegionIndex, firstRegionPlots)
  local profiles = LoadBiasProfiles();
  local seed = GetSeed();
  local regionCount = self.iNumMajorCivs;
  local regions = {};
  local candidateTotal = 0;
  StockStartRows = { Min = self.uiStartMinY or 0, Max = self.uiStartMaxY or 0 };
  RegionCentres = {};
  SeaSizes = nil;
  NaturalWonderPlots = nil;
  BalancedStart = (self.uiStartConfig == 1);

  for r = 0, regionCount - 1 do
    local plotIndices = nil;
    if r == firstRegionIndex then
      plotIndices = firstRegionPlots;
    else
      plotIndices = StartPositioner.GetMajorCivStartPlots(r);
    end
    local candidates, centre = CollectRegionCandidates(self, r, plotIndices);
    RegionCentres[r] = centre;
    candidateTotal = candidateTotal + #candidates;
    regions[r] = { Index = r, Candidates = candidates };
    local weightedPositive = 0;
    local desertOnly = 0;
    local edgeOnly = 0;
    for n = 1, #candidates do
      if (candidates[n].Weighted or 0) > 0 then
        weightedPositive = weightedPositive + 1;
      end
      if candidates[n].DesertOnly then
        desertOnly = desertOnly + 1;
      end
      if candidates[n].EdgeOnly then
        edgeOnly = edgeOnly + 1;
      end
    end
    local plotCount = 0;
    if plotIndices ~= nil then
      plotCount = #plotIndices;
    end
    print(
      "RBS_BIAS_REGION region=" .. tostring(r)
      .. " plots=" .. tostring(plotCount)
      .. " candidates=" .. tostring(#candidates)
      .. " weighted_positive=" .. tostring(weightedPositive)
      .. " desert_only=" .. tostring(desertOnly)
      .. " edge_only=" .. tostring(edgeOnly)
      .. " centre=" .. tostring(centre or -1)
    );
  end

  print(
    "RBS_BIAS_BEGIN version=" .. tostring(BIAS_VERSION)
    .. " majors=" .. tostring(regionCount)
    .. " regions=" .. tostring(regionCount)
    .. " candidates=" .. tostring(candidateTotal)
    .. " always_required_max_tier=" .. tostring(ALWAYS_REQUIRED_MAX_TIER)
    .. " strongest_required_max_tier=" .. tostring(STRONGEST_REQUIRED_MAX_TIER)
    .. " band=" .. tostring(PREFERENCE_BAND_PERCENT)
  );

  -- Each civilization's best candidate per region, evaluated once (no
  -- distance check at planning time, so the greedy pass can reuse it).
  local civs = {};
  for listIndex = 1, regionCount do
    local playerID = self.majorList[listIndex];
    local civType = "UNKNOWN";
    if PlayerConfigurations ~= nil and PlayerConfigurations[playerID] ~= nil then
      civType = PlayerConfigurations[playerID]:GetCivilizationTypeName() or "UNKNOWN";
    end
    -- From the shared lobby configuration, the same on every machine.
    local human = false;
    if PlayerConfigurations ~= nil and PlayerConfigurations[playerID] ~= nil
      and PlayerConfigurations[playerID].IsHuman ~= nil then
      human = (PlayerConfigurations[playerID]:IsHuman() == true);
    end
    local profile = profiles[civType] or EMPTY_PROFILE;
    local required = profile.RequiredTiers;
    local strongest = {};
    if profile.StrongestTier ~= nil then
      strongest[1] = profile.StrongestTier;
    end

    -- Regions with a valid plot meeting every required tier, and regions
    -- meeting the strongest tier alone (the fallback requirement).
    local bestAll = {};
    local optionsAll = 0;
    local bestStrong = {};
    local optionsStrong = 0;
    for r = 0, regionCount - 1 do
      local best = BestCandidateForCiv(profile, regions[r].Candidates, nil, 0, required);
      bestAll[r] = best;
      if #required > 0 and best ~= nil and best.Satisfied then
        optionsAll = optionsAll + 1;
      end
      if #required > 1 then
        best = BestCandidateForCiv(profile, regions[r].Candidates, nil, 0, strongest);
      end
      bestStrong[r] = best;
      if #strongest > 0 and best ~= nil and best.Satisfied then
        optionsStrong = optionsStrong + 1;
      end
    end

    -- The strict profile (a raised adjacency minimum) ranks above the
    -- standard one: a region's record is its strict best when that is
    -- satisfied (Level 2), else its standard best (Level 1 when satisfied,
    -- 0 otherwise), so the plan prefers a strict region, then a standard
    -- one, and never trades the standard one for a region with nothing.
    local optionsStrict = 0;
    local strictProfile = profile.Strict;
    if strictProfile ~= nil and #required > 0 and optionsAll > 0 then
      local merged = {};
      for r = 0, regionCount - 1 do
        local strictBest = BestCandidateForCiv(strictProfile, regions[r].Candidates, nil, 0, required);
        local chosen = bestAll[r];
        local level = 0;
        if strictBest ~= nil and strictBest.Satisfied then
          chosen = strictBest;
          level = 2;
          optionsStrict = optionsStrict + 1;
        elseif chosen ~= nil and chosen.Satisfied then
          level = 1;
        end
        if chosen ~= nil then
          chosen.Level = level;
        end
        merged[r] = chosen;
      end
      bestAll = merged;
    end

    local enforced = {};
    local enforceMode = "no";
    local bestByRegion = bestAll;
    local options = 0;
    if #required > 0 and optionsAll > 0 then
      enforced = required;
      enforceMode = "all";
      options = optionsAll;
    elseif #strongest > 0 and optionsStrong > 0 then
      enforced = strongest;
      enforceMode = "strongest";
      bestByRegion = bestStrong;
      options = optionsStrong;
    elseif #required > 0 then
      -- Nothing enforceable on this map: evaluate with no requirement, so
      -- the pick is by fertility and preference like an unbiased civ's.
      bestByRegion = {};
      for r = 0, regionCount - 1 do
        bestByRegion[r] = BestCandidateForCiv(profile, regions[r].Candidates, nil, 0, enforced);
      end
    end

    civs[#civs + 1] = {
      ListIndex = listIndex,
      PlayerID = playerID,
      CivType = civType,
      Profile = profile,
      Enforced = enforced,
      EnforceMode = enforceMode,
      BestByRegion = bestByRegion,
      Options = options,
      OptionsAll = optionsAll,
      OptionsStrongest = optionsStrong,
      OptionsStrict = optionsStrict,
      Strict = strictProfile,
      Human = human,
      Key = GetKey(seed, playerID, listIndex)
    };
  end
  table.sort(civs, CompareCivs);

  -- The best free region for a civilization: the greedy choice. Every free
  -- region without a valid plot ranks last (the stock pick decides there).
  local function ChooseRegion(civ, regionUsed)
    local chosenRegion = nil;
    local chosenBest = nil;
    for r = 0, regionCount - 1 do
      if regionUsed[r] ~= true then
        local best = civ.BestByRegion[r];
        if best ~= nil and (chosenBest == nil or BetterRegion(best, chosenBest)) then
          chosenRegion = r;
          chosenBest = best;
        end
      end
    end
    if chosenRegion == nil then
      for r = 0, regionCount - 1 do
        if regionUsed[r] ~= true then
          chosenRegion = r;
          break;
        end
      end
    end
    return chosenRegion;
  end

  -- Greedy pass: each civilization, in order, takes the best free region.
  local greedyRegion = {};
  local regionUsed = {};
  for n = 1, #civs do
    local r = ChooseRegion(civs[n], regionUsed);
    greedyRegion[n] = r;
    if r ~= nil then
      regionUsed[r] = true;
    end
  end

  -- Matching pass: a civilization the greedy pass left without a satisfying
  -- region looks for one through augmenting paths (a civilization on the
  -- path moves only to another region that satisfies it), so the number of
  -- civilizations with a satisfying region is the largest possible. Seeded
  -- with the greedy result, so nothing moves unless a civilization gains.
  local function Satisfies(civ, r)
    local best = civ.BestByRegion[r];
    return #civ.Enforced > 0 and best ~= nil and best.Satisfied == true;
  end
  local orders = {};
  for n = 1, #civs do
    local civ = civs[n];
    local list = {};
    for r = 0, regionCount - 1 do
      if Satisfies(civ, r) then
        list[#list + 1] = r;
      end
    end
    table.sort(list, function(a, b)
      local left = civ.BestByRegion[a];
      local right = civ.BestByRegion[b];
      if BetterRegion(left, right) then
        return true;
      elseif BetterRegion(right, left) then
        return false;
      end
      return a < b;
    end);
    orders[n] = list;
  end
  local owner = {};
  local matched = {};
  for n = 1, #civs do
    local r = greedyRegion[n];
    if r ~= nil and Satisfies(civs[n], r) then
      owner[r] = n;
      matched[n] = r;
    end
  end
  local function Augment(n, seen)
    local list = orders[n];
    for k = 1, #list do
      local r = list[k];
      if seen[r] ~= true then
        seen[r] = true;
        if owner[r] == nil or Augment(owner[r], seen) then
          owner[r] = n;
          matched[n] = r;
          return true;
        end
      end
    end
    return false;
  end
  for n = 1, #civs do
    if matched[n] == nil and #orders[n] > 0 then
      Augment(n, {});
    end
  end

  -- Final regions: matched civilizations keep their matched region; the
  -- others choose among the rest, in order, as in the greedy pass.
  regionUsed = {};
  local finalRegion = {};
  for n = 1, #civs do
    if matched[n] ~= nil then
      finalRegion[n] = matched[n];
      regionUsed[matched[n]] = true;
    end
  end
  for n = 1, #civs do
    if finalRegion[n] == nil then
      local r = ChooseRegion(civs[n], regionUsed);
      finalRegion[n] = r;
      if r ~= nil then
        regionUsed[r] = true;
      end
    end
  end

  local plan = { ByRegion = {}, ByListIndex = {}, Order = {}, RegionCount = regionCount, Civs = civs };

  for n = 1, #civs do
    local civ = civs[n];
    local chosenRegion = finalRegion[n];
    local planLabel = "greedy";
    if chosenRegion ~= greedyRegion[n] then
      planLabel = "matched";
    end
    -- A civilization with a strict profile is judged by it when its region
    -- satisfies the strict rule, by the standard profile otherwise.
    local entryProfile = civ.Profile;
    local entryMode = civ.EnforceMode;
    local entryLevel = "-";
    if civ.Strict ~= nil and civ.EnforceMode == "all" and chosenRegion ~= nil then
      local best = civ.BestByRegion[chosenRegion];
      if best ~= nil and best.Level == 2 then
        entryProfile = civ.Strict;
        entryMode = "strict";
        entryLevel = "strict";
      else
        entryLevel = "standard";
      end
    end

    print(
      "RBS_BIAS player=" .. tostring(civ.PlayerID)
      .. " civ=" .. tostring(civ.CivType)
      .. " order=" .. tostring(n)
      .. " tiers=" .. TierLabel(civ.Profile)
      .. " required=" .. TierListLabel(civ.Profile.RequiredTiers)
      .. " enforced=" .. tostring(entryMode)
      .. " options=" .. tostring(civ.Options)
      .. " options_all=" .. tostring(civ.OptionsAll)
      .. " options_strongest=" .. tostring(civ.OptionsStrongest)
      .. " options_strict=" .. tostring(civ.OptionsStrict)
      .. " region=" .. tostring(chosenRegion or -1)
      .. " plan=" .. planLabel
      .. " level=" .. entryLevel
      .. " human=" .. YesNo(civ.Human)
    );

    plan.Order[#plan.Order + 1] = civ.ListIndex;
    if chosenRegion ~= nil then
      local entry = {
        ListIndex = civ.ListIndex,
        PlayerID = civ.PlayerID,
        CivType = civ.CivType,
        Profile = entryProfile,
        Enforced = civ.Enforced,
        EnforceMode = entryMode,
        Level = entryLevel,
        Region = chosenRegion,
        Candidates = regions[chosenRegion].Candidates,
        Plot = nil,
        BasePlot = nil,
        Satisfied = false,
        Score = 0,
        Fertility = 0,
        BestFertility = 0,
        RequiredCount = 0,
        Mode = "BASE",
        Forced = false
      };
      plan.ByRegion[chosenRegion] = entry;
      plan.ByListIndex[civ.ListIndex] = entry;

      -- The region's plots that satisfy its civilization's enforced tiers
      -- (every valid plot for an unenforced one): what the look-ahead
      -- protects for this region while earlier regions pick.
      local satisfying = {};
      local satisfyingBase = nil;
      if entry.Profile.Base ~= nil then
        satisfyingBase = {};
      end
      local candidates = entry.Candidates;
      for c = 1, #candidates do
        local candidate = candidates[c];
        local keep = AllowedFor(entry.Profile, candidate);
        if keep and #entry.Enforced > 0 then
          if candidate.Nearby == nil then
            candidate.Nearby = CollectWithin(candidate.Plot, TERRAIN_RANGE);
          end
          local flags = EvaluatePlot(entry.Profile, candidate.Plot, candidate.Nearby);
          keep = TiersMet(flags, entry.Enforced);
          if satisfyingBase ~= nil and not keep then
            -- Plots that meet the standard rule but not the strict one: the
            -- look-ahead's second line of protection for this region.
            local baseFlags = EvaluatePlot(entry.Profile.Base, candidate.Plot, candidate.Nearby);
            if TiersMet(baseFlags, entry.Enforced) then
              satisfyingBase[#satisfyingBase + 1] = candidate;
            end
          end
        end
        if keep then
          satisfying[#satisfying + 1] = candidate;
        end
      end
      entry.Satisfying = satisfying;
      entry.SatisfyingBase = satisfyingBase;
    end
  end

  return plan;
end

-- After a start is placed, the candidates of every unplaced region within
-- the stock buffer of it are marked blocked, so the look-ahead knows which
-- satisfying plots each region still has.
local function MarkBlocked(plan, plotIndex, limit)
  for r = 0, plan.RegionCount - 1 do
    local entry = plan.ByRegion[r];
    if entry ~= nil and entry.Plot == nil and entry.BasePlot == nil then
      local candidates = entry.Candidates;
      for n = 1, #candidates do
        local candidate = candidates[n];
        if candidate.Blocked ~= true and Map.GetPlotDistance(plotIndex, candidate.PlotIndex) <= limit then
          candidate.Blocked = true;
        end
      end
    end
  end
end

-- The crowding measure for one pick: for a candidate, how many unplaced
-- regions it would leave without any live plot (boxes), and the share of
-- the live plots of the scarce regions it would block, in thousandths,
-- summed (damage). A region's live plots are its satisfying plots outside
-- the buffer of the starts placed so far; a region with none left (its
-- civilization will be UNMET) is protected through its remaining valid
-- plots instead, so it still gets a start of its own rather than the stock
-- fallback. Regions with nothing left are skipped. A hex distance is at
-- least the row difference, which filters most pairs before the engine
-- call.
local function Unblocked(list, profile)
  local live = {};
  for n = 1, #list do
    if list[n].Blocked ~= true and (profile == nil or AllowedFor(profile, list[n])) then
      live[#live + 1] = list[n];
    end
  end
  return live;
end

local function CrowdingFor(plan, regionIndex, limit)
  local groups = {};
  for r = 0, plan.RegionCount - 1 do
    local entry = plan.ByRegion[r];
    if entry ~= nil and r ~= regionIndex and entry.Plot == nil and entry.BasePlot == nil then
      local live = Unblocked(entry.Satisfying or {});
      if #live == 0 and entry.SatisfyingBase ~= nil then
        live = Unblocked(entry.SatisfyingBase);
      end
      if #live == 0 then
        live = Unblocked(entry.Candidates or {}, entry.Profile or EMPTY_PROFILE);
      end
      if #live > 0 then
        groups[#groups + 1] = live;
      end
    end
  end
  if #groups == 0 then
    return nil;
  end

  return function(candidate)
    local boxes = 0;
    local damage = 0;
    local y = candidate.Y;
    local plotIndex = candidate.PlotIndex;
    for g = 1, #groups do
      local live = groups[g];
      local blocked = 0;
      for n = 1, #live do
        local other = live[n];
        if math.abs(other.Y - y) <= limit and Map.GetPlotDistance(plotIndex, other.PlotIndex) <= limit then
          blocked = blocked + 1;
        end
      end
      if blocked == #live then
        boxes = boxes + 1;
      end
      if #live <= CROWDING_SCARCE_LIVE then
        damage = damage + math.floor(blocked * CROWDING_SCALE / #live);
      end
    end
    return boxes, damage;
  end;
end

-- The first stock validity check a plot fails, in the stock order, or
-- "none". Used to describe the stock fallback plot, which fails at least
-- one of them; "none" would mean the candidate filter and the stock checks
-- disagree.
local function FirstFailedCheck(self, plot, limit)
  if plot:IsImpassable() == true then
    return "impassable";
  end
  if plot:IsWater() == true then
    return "water";
  end
  if not FarFromPlaced(plot:GetIndex(), self.majorStartPlots, limit) then
    return "major_buffer";
  end
  if (math.ceil(self.iDefaultNumberMajor * 1.25) + self.iDefaultNumberMinor > self.iNumMinorCivs + self.iNumMajorCivs) then
    if self:__LuxuryBuffer(plot) == false then
      return "luxury";
    end
  end
  if self:__GetWaterCheck(plot) == false then
    return "water_access";
  end
  if self:__GetValidAdjacent(plot, 0) == false then
    return "adjacent";
  end
  if self:__NaturalWonderBuffer(plot, false) == false then
    return "natural_wonder";
  end
  if plot:GetResourceCount() > 0 and not self:__BonusResource(plot) then
    return "resource";
  end
  if plot:GetFeatureType() == g_FEATURE_OASIS then
    return "oasis";
  end
  return "none";
end

-- The candidates of a region as the stock loop sees that region now: only
-- plots in the list the stock loop passes for it (the plan read every
-- region before the stock loop marked any region used; the lists are not
-- expected to change, this guards the assumption).
local function CandidatesForPick(self, entry, plots, regionIndex)
  local picked = {};
  if plots == nil then
    return picked;
  end
  local allowed = {};
  for n = 1, #plots do
    allowed[plots[n]] = true;
  end
  for n = 1, #entry.Candidates do
    local candidate = entry.Candidates[n];
    if allowed[candidate.PlotIndex] == true then
      picked[#picked + 1] = candidate;
    end
  end
  return picked;
end

local function PrintPlaced(entry, plot)
  local plotIndex = -1;
  if plot ~= nil then
    plotIndex = plot:GetIndex();
  end
  local spacing = "stock";
  if entry.Forced then
    spacing = "forced";
  end
  print(
    "RBS_BIAS_PLACED player=" .. tostring(entry.PlayerID)
    .. " civ=" .. tostring(entry.CivType)
    .. " region=" .. tostring(entry.Region)
    .. " plot=" .. tostring(plotIndex)
    .. " satisfied=" .. YesNo(entry.Satisfied)
    .. " score=" .. tostring(entry.Score)
    .. " fertility=" .. tostring(entry.Fertility)
    .. " bonus=" .. tostring(entry.Bonus or 0)
    .. " plot_fertility=" .. tostring(entry.PlotFertility or 0)
    .. " weighted=" .. tostring(entry.Weighted or 0)
    .. " best_fertility=" .. tostring(entry.BestFertility)
    .. " band=" .. tostring(PREFERENCE_BAND_PERCENT)
    .. " required_count=" .. tostring(entry.RequiredCount)
    .. " satisfying=" .. tostring(entry.SatisfyingCount or 0)
    .. " boxes=" .. tostring(entry.Boxes or 0)
    .. " damage=" .. tostring(entry.Damage or 0)
    .. " candidates=" .. tostring(entry.PickCandidates or 0)
    .. " failed_check=" .. tostring(entry.FailedCheck or "-")
    .. " mode=" .. tostring(entry.Mode)
    .. " spacing=" .. spacing
    .. " desert=" .. tostring(entry.DesertCount or -1)
    .. " level=" .. tostring(entry.Level or "-")
    .. " edge=" .. YesNo(entry.EdgeOnly == true)
    .. " centre_distance=" .. tostring(CentreDistanceOf(entry.Region, plotIndex))
    .. " sea=" .. tostring(plotIndex ~= nil and AdjacentSeaSize(Map.GetPlotByIndex(plotIndex)) or 0)
    .. " wonder=" .. ((not BalancedStart) and "-" or YesNo(plotIndex ~= nil and NearNaturalWonder(nil, Map.GetPlotByIndex(plotIndex))))
  );
end

-- Replaces AssignStartingPlots.__SetStartMajor. The stock loop asks for one
-- plot per region, in its own order; the first call plans which civilization
-- gets which region, and every call picks that civilization's best valid
-- plot among those that keep the stock distance from the starts already
-- placed (the plots the stock loop has collected so far, the same list the
-- stock pick checks). When no valid plot keeps that distance, the stock pick
-- decides, as it would without the mod. The stock side effects of a pick
-- (removing a bonus resource under the start, topping up food and
-- production) wait for the final plot (FinalTopUp, after the spreading);
-- with FINAL_TOP_UP off they are applied here, as the stock function
-- applies them before returning. The stock pick applies its own either way.
--
-- Modes: BIAS, the enforced tiers are met at the chosen plot; UNMET, they
-- could be met in some region, but every such plot was taken by an earlier
-- civilization or sits too close to a start already placed; PREFERENCE, no
-- enforceable tier, placed by fertility and preference; BASE, the stock pick.
local function RoseSetStartMajor(self, plots, regionIndex)
  -- Each region's plots, as the stock loop passes them: the zones the
  -- city-state placement balances over, with or without biases.
  if plots ~= nil and regionIndex ~= nil then
    self.RoseMajorRegionPlots = self.RoseMajorRegionPlots or {};
    if self.RoseMajorRegionPlots[regionIndex] == nil then
      self.RoseMajorRegionPlots[regionIndex] = plots;
    end
  end

  if not ENFORCE_START_BIASES or self.noStartBiases then
    return BaseSetStartMajor(self, plots, regionIndex);
  end

  if self.RoseStartPlan == nil then
    self.RoseStartPlan = PlanMajorRegions(self, regionIndex, plots);
  end

  local plan = self.RoseStartPlan;
  local entry = plan.ByRegion[regionIndex];
  if entry == nil then
    -- A region the plan did not see (more regions than civilizations).
    entry = {
      ListIndex = -1, PlayerID = -1, CivType = "NONE", Profile = EMPTY_PROFILE, Enforced = {},
      EnforceMode = "no", Region = regionIndex, Candidates = {}, Plot = nil, BasePlot = nil,
      Satisfied = false, Score = 0, Fertility = 0, BestFertility = 0, RequiredCount = 0,
      Mode = "BASE", Forced = false
    };
    plan.ByRegion[regionIndex] = entry;
    plan.Unplanned = plan.Unplanned or {};
    plan.Unplanned[#plan.Unplanned + 1] = entry;
  end

  local limit = MajorBufferLimit();
  local candidates = CandidatesForPick(self, entry, plots, regionIndex);
  entry.PickCandidates = #candidates;
  local crowding = nil;
  if #candidates > 0 and plan.RegionCount ~= nil then
    crowding = CrowdingFor(plan, regionIndex, limit);
  end
  local best = BestCandidateForCiv(entry.Profile, candidates, self.majorStartPlots, limit, entry.Enforced, crowding);
  if entry.EnforceMode == "strict" and (best == nil or not best.Satisfied) and entry.Profile.Base ~= nil then
    -- No plot here meets the raised adjacency after spacing: the standard
    -- rule decides, and the civilization is judged by it from now on (the
    -- stock pick included, when nothing clears the buffer).
    best = BestCandidateForCiv(entry.Profile.Base, candidates, self.majorStartPlots, limit, entry.Enforced, crowding);
    entry.Profile = entry.Profile.Base;
    entry.EnforceMode = "all";
    entry.Level = "standard";
  end
  if best ~= nil then
    local plot = best.Candidate.Plot;
    if not FINAL_TOP_UP then
      self:__TryToRemoveBonusResource(plot);
      self:__AddBonusFoodProduction(plot);
    end
    entry.Plot = plot;
    entry.Satisfied = best.Satisfied;
    entry.Score = best.Score;
    entry.Fertility = best.Fertility;
    entry.Bonus = best.Bonus;
    entry.DesertCount = best.Candidate.DesertCount;
    entry.DesertOnly = (best.Candidate.DesertOnly == true);
    entry.EdgeOnly = (best.Candidate.EdgeOnly == true);
    entry.PlotY = best.Candidate.Y;
    entry.PlotFertility = best.Candidate.PlotFertility;
    entry.Weighted = best.Candidate.Weighted;
    entry.BestFertility = best.BestFertility;
    entry.SatisfyingCount = best.SatisfyingCount;
    entry.RequiredCount = best.RequiredCount;
    entry.Boxes = best.Boxes;
    entry.Damage = best.Damage;
    if #entry.Enforced > 0 then
      if best.Satisfied then
        entry.Mode = "BIAS";
      else
        entry.Mode = "UNMET";
      end
    else
      entry.Mode = "PREFERENCE";
    end
    PrintPlaced(entry, plot);
    if plan.RegionCount ~= nil then
      MarkBlocked(plan, plot:GetIndex(), limit);
    end
    return plot;
  end

  -- Stock pick for this region. The stock function returns its fallback
  -- plot when no plot clears every check, so the stock distance to other
  -- starts is then not guaranteed ("forced"), as without the mod.
  local plot = BaseSetStartMajor(self, plots, regionIndex);
  entry.BasePlot = plot;
  entry.Mode = "BASE";
  if plot ~= nil then
    local nearby = CollectWithin(plot, TERRAIN_RANGE);
    local flags, score, counts = EvaluatePlot(entry.Profile or EMPTY_PROFILE, plot, nearby);
    local satisfied, met = TiersMet(flags, entry.Enforced);
    entry.Satisfied = satisfied;
    entry.Score = score;
    entry.RequiredCount = 0;
    if entry.Enforced[1] ~= nil then
      entry.RequiredCount = counts[entry.Enforced[1]] or 0;
    end
    entry.Bonus = TileBonusFor(entry.Profile or EMPTY_PROFILE, { Terrain = plot:GetTerrainType(), Nearby = nearby });
    entry.Fertility = RingFertility(self, plot) + entry.Bonus;
    entry.PlotFertility = self:__BaseFertility(plot:GetIndex());
    entry.Weighted = self:__WeightedFertility(plot:GetIndex(), regionIndex, true);
    entry.BestFertility = entry.Fertility;
    entry.Forced = not FarFromPlaced(plot:GetIndex(), self.majorStartPlots, limit);
    entry.FailedCheck = FirstFailedCheck(self, plot, limit);
    local _, _, _, desertCount = ValidAdjacentDetail(self, plot);
    entry.DesertCount = desertCount;
    entry.PlotY = plot:GetY();
  end
  PrintPlaced(entry, plot);
  if plot ~= nil and plan.RegionCount ~= nil then
    MarkBlocked(plan, plot:GetIndex(), limit);
  end
  return plot;
end

-- Final re-matching over the picked plots. A civilization whose enforced
-- tiers are unmet at its own plot looks for a picked plot that meets them,
-- through augmenting paths: a civilization on the path moves only to a plot
-- that also meets its own enforced tiers, or it has none to meet. Seeded
-- with the civilizations already satisfied, so nothing moves unless one
-- gains. The civilizations left unmatched keep their own plot when nobody
-- took it, else take the plots left over, in plan order, best fertility
-- first. Returns listIndex -> plot and sets entry.Satisfied, entry.Rematched
-- and entry.FinalPlot; prints one RBS_BIAS_REMATCH line per move.
local function RematchStarts(self, plan)
  local order = plan.Order or {};
  local entries = {};
  local plots = {};
  local holder = {};
  for n = 1, #order do
    local entry = plan.ByListIndex[order[n]];
    if entry ~= nil then
      local plot = entry.Plot or entry.BasePlot;
      entries[#entries + 1] = entry;
      entry.OwnPlot = plot;
      if plot ~= nil then
        plots[#plots + 1] = plot;
        holder[plot:GetIndex()] = entry;
      end
    end
  end

  -- A plot that only a desert or edge civilization may hold (picked above
  -- the stock desert cap or outside the stock rows) is never handed to a
  -- civilization the exception does not cover.
  local function PlotAllowed(entry, plot)
    local held = holder[plot:GetIndex()];
    if held == nil or (held.DesertOnly ~= true and held.EdgeOnly ~= true) then
      return true;
    end
    return AllowedFor(entry.Profile or EMPTY_PROFILE, {
      DesertOnly = held.DesertOnly, DesertCount = held.DesertCount or 0, EdgeOnly = held.EdgeOnly, Y = held.PlotY
    });
  end

  local nearbyOf = {};
  local metCache = {};
  local function MetAt(entry, plot)
    if plot == nil or not PlotAllowed(entry, plot) then
      return false;
    end
    local key = tostring(entry.ListIndex) .. ":" .. tostring(plot:GetIndex());
    if metCache[key] == nil then
      local plotIndex = plot:GetIndex();
      if nearbyOf[plotIndex] == nil then
        nearbyOf[plotIndex] = CollectWithin(plot, TERRAIN_RANGE);
      end
      local flags = EvaluatePlot(entry.Profile or EMPTY_PROFILE, plot, nearbyOf[plotIndex]);
      local met = TiersMet(flags, entry.Enforced or {});
      metCache[key] = met;
    end
    return metCache[key];
  end

  -- Plots in the order a seeker tries them: those held by a civilization
  -- with nothing to meet first, then by one whose own plot fails it, then
  -- by a satisfied one; the most fertile first within each group, then
  -- plot index. A plot's fertility is the plain ring value its pick
  -- recorded, without the picker's own tile bonus, which another
  -- civilization would not get there.
  local function RingOf(plot)
    local entry = holder[plot:GetIndex()];
    if entry ~= nil and entry.Fertility ~= nil then
      return entry.Fertility - (entry.Bonus or 0);
    end
    return 0;
  end
  local function HolderRank(plot)
    local entry = holder[plot:GetIndex()];
    if entry == nil or #entry.Enforced == 0 then
      return 0;
    elseif not MetAt(entry, plot) then
      return 1;
    end
    return 2;
  end
  table.sort(plots, function(a, b)
    local ra = HolderRank(a);
    local rb = HolderRank(b);
    if ra ~= rb then
      return ra < rb;
    end
    local fa = RingOf(a);
    local fb = RingOf(b);
    if fa ~= fb then
      return fa > fb;
    end
    return a:GetIndex() < b:GetIndex();
  end);

  local owner = {};
  local matched = {};
  for n = 1, #entries do
    local entry = entries[n];
    if #entry.Enforced > 0 and entry.OwnPlot ~= nil and MetAt(entry, entry.OwnPlot) then
      owner[entry.OwnPlot:GetIndex()] = entry;
      matched[entry.ListIndex] = entry.OwnPlot;
    end
  end
  local function Augment(entry, seen)
    for n = 1, #plots do
      local plot = plots[n];
      local plotIndex = plot:GetIndex();
      if seen[plotIndex] ~= true and MetAt(entry, plot) then
        seen[plotIndex] = true;
        if owner[plotIndex] == nil or Augment(owner[plotIndex], seen) then
          owner[plotIndex] = entry;
          matched[entry.ListIndex] = plot;
          return true;
        end
      end
    end
    return false;
  end
  -- A civilization holding a plot above the stock desert cap or outside the
  -- stock rows keeps it: freed, that plot could only go to a civilization
  -- the stock rule refuses it to.
  for n = 1, #entries do
    local entry = entries[n];
    if #entry.Enforced > 0 and entry.OwnPlot ~= nil and matched[entry.ListIndex] == nil
      and entry.DesertOnly ~= true and entry.EdgeOnly ~= true then
      Augment(entry, {});
    end
  end

  -- Final plots: matched civilizations take their matched plot; the others
  -- keep their own when free, else take the leftovers, best fertility
  -- first (plot index on a tie).
  local finalPlot = {};
  local taken = {};
  for n = 1, #entries do
    local entry = entries[n];
    local plot = matched[entry.ListIndex];
    if plot ~= nil then
      finalPlot[entry.ListIndex] = plot;
      taken[plot:GetIndex()] = true;
    end
  end
  for n = 1, #entries do
    local entry = entries[n];
    if finalPlot[entry.ListIndex] == nil and entry.OwnPlot ~= nil and taken[entry.OwnPlot:GetIndex()] ~= true then
      finalPlot[entry.ListIndex] = entry.OwnPlot;
      taken[entry.OwnPlot:GetIndex()] = true;
    end
  end
  local leftovers = {};
  for n = 1, #plots do
    if taken[plots[n]:GetIndex()] ~= true then
      leftovers[#leftovers + 1] = plots[n];
    end
  end
  table.sort(leftovers, function(a, b)
    local fa = RingOf(a);
    local fb = RingOf(b);
    if fa ~= fb then
      return fa > fb;
    end
    return a:GetIndex() < b:GetIndex();
  end);
  local leftoverTaken = {};
  for n = 1, #entries do
    local entry = entries[n];
    if finalPlot[entry.ListIndex] == nil and entry.OwnPlot ~= nil then
      -- The best leftover this civilization may hold; the first free one
      -- when none is allowed, so nobody is left without a plot.
      local chosen = nil;
      for k = 1, #leftovers do
        if leftoverTaken[k] ~= true and PlotAllowed(entry, leftovers[k]) then
          chosen = k;
          break;
        end
      end
      if chosen == nil then
        for k = 1, #leftovers do
          if leftoverTaken[k] ~= true then
            chosen = k;
            print("RBS_BIAS_LEFTOVER_DISALLOWED player=" .. tostring(entry.PlayerID)
              .. " plot=" .. tostring(leftovers[k]:GetIndex()));
            break;
          end
        end
      end
      if chosen ~= nil then
        leftoverTaken[chosen] = true;
        finalPlot[entry.ListIndex] = leftovers[chosen];
      end
    end
  end

  for n = 1, #entries do
    local entry = entries[n];
    local plot = finalPlot[entry.ListIndex];
    entry.FinalPlot = plot;
    entry.Rematched = false;
    if #entry.Enforced > 0 then
      entry.Satisfied = MetAt(entry, plot);
    end
    if plot ~= nil and entry.OwnPlot ~= nil and plot:GetIndex() ~= entry.OwnPlot:GetIndex() then
      entry.Rematched = true;
      print(
        "RBS_BIAS_REMATCH player=" .. tostring(entry.PlayerID)
        .. " civ=" .. tostring(entry.CivType)
        .. " from=" .. tostring(entry.OwnPlot:GetIndex())
        .. " to=" .. tostring(plot:GetIndex())
        .. " satisfied=" .. YesNo(entry.Satisfied)
        .. " fertility=" .. tostring(RingOf(plot))
      );
    end
  end

  return finalPlot;
end

-- ---------------------------------------------------------------------------
-- Spreading (see the header). Nothing here draws from the random stream or
-- changes a tile; every loop runs over arrays in a fixed order.
-- ---------------------------------------------------------------------------
local SPREAD_FAR = 10000;  -- above any plot distance

-- The neighbours of a plot the stock top-up (__AddBonusFoodProduction)
-- reads, in direction order: every adjacent plot inside the grid.
local function TopUpNeighbours(plot)
  local neighbours = {};
  local _, gridHeight = Map.GetGridSize();
  for direction = 0, DirectionTypes.NUM_DIRECTION_TYPES - 1, 1 do
    local adjacentPlot = Map.GetAdjacentPlot(plot:GetX(), plot:GetY(), direction);
    if adjacentPlot ~= nil and adjacentPlot:GetX() >= 0 and adjacentPlot:GetY() < gridHeight then
      neighbours[#neighbours + 1] = adjacentPlot;
    end
  end
  return neighbours;
end

-- Ability yields the final top-up adds to a neighbour's own (the same
-- abilities as CIV_TILE_BONUSES, at their real yield): Mother Russia +1
-- Production and Canada's farms +1 Food on a tundra neighbour; Songs of the
-- Jeli +1 Food at the City Center per desert neighbour, which joins the
-- food total but no single neighbour's food.
local TOP_UP_CIV_YIELDS = {
  CIVILIZATION_RUSSIA = { Production = { TERRAIN_TUNDRA = 1, TERRAIN_TUNDRA_HILLS = 1 } },
  CIVILIZATION_CANADA = { Food = { TERRAIN_TUNDRA = 1, TERRAIN_TUNDRA_HILLS = 1 } },
  CIVILIZATION_MALI = { CenterFood = { TERRAIN_DESERT = 1, TERRAIN_DESERT_HILLS = 1 } }
};

-- The ability yields of a civilization as terrain index -> value per kind,
-- or nil.
local function TopUpCivYields(civType)
  local spec = TOP_UP_CIV_YIELDS[civType or ""];
  if spec == nil or GameInfo == nil or GameInfo.Terrains == nil then
    return nil;
  end
  local out = {};
  for _, kind in ipairs({ "Food", "Production", "CenterFood" }) do
    local byIndex = {};
    for terrainType, value in pairs(spec[kind] or {}) do
      local row = GameInfo.Terrains[terrainType];
      if row ~= nil then
        byIndex[row.Index] = value;
      end
    end
    out[kind] = byIndex;
  end
  return out;
end

-- The stock top-up's inputs at a plot, read as the tiles are now: the food
-- and production of its neighbours, summed, and the largest of each; with
-- civYields (TopUpCivYields), the civilization's ability yields included.
local function TopUpYields(plot, civYields)
  local food = 0;
  local production = 0;
  local maxFood = 0;
  local maxProduction = 0;
  local neighbours = TopUpNeighbours(plot);
  for n = 1, #neighbours do
    local adjacentFood = neighbours[n]:GetYield(g_YIELD_FOOD);
    local adjacentProduction = neighbours[n]:GetYield(g_YIELD_PRODUCTION);
    if civYields ~= nil then
      local terrain = neighbours[n]:GetTerrainType();
      adjacentFood = adjacentFood + (civYields.Food[terrain] or 0);
      adjacentProduction = adjacentProduction + (civYields.Production[terrain] or 0);
      food = food + (civYields.CenterFood[terrain] or 0);
    end
    food = food + adjacentFood;
    production = production + adjacentProduction;
    if adjacentFood > maxFood then
      maxFood = adjacentFood;
    end
    if adjacentProduction > maxProduction then
      maxProduction = adjacentProduction;
    end
  end
  return food, maxFood, production, maxProduction;
end

-- The stock thresholds: whether the top-up adds food, and production.
local function TopUpNeeds(food, maxFood, production, maxProduction)
  return (food < 7 or maxFood < 3), (production < 5 or maxProduction < 2);
end

-- Whether the stock top-up would add anything at a plot (used by the
-- spreading with FINAL_TOP_UP off, when a moved start gets no top-up).
local function NeedsTopUp(plot)
  local needFood, needProduction = TopUpNeeds(TopUpYields(plot));
  return needFood or needProduction;
end

-- True when the sorted list left is larger than right (same length),
-- compared from the first element.
local function SpreadGreater(left, right)
  for n = 1, #left do
    if left[n] ~= right[n] then
      return left[n] > right[n];
    end
  end
  return false;
end

-- A sorted list with every value above target lowered to it (still sorted).
local function SpreadCapped(list, target)
  local out = {};
  for n = 1, #list do
    out[n] = math.min(list[n], target);
  end
  return out;
end

-- The spreading target (see SPREAD_TARGET_PERCENT): with a passable land
-- plots per major, a hexagon of radius r holds 3r^2 + 3r + 1 plots and its
-- neighbours' centres lie 2r + 1 away, so the ideal spacing is
-- sqrt((4a - 1) / 3). Never below the stock buffer plus one, the closest two
-- majors may be. Integer arithmetic on the result, so every machine agrees.
local function SpreadTarget(majorCount, limit)
  local land = 0;
  for plotIndex = 0, Map.GetPlotCount() - 1 do
    local plot = Map.GetPlotByIndex(plotIndex);
    if plot ~= nil and plot:IsWater() ~= true and plot:IsImpassable() ~= true then
      land = land + 1;
    end
  end
  local target = limit + 1;
  if majorCount > 0 then
    -- The largest whole spacing s with s^2 <= (4a - 1) / 3 * percent^2 / 100^2,
    -- in integers: 3 * 10000 * s^2 <= (4 * land / majors - 1) * percent^2,
    -- with land / majors kept as a fraction.
    local percentSquared = SPREAD_TARGET_PERCENT * SPREAD_TARGET_PERCENT;
    local rhs = (4 * land - majorCount) * percentSquared;
    local s = 0;
    while 30000 * majorCount * (s + 1) * (s + 1) <= rhs do
      s = s + 1;
    end
    if s > target then
      target = s;
    end
  end
  return target, land;
end

-- The crowding room (see SPREAD_ROOM_PERCENT): the ideal spacing for land
-- passable plots per major, scaled and rounded to the nearest whole tile,
-- the largest s with (s - 1/2)^2 <= (4a - 1) / 3 * percent^2 / 100^2, in
-- integers: 30000 * majors * (2s - 1)^2 <= 4 * (4 * land - majors) *
-- percent^2. Never below the target. 0 with SPREAD_CROWDING off.
local function SpreadRoom(majorCount, land, target)
  if not SPREAD_CROWDING or majorCount <= 0 then
    return 0;
  end
  local rhs = 4 * (4 * land - majorCount) * SPREAD_ROOM_PERCENT * SPREAD_ROOM_PERCENT;
  local s = 0;
  while 30000 * majorCount * (2 * s + 1) * (2 * s + 1) <= rhs do
    s = s + 1;
  end
  if s < target then
    s = target;
  end
  return s;
end

-- True when the crowding list left (sorted from the largest) is smaller than
-- right (same length), compared from the first element.
local function CrowdingLess(left, right)
  for n = 1, #left do
    if left[n] ~= right[n] then
      return left[n] < right[n];
    end
  end
  return false;
end

local function SortDescending(a, b)
  return a > b;
end

-- The spreading pass over the final plots. finalPlot (listIndex -> plot) is
-- updated in place, and so are the stock lists of placed starts
-- (majorStartPlots, majorCopy) that the city-state buffers, the leftover
-- hand-out and the Balanced resources read. A civilization moves only within
-- the candidates of the region whose pick its final plot is; a start on a
-- stock fallback plot, one no plan entry holds (the safety-net leftover:
-- a civilization re-matched onto another entry's pick can move) and one whose
-- plot is not among its region's candidates stay fixed. Prints one
-- RBS_SPREAD line per move and the RBS_SPREAD_END summary; returns the
-- number of moves and the smallest nearest-neighbour distance after the pass.
local function SpreadStarts(self, plan, finalPlot, fallbackPlots)
  local limit = MajorBufferLimit();

  -- Slots: every placed start, in the stock list's order.
  local slots = {};
  local slotOf = {};
  local majorCopy = self.majorCopy or {};
  for n = 1, #majorCopy do
    local plot = majorCopy[n];
    slots[n] = { Plot = plot, PlotIndex = plot:GetIndex(), Taken = false };
    if slotOf[plot:GetIndex()] == nil then
      slotOf[plot:GetIndex()] = n;
    end
  end
  local count = #slots;

  -- The entry whose own pick (not the stock pick) is each plot: its region's
  -- candidates are where the holder of that plot may move.
  local order = plan.Order or {};
  local picker = {};
  for n = 1, #order do
    local entry = plan.ByListIndex[order[n]];
    if entry ~= nil and entry.Plot ~= nil then
      picker[entry.Plot:GetIndex()] = entry;
    end
  end

  -- A civilization's view of a candidate's fertility: the ring value plus its
  -- tile bonus, as on its RBS_BIAS_PLACED line.
  local function FertilityOf(profile, candidate)
    if candidate.Nearby == nil then
      candidate.Nearby = CollectWithin(candidate.Plot, TERRAIN_RANGE);
    end
    return candidate.Fertility + TileBonusFor(profile, candidate);
  end
  -- Enforced tiers met and preference score at a plot, from its tiles as they
  -- are now (as the re-matching reads them).
  local nearbyNow = {};
  local function Evaluate(mover, plot)
    local plotIndex = plot:GetIndex();
    if nearbyNow[plotIndex] == nil then
      nearbyNow[plotIndex] = CollectWithin(plot, TERRAIN_RANGE);
    end
    local flags, score = EvaluatePlot(mover.Profile, plot, nearbyNow[plotIndex]);
    local all, met = TiersMet(flags, mover.Enforced);
    return all, met, score;
  end

  local movers = {};
  for n = 1, #order do
    local entry = plan.ByListIndex[order[n]];
    local plot = nil;
    if entry ~= nil then
      plot = finalPlot[entry.ListIndex];
    end
    local s = nil;
    if plot ~= nil then
      s = slotOf[plot:GetIndex()];
    end
    if s ~= nil and not slots[s].Taken then
      slots[s].Taken = true;
      local owner = picker[plot:GetIndex()];
      if fallbackPlots[plot:GetIndex()] ~= true and owner ~= nil then
        local candidates = owner.Candidates or {};
        local current = nil;
        for c = 1, #candidates do
          if candidates[c].PlotIndex == plot:GetIndex() then
            current = candidates[c];
            break;
          end
        end
        if current ~= nil then
          local mover = {
            Entry = entry,
            Slot = s,
            Candidates = candidates,
            Profile = entry.Profile or EMPTY_PROFILE,
            Enforced = entry.Enforced or {},
            OrigPlotIndex = plot:GetIndex()
          };
          local _, met, score = Evaluate(mover, plot);
          mover.OrigMet = met;
          mover.OrigScore = score;
          mover.OrigNearWonder = (current.NearWonder == true);
          mover.Fertility = FertilityOf(mover.Profile, current);
          mover.FloorFertility = mover.Fertility - SPREAD_FERTILITY_DROP;
          mover.CrowdingFloorFertility = mover.Fertility - SPREAD_CROWDING_FERTILITY_DROP;
          movers[#movers + 1] = mover;
        end
      end
    end
  end

  -- Pairwise distances between the slots, and each slot's nearest neighbour
  -- (skip: a slot left out, the one about to move).
  local dist = {};
  for a = 1, count do
    dist[a] = {};
  end
  for a = 1, count do
    for b = a + 1, count do
      local d = Map.GetPlotDistance(slots[a].PlotIndex, slots[b].PlotIndex);
      dist[a][b] = d;
      dist[b][a] = d;
    end
  end
  local function NearestOf(a, skip)
    local nearest = SPREAD_FAR;
    for b = 1, count do
      if b ~= a and b ~= skip and dist[a][b] < nearest then
        nearest = dist[a][b];
      end
    end
    return nearest;
  end
  local function NearestList()
    local list = {};
    for a = 1, count do
      list[a] = NearestOf(a, nil);
    end
    table.sort(list);
    return list;
  end

  local target, land = SpreadTarget(count, limit);
  local room = SpreadRoom(count, land, target);
  -- A slot's crowding (see the header; skip as above), and every slot's,
  -- sorted from the largest.
  local function CrowdingOf(a, skip)
    local crowding = 0;
    for b = 1, count do
      if b ~= a and b ~= skip and dist[a][b] < room then
        crowding = crowding + room - dist[a][b];
      end
    end
    return crowding;
  end
  local function CrowdingList()
    local list = {};
    for a = 1, count do
      list[a] = CrowdingOf(a, nil);
    end
    table.sort(list, SortDescending);
    return list;
  end
  local before = NearestList();
  local current = before;
  local currentCapped = SpreadCapped(current, target);
  local crowdingBefore = CrowdingList();
  local currentCrowding = crowdingBefore;
  local moves = 0;
  local rounds = 0;
  -- Options ordered by the capped list, then the crowding, then the shortest
  -- move from the plot held before the pass, then fertility, then the lower
  -- plot index.
  local function SpreadOptionGreater(left, right)
    if SpreadGreater(left.Capped, right.Capped) then
      return true;
    elseif SpreadGreater(right.Capped, left.Capped) then
      return false;
    elseif CrowdingLess(left.Crowding, right.Crowding) then
      return true;
    elseif CrowdingLess(right.Crowding, left.Crowding) then
      return false;
    elseif left.Shift ~= right.Shift then
      return left.Shift < right.Shift;
    elseif left.Fertility ~= right.Fertility then
      return left.Fertility > right.Fertility;
    end
    return left.Candidate.PlotIndex < right.Candidate.PlotIndex;
  end

  -- A mover's best usable option against the current starts, with whether
  -- its enforced tiers are all met there; nil when no move grows the list
  -- or, keeping it, lowers the crowding.
  local function BestSpreadOption(mover)
    local a = mover.Slot;
    -- Every other slot's nearest neighbour and crowding without this one, so
    -- a candidate's lists cost one distance per slot.
    local without = {};
    local crowdingWithout = {};
    local crowdingNow = {};
    for b = 1, count do
      crowdingNow[b] = CrowdingOf(b, nil);
      if b ~= a then
        without[b] = NearestOf(b, a);
        crowdingWithout[b] = CrowdingOf(b, a);
      end
    end
    -- Crowding-only moves: only while the largest crowding is high enough,
    -- and only those lowering a start that has it.
    local largest = currentCrowding[1] or 0;
    local crowdingOpen = largest > 0 and largest * 100 >= room * SPREAD_CROWDING_MIN_PERCENT;
    local options = {};
    local candidates = mover.Candidates;
    for c = 1, #candidates do
      local candidate = candidates[c];
      if candidate.PlotIndex ~= slots[a].PlotIndex and AllowedFor(mover.Profile, candidate)
        and (candidate.NearWonder ~= true or mover.OrigNearWonder) then
        local fertility = FertilityOf(mover.Profile, candidate);
        if fertility >= mover.FloorFertility then
          local list = {};
          local crowding = {};
          local own = SPREAD_FAR;
          local ownCrowding = 0;
          local relieves = false;
          local spaced = true;
          for b = 1, count do
            if b ~= a then
              local d = Map.GetPlotDistance(candidate.PlotIndex, slots[b].PlotIndex);
              if d <= limit then
                spaced = false;
                break;
              end
              if d < own then
                own = d;
              end
              local nearest = without[b];
              if d < nearest then
                nearest = d;
              end
              list[#list + 1] = nearest;
              local pressure = 0;
              if d < room then
                pressure = room - d;
              end
              ownCrowding = ownCrowding + pressure;
              crowding[#crowding + 1] = crowdingWithout[b] + pressure;
              if crowdingNow[b] == largest and crowdingWithout[b] + pressure < largest then
                relieves = true;
              end
            end
          end
          if spaced then
            list[#list + 1] = own;
            table.sort(list);
            if crowdingNow[a] == largest and ownCrowding < largest then
              relieves = true;
            end
            crowding[#crowding + 1] = ownCrowding;
            table.sort(crowding, SortDescending);
            local capped = SpreadCapped(list, target);
            if SpreadGreater(capped, currentCapped)
              or (crowdingOpen and relieves and fertility >= mover.CrowdingFloorFertility
                and not SpreadGreater(currentCapped, capped)
                and CrowdingLess(crowding, currentCrowding)) then
              options[#options + 1] = {
                Candidate = candidate,
                List = list,
                Capped = capped,
                Crowding = crowding,
                OwnCrowding = ownCrowding,
                Fertility = fertility,
                Own = own,
                Shift = Map.GetPlotDistance(candidate.PlotIndex, mover.OrigPlotIndex)
              };
            end
          end
        end
      end
    end
    table.sort(options, SpreadOptionGreater);

    for k = 1, #options do
      local option = options[k];
      local plot = option.Candidate.Plot;
      -- With the final top-up, a bonus resource on the plot is removed
      -- there later. Without it, the plot held before the pass already
      -- had the stock pick's side effects, and any other plot must need
      -- none, since nothing tops up a moved start.
      local usable = false;
      if FINAL_TOP_UP then
        usable = plot:GetResourceCount() == 0 or self:__BonusResource(plot) == true;
      else
        usable = option.Candidate.PlotIndex == mover.OrigPlotIndex
          or (plot:GetResourceCount() == 0 and not NeedsTopUp(plot));
      end
      if usable then
        local all, met, score = Evaluate(mover, plot);
        if met >= mover.OrigMet and score >= mover.OrigScore then
          return option, all;
        end
      end
    end
    return nil, nil;
  end

  -- Each step makes the single best move over every mover (the order
  -- above; the earlier mover in plan order on a full tie), so of two
  -- crowded neighbours the one with the shorter fix moves.
  if count >= 2 and #movers > 0 then
    for step = 1, SPREAD_MAX_ROUNDS * #movers do
      rounds = step;
      local mover = nil;
      local option = nil;
      local all = nil;
      for m = 1, #movers do
        local candidateOption, candidateAll = BestSpreadOption(movers[m]);
        if candidateOption ~= nil and (option == nil or SpreadOptionGreater(candidateOption, option)) then
          mover = movers[m];
          option = candidateOption;
          all = candidateAll;
        end
      end
      if option == nil then
        break;
      end
      local a = mover.Slot;
      local plot = option.Candidate.Plot;
      local entry = mover.Entry;
      local fromPlot = slots[a].Plot;
      local fromIndex = slots[a].PlotIndex;
      local nearestBefore = NearestOf(a, nil);
      local crowdingOwnBefore = CrowdingOf(a, nil);
      local fertilityBefore = mover.Fertility;
      slots[a].Plot = plot;
      slots[a].PlotIndex = plot:GetIndex();
      for b = 1, count do
        if b ~= a then
          local d = Map.GetPlotDistance(slots[a].PlotIndex, slots[b].PlotIndex);
          dist[a][b] = d;
          dist[b][a] = d;
        end
      end
      current = NearestList();
      currentCapped = SpreadCapped(current, target);
      currentCrowding = CrowdingList();
      mover.Fertility = option.Fertility;
      finalPlot[entry.ListIndex] = plot;
      entry.FinalPlot = plot;
      entry.Spread = true;
      if #mover.Enforced > 0 then
        entry.Satisfied = all;
      end
      -- The stock lists of placed starts, same position.
      local lists = { self.majorStartPlots or {}, majorCopy };
      for l = 1, #lists do
        local list = lists[l];
        for n = 1, #list do
          if list[n]:GetIndex() == fromIndex then
            list[n] = plot;
            break;
          end
        end
      end
      moves = moves + 1;
      print(
        "RBS_SPREAD player=" .. tostring(entry.PlayerID)
        .. " civ=" .. tostring(entry.CivType)
        .. " from=" .. tostring(fromPlot:GetIndex())
        .. " to=" .. tostring(plot:GetIndex())
        .. " nearest_before=" .. tostring(nearestBefore)
        .. " nearest_after=" .. tostring(NearestOf(a, nil))
        .. " fertility_before=" .. tostring(fertilityBefore)
        .. " fertility_after=" .. tostring(option.Fertility)
        .. " satisfied=" .. YesNo(entry.Satisfied)
        .. " round=" .. tostring(step)
        .. " crowding_before=" .. tostring(crowdingOwnBefore)
        .. " crowding_after=" .. tostring(CrowdingOf(a, nil))
      );
    end
  end

  local minBefore = before[1] or SPREAD_FAR;
  local minAfter = current[1] or SPREAD_FAR;
  local parts = {};
  for n = 1, #current do
    parts[n] = tostring(current[n]);
  end
  local crowdingParts = {};
  for n = 1, #currentCrowding do
    crowdingParts[n] = tostring(currentCrowding[n]);
  end
  print(
    "RBS_SPREAD_END moves=" .. tostring(moves)
    .. " rounds=" .. tostring(rounds)
    .. " min_before=" .. tostring(minBefore)
    .. " min_after=" .. tostring(minAfter)
    .. " nearest=" .. table.concat(parts, ",")
    .. " movers=" .. tostring(#movers)
    .. " target=" .. tostring(target)
    .. " land=" .. tostring(land)
    .. " room=" .. tostring(room)
    .. " crowding_max_before=" .. tostring(crowdingBefore[1] or 0)
    .. " crowding_max_after=" .. tostring(currentCrowding[1] or 0)
    .. " crowding=" .. table.concat(crowdingParts, ",")
  );
  return moves, minAfter;
end

-- ---------------------------------------------------------------------------
-- Final top-up (see the header). Changes resources only, on and next to the
-- final starts; nothing draws from the random stream, and every loop runs
-- over arrays in a fixed order.
-- ---------------------------------------------------------------------------

-- The bonus resources the top-up may place, in resource index order: those
-- tagged CLASS_FOOD (the food list) and CLASS_PRODUCTION (the production
-- list), each kept only when Resource_YieldChanges, where the ruleset has
-- it, gives that yield. Also every bonus resource's type by index (what a
-- start's plot may not keep).
local function LoadTopUpBonuses()
  local tags = {};
  if GameInfo.TypeTags ~= nil then
    for row in GameInfo.TypeTags() do
      if row.Type ~= nil and row.Tag ~= nil then
        tags[row.Type] = tags[row.Type] or {};
        tags[row.Type][row.Tag] = true;
      end
    end
  end
  local gains = nil;
  if GameInfo.Resource_YieldChanges ~= nil then
    gains = {};
    for row in GameInfo.Resource_YieldChanges() do
      if row.ResourceType ~= nil and row.YieldType ~= nil then
        local byYield = gains[row.ResourceType] or {};
        byYield[row.YieldType] = (byYield[row.YieldType] or 0) + (row.YieldChange or 0);
        gains[row.ResourceType] = byYield;
      end
    end
  end
  local function Gives(resourceType, yieldType)
    if gains == nil then
      return true;
    end
    local byYield = gains[resourceType];
    return byYield ~= nil and (byYield[yieldType] or 0) > 0;
  end

  local rows = {};
  for row in GameInfo.Resources() do
    if row.ResourceClassType == "RESOURCECLASS_BONUS" then
      rows[#rows + 1] = row;
    end
  end
  table.sort(rows, function(left, right)
    return left.Index < right.Index;
  end);
  local food = {};
  local production = {};
  local bonusType = {};
  for n = 1, #rows do
    local row = rows[n];
    local rowTags = tags[row.ResourceType] or {};
    local bonus = { Index = row.Index, Type = row.ResourceType, Hash = row.Hash };
    bonusType[row.Index] = row.ResourceType;
    if rowTags.CLASS_FOOD == true and Gives(row.ResourceType, "YIELD_FOOD") then
      food[#food + 1] = bonus;
    end
    if rowTags.CLASS_PRODUCTION == true and Gives(row.ResourceType, "YIELD_PRODUCTION") then
      production[#production + 1] = bonus;
    end
  end
  return food, production, bonusType;
end

-- Places one bonus of the list next to a start: among the neighbours the
-- stock top-up reads that hold no resource, are passable, no natural wonder
-- and no start, and the bonuses each may hold, the pair with the smallest
-- seed-derived key, then the lower plot index, then the lower resource
-- index. A placement is kept only when the plot reads it back; otherwise
-- the next pair is tried. When no neighbour takes one, the plots two tiles
-- from the start are tried the same way (the capital's own tiles whenever
-- the other starts keep the stock major distance; a forced or stock
-- fallback start can sit closer, as for the neighbours). Returns
-- the placed pair and the ring (1 or 2), or nil.
local function PlaceTopUpAmong(start, plots, bonuses, reserved, seed)
  local options = {};
  local neighbours = plots;
  for n = 1, #neighbours do
    local plot = neighbours[n];
    local plotIndex = plot:GetIndex();
    if plot:GetResourceCount() == 0 and not plot:IsImpassable() and not plot:IsNaturalWonder()
      and reserved[plotIndex] ~= true then
      for b = 1, #bonuses do
        local bonus = bonuses[b];
        if ResourceBuilder.CanHaveResource(plot, bonus.Hash) then
          local key = 0;
          if RoseBetterStarts.GetTieBreakKey ~= nil then
            key = RoseBetterStarts.GetTieBreakKey(seed, start:GetIndex(), TOP_UP_KEY_OFFSET + bonus.Index, plotIndex);
          end
          options[#options + 1] = { Plot = plot, PlotIndex = plotIndex, Bonus = bonus, Key = key };
        end
      end
    end
  end
  table.sort(options, function(left, right)
    if left.Key ~= right.Key then
      return left.Key < right.Key;
    elseif left.PlotIndex ~= right.PlotIndex then
      return left.PlotIndex < right.PlotIndex;
    end
    return left.Bonus.Index < right.Bonus.Index;
  end);
  for k = 1, #options do
    local option = options[k];
    ResourceBuilder.SetResourceType(option.Plot, option.Bonus.Hash, 1);
    if option.Plot:GetResourceCount() > 0 and option.Plot:GetResourceType() == option.Bonus.Index then
      return option;
    end
    if option.Plot:GetResourceCount() > 0 then
      ResourceBuilder.SetResourceType(option.Plot, -1);
    end
  end
  return nil;
end

local function PlaceTopUp(start, bonuses, reserved, seed)
  local option = PlaceTopUpAmong(start, TopUpNeighbours(start), bonuses, reserved, seed);
  if option ~= nil then
    return option, 1;
  end
  local ring2 = {};
  local nearby = CollectWithin(start, 2);
  for n = 1, #nearby do
    if nearby[n].Distance == 2 then
      ring2[#ring2 + 1] = Map.GetPlotByIndex(nearby[n].PlotIndex);
    end
  end
  option = PlaceTopUpAmong(start, ring2, bonuses, reserved, seed);
  if option ~= nil then
    return option, 2;
  end
  return nil, nil;
end

-- The top-up of every final major start. A stock pick that passed every
-- stock check (in stockToppedUp) already had the stock removal and the stock
-- production top-up, but never food (the stock food lookup finds nothing),
-- so it gets the food check alone. Food and production are decided from the
-- same reading of the neighbours, before either is added, as the stock
-- function decides them; the production bonus goes to another neighbour,
-- since the food bonus's plot then holds a resource. Prints one RBS_TOPUP
-- line per start ("-": nothing to do, "none": needed but no plot within two
-- tiles can hold one; ":ring2" marks a bonus placed two tiles out) and returns a checksum of what was removed and added.
local function FinalTopUp(self, stockToppedUp)
  local foodBonuses, productionBonuses, bonusType = LoadTopUpBonuses();
  local seed = GetSeed();
  local reserved = {};
  for listIndex = 1, self.iNumMajorCivs do
    local plot = self.playerStarts[listIndex][1];
    if plot ~= nil then
      reserved[plot:GetIndex()] = true;
    end
  end
  local minorPlots = self.minorStartPlots or {};
  for n = 1, #minorPlots do
    reserved[minorPlots[n]:GetIndex()] = true;
  end

  local checksum = 17;
  local done = {};
  for listIndex = 1, self.iNumMajorCivs do
    local plot = self.playerStarts[listIndex][1];
    if plot ~= nil and done[plot:GetIndex()] ~= true then
      done[plot:GetIndex()] = true;
      local foodOnly = (stockToppedUp[plot:GetIndex()] == true);
      local removed = "-";
      local removedIndex = -1;
      if not foodOnly and plot:GetResourceCount() > 0 and bonusType[plot:GetResourceType()] ~= nil then
        removedIndex = plot:GetResourceType();
        removed = bonusType[removedIndex];
        ResourceBuilder.SetResourceType(plot, -1);
      end
      local civType = nil;
      if PlayerConfigurations ~= nil and PlayerConfigurations[self.majorList[listIndex]] ~= nil then
        civType = PlayerConfigurations[self.majorList[listIndex]]:GetCivilizationTypeName();
      end
      local food, maxFood, production, maxProduction = TopUpYields(plot, TopUpCivYields(civType));
      local needFood, needProduction = TopUpNeeds(food, maxFood, production, maxProduction);
      local labels = { "-", "-" };
      local wanted = { needFood, needProduction and not foodOnly };
      local lists = { foodBonuses, productionBonuses };
      checksum = AddChecksum(checksum, plot:GetIndex() + 1);
      checksum = AddChecksum(checksum, removedIndex + 1);
      for k = 1, 2 do
        if wanted[k] then
          local option, ring = PlaceTopUp(plot, lists[k], reserved, seed);
          if option ~= nil then
            labels[k] = tostring(option.Bonus.Type) .. "@" .. tostring(option.PlotIndex);
            if ring == 2 then
              labels[k] = labels[k] .. ":ring2";
            end
            checksum = AddChecksum(checksum, option.PlotIndex + 1);
            checksum = AddChecksum(checksum, option.Bonus.Index + 1);
          else
            labels[k] = "none";
            checksum = AddChecksum(checksum, 0);
          end
        end
      end
      print(
        "RBS_TOPUP player=" .. tostring(self.majorList[listIndex])
        .. " plot=" .. tostring(plot:GetIndex())
        .. " removed_bonus=" .. removed
        .. " food_added=" .. labels[1]
        .. " production_added=" .. labels[2]
        .. " food_before=" .. tostring(food)
        .. " maxfood_before=" .. tostring(maxFood)
        .. " production_before=" .. tostring(production)
        .. " maxprod_before=" .. tostring(maxProduction)
        .. " stock=" .. YesNo(foodOnly)
      );
    end
  end
  return checksum;
end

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

  local finalPlot = RematchStarts(self, plan);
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

-- ---------------------------------------------------------------------------
-- City-states (see the header). The stock __SetStartMinor returns a plot of
-- the engine's city-state region that passed every check or, failing that,
-- the first plot by fertility that passed the most checks in order. The
-- zone placement below replaces it; the stock pick with the distance
-- fallback remains for a generation where no major region was recorded.
-- Nothing here draws from the random stream.
-- ---------------------------------------------------------------------------
local MINOR_DISTANCE_PASSED = 10000;  -- above any plot distance

local function NearestDistance(plotIndex, placedPlots)
  local nearest = -1;
  for n = 1, #placedPlots do
    local distance = Map.GetPlotDistance(plotIndex, placedPlots[n]:GetIndex());
    if nearest < 0 or distance < nearest then
      nearest = distance;
    end
  end
  return nearest;
end

-- The stock distance limits (a city-state start is rejected up to and
-- including each): the expressions of the stock buffers. Pass and fail
-- still come from the buffers themselves; the limits only size a shortfall.
local function MinorDistanceLimits(self)
  local majorLimit = GlobalParameters.START_DISTANCE_MINOR_MAJOR_CIVILIZATION or 6;
  if self.waterMap == true then
    majorLimit = majorLimit - 1;
  end
  local minorLimit = GlobalParameters.START_DISTANCE_MINOR_CIVILIZATION_START or 5;
  return majorLimit, minorLimit;
end

-- The spacing part of a city-state plot's rank, against the majors and
-- against the city-states placed so far: MINOR_DISTANCE_PASSED when the
-- stock buffer passes, else the shortfall, the number of tiles the plot is
-- short of passing, as a negative number (larger is better).
local function MinorSpacingRank(self, plot)
  local majorLimit, minorLimit = MinorDistanceLimits(self);
  local majorRank = MINOR_DISTANCE_PASSED;
  if self:__MinorMajorCivBuffer(plot) ~= true then
    majorRank = NearestDistance(plot:GetIndex(), self.majorCopy) - majorLimit - 1;
  end
  local minorRank = MINOR_DISTANCE_PASSED;
  if self:__MinorMinorCivBuffer(plot) ~= true then
    minorRank = NearestDistance(plot:GetIndex(), self.minorStartPlots) - minorLimit - 1;
  end
  return majorRank, minorRank;
end

-- The full rank of a passable land plot: the smaller of its two shortfalls
-- (a plot one tile short against a capital and five short against a
-- city-state ranks below one two short against the capital and clear of
-- the city-states), then the larger, then the shortfall against the majors
-- alone (of two plots equally short overall, the one less short of a
-- capital wins), then the stock checks that follow the distance checks in
-- the stock pick, then fertility (the value the stock pick sorts by unless
-- one is given), then the lowest plot index.
local function MinorPlotRank(self, plot, plotIndex, fertility)
  local majorRank, minorRank = MinorSpacingRank(self, plot);
  local resourceOk = plot:GetResourceCount() == 0 or self:__BonusResource(plot) == true;
  return {
    math.min(majorRank, minorRank),
    math.max(majorRank, minorRank),
    majorRank,
    self:__GetValidAdjacent(plot, 2) == true and 1 or 0,
    self:__NaturalWonderBuffer(plot, true) == true and 1 or 0,
    resourceOk and 1 or 0,
    plot:GetFeatureType() ~= g_FEATURE_OASIS and 1 or 0,
    fertility or self:__BaseFertility(plotIndex),
    -plotIndex
  };
end

local function RankGreater(left, right)
  for n = 1, #left do
    if left[n] ~= right[n] then
      return left[n] > right[n];
    end
  end
  return false;
end

-- The stock pick of the engine's city-state region; a stock fallback that
-- fails a distance check means no land plot of the region passes it, and is
-- replaced by the region's passable land plot that comes closest to
-- keeping both (MinorPlotRank).
local function StockMinorWithFallback(self, plots)
  local plot = BaseSetStartMinor(self, plots);
  if plot == nil or plots == nil or self.majorCopy == nil or self.minorStartPlots == nil then
    return plot;
  end
  local stockMajor, stockMinor = MinorSpacingRank(self, plot);
  if stockMajor == MINOR_DISTANCE_PASSED and stockMinor == MINOR_DISTANCE_PASSED then
    return plot;
  end

  local best = nil;
  local bestRank = nil;
  for n = 1, #plots do
    local candidate = Map.GetPlotByIndex(plots[n]);
    if candidate ~= nil and candidate:IsImpassable() ~= true and candidate:IsWater() ~= true then
      local rank = MinorPlotRank(self, candidate, plots[n]);
      if bestRank == nil or RankGreater(rank, bestRank) then
        best = candidate;
        bestRank = rank;
      end
    end
  end
  if best == nil then
    return plot;
  end

  local pickedMajor, pickedMinor = MinorSpacingRank(self, best);
  print(
    "RBS_MINOR_FALLBACK stock=" .. tostring(plot:GetIndex())
    .. " picked=" .. tostring(best:GetIndex())
    .. " stock_major=" .. tostring(NearestDistance(plot:GetIndex(), self.majorCopy))
    .. " picked_major=" .. tostring(NearestDistance(best:GetIndex(), self.majorCopy))
    .. " stock_minor=" .. tostring(NearestDistance(plot:GetIndex(), self.minorStartPlots))
    .. " picked_minor=" .. tostring(NearestDistance(best:GetIndex(), self.minorStartPlots))
    .. " major_check=" .. YesNo(pickedMajor == MINOR_DISTANCE_PASSED)
    .. " minor_check=" .. YesNo(pickedMinor == MINOR_DISTANCE_PASSED)
    .. " plots=" .. tostring(#plots)
  );
  return best;
end

-- Zone placement. The zones are the major regions (one per civilization,
-- as the stock loop passed their plots to __SetStartMajor); the land in no
-- region forms one more zone used only when no region can take a
-- city-state. Levels of a plot: MINOR_LEVEL_FULL passes every stock
-- city-state check, MINOR_LEVEL_SPACED keeps both stock distances but fails
-- a later check, below that it keeps neither.
local MINOR_OUTSIDE_ZONE = -1;
local MINOR_LEVEL_FULL = 2;
local MINOR_LEVEL_SPACED = 1;
local MINOR_LEVEL_LABELS = { [0] = "short", [1] = "spaced", [2] = "full" };
-- At the full level, a zone's plots within MINOR_FERTILITY_BAND ring
-- fertility of its most fertile one rank by openness first: the distance to
-- the nearest start, major or city-state, counted up to MINOR_OPEN_CAP.
-- false ranks them by fertility alone, as before.
local MINOR_PREFER_OPEN = true;
local MINOR_FERTILITY_BAND = 40;
local MINOR_OPEN_CAP = 10;

-- Every passable land plot a city-state may take, by zone (a plot listed by
-- two regions belongs to the first). Per plot, what does not change while
-- city-states are placed: the stock distance from the majors (all placed by
-- now) and the stock checks after the two distance checks. Fertility is
-- read when first needed.
local function BuildMinorPlan(self)
  local regionPlots = self.RoseMajorRegionPlots;
  if regionPlots == nil or self.majorCopy == nil or self.minorStartPlots == nil then
    return nil;
  end
  local plan = { Zones = {}, Records = {}, Synced = 0, Picks = 0, LevelCounts = { [0] = 0, [1] = 0, [2] = 0 }, Checksum = 17 };
  RoseBetterStarts.MinorChecksum = plan.Checksum;
  local zoneOf = {};
  local function AddPlot(zone, plotIndex)
    if zoneOf[plotIndex] ~= nil then
      return;
    end
    local plot = Map.GetPlotByIndex(plotIndex);
    if plot == nil or plot:IsImpassable() == true or plot:IsWater() == true then
      return;
    end
    zoneOf[plotIndex] = zone.Index;
    local record = {
      Plot = plot,
      PlotIndex = plotIndex,
      Y = plot:GetY(),
      Zone = zone,
      MajorOk = (self:__MinorMajorCivBuffer(plot) == true),
      StaticOk = (self:__GetValidAdjacent(plot, 2) == true
        and self:__NaturalWonderBuffer(plot, true) == true
        and (plot:GetResourceCount() == 0 or self:__BonusResource(plot) == true)
        and plot:GetFeatureType() ~= g_FEATURE_OASIS),
      Blocked = false,
      Fertility = nil
    };
    zone.Records[#zone.Records + 1] = record;
    plan.Records[#plan.Records + 1] = record;
  end

  for r = 0, (self.iNumMajorCivs or 0) - 1 do
    local plots = regionPlots[r];
    if plots ~= nil then
      local zone = { Index = r, Records = {}, Count = 0, Live = 0 };
      plan.Zones[#plan.Zones + 1] = zone;
      for n = 1, #plots do
        AddPlot(zone, plots[n]);
      end
    end
  end
  if #plan.Zones == 0 then
    return nil;
  end
  local outside = { Index = MINOR_OUTSIDE_ZONE, Records = {}, Count = 0, Live = 0 };
  plan.Outside = outside;
  for plotIndex = 0, Map.GetPlotCount() - 1 do
    AddPlot(outside, plotIndex);
  end

  local sizes = {};
  for z = 1, #plan.Zones do
    sizes[z] = tostring(plan.Zones[z].Index) .. ":" .. tostring(#plan.Zones[z].Records);
  end
  print(
    "RBS_MINOR_BEGIN minors=" .. tostring(self.iNumMinorCivs or 0)
    .. " zones=" .. tostring(#plan.Zones)
    .. " zone_plots=" .. table.concat(sizes, ",")
    .. " outside_plots=" .. tostring(#outside.Records)
  );
  return plan;
end

local function MinorFertility(self, record)
  if record.Fertility == nil then
    record.Fertility = RingFertility(self, record.Plot);
  end
  return record.Fertility;
end

-- Marks the plots within the stock city-state distance of every city-state
-- placed since the last call (the list the stock buffer reads). A hex
-- distance is at least the row difference, which filters most pairs.
local function SyncMinorBlocks(plan, placedPlots, limit)
  for n = plan.Synced + 1, #placedPlots do
    local placedIndex = placedPlots[n]:GetIndex();
    local placedY = placedPlots[n]:GetY();
    local records = plan.Records;
    for k = 1, #records do
      local record = records[k];
      if record.Blocked ~= true and math.abs(record.Y - placedY) <= limit
        and Map.GetPlotDistance(placedIndex, record.PlotIndex) <= limit then
        record.Blocked = true;
      end
    end
  end
  plan.Synced = #placedPlots;
end

local function MinorLevel(record)
  if record.MajorOk ~= true or record.Blocked == true then
    return 0;
  end
  if record.StaticOk then
    return MINOR_LEVEL_FULL;
  end
  return MINOR_LEVEL_SPACED;
end

-- The zone the next city-state goes to: among the zones with a plot at the
-- level or above, the one holding the fewest city-states so far, then the
-- one with the most such plots, then the first in order. Sets each zone's
-- Live count.
local function ChooseMinorZone(zones, level)
  local chosen = nil;
  for z = 1, #zones do
    local zone = zones[z];
    local live = 0;
    for k = 1, #zone.Records do
      if MinorLevel(zone.Records[k]) >= level then
        live = live + 1;
      end
    end
    zone.Live = live;
    if live > 0 then
      if chosen == nil or zone.Count < chosen.Count or (zone.Count == chosen.Count and live > chosen.Live) then
        chosen = zone;
      end
    end
  end
  return chosen;
end

-- The plots at the level of every other region zone holding no more
-- city-states than the chosen one: the zones a pick could box in.
local function MinorZonesAtRisk(plan, chosen, level)
  local groups = {};
  for z = 1, #plan.Zones do
    local zone = plan.Zones[z];
    if zone ~= chosen and zone.Count <= chosen.Count then
      local live = {};
      for k = 1, #zone.Records do
        if MinorLevel(zone.Records[k]) >= level then
          live[#live + 1] = zone.Records[k];
        end
      end
      if #live > 0 then
        groups[#groups + 1] = live;
      end
    end
  end
  return groups;
end

-- How many of those zones a plot would leave without a plot at the level:
-- every one of their plots within the stock city-state distance of it.
local function MinorBoxes(record, groups, limit)
  local boxes = 0;
  for g = 1, #groups do
    local live = groups[g];
    local all = true;
    for n = 1, #live do
      local other = live[n];
      if math.abs(other.Y - record.Y) > limit or Map.GetPlotDistance(record.PlotIndex, other.PlotIndex) > limit then
        all = false;
        break;
      end
    end
    if all then
      boxes = boxes + 1;
    end
  end
  return boxes;
end

-- How open a plot is: its distance to the nearest major or city-state start
-- placed so far, capped at MINOR_OPEN_CAP.
local function MinorOpenness(self, record)
  local open = NearestDistance(record.PlotIndex, self.majorCopy);
  local minor = NearestDistance(record.PlotIndex, self.minorStartPlots);
  if minor >= 0 and (open < 0 or minor < open) then
    open = minor;
  end
  if open < 0 or open > MINOR_OPEN_CAP then
    open = MINOR_OPEN_CAP;
  end
  return open;
end

-- The zone's best plot at the level: fewest zones boxed in (MinorBoxes);
-- then at MINOR_LEVEL_FULL, within MINOR_FERTILITY_BAND of the zone's most
-- fertile plot at the level, the most open (MinorOpenness), then fertility;
-- at MINOR_LEVEL_SPACED, by the stock checks it passes and then fertility;
-- the lowest plot index on a tie. Returns the plot, its box count, its
-- openness, whether it was in the band and how many of the zone's plots at
-- the level were (nil for the last three below the full level).
local function BestMinorRecord(self, plan, zone, level, limit)
  local groups = MinorZonesAtRisk(plan, zone, level);
  local best = nil;
  local bestRank = nil;
  local bestBoxes = 0;
  local bestOpen = nil;
  local bestInBand = nil;
  local floor = nil;
  local bandPlots = nil;
  if level == MINOR_LEVEL_FULL and MINOR_PREFER_OPEN then
    local top = nil;
    for k = 1, #zone.Records do
      local record = zone.Records[k];
      if MinorLevel(record) >= level then
        local fertility = MinorFertility(self, record);
        if top == nil or fertility > top then
          top = fertility;
        end
      end
    end
    if top ~= nil then
      floor = top - MINOR_FERTILITY_BAND;
      bandPlots = 0;
      for k = 1, #zone.Records do
        local record = zone.Records[k];
        if MinorLevel(record) >= level and MinorFertility(self, record) >= floor then
          bandPlots = bandPlots + 1;
        end
      end
    end
  end
  for k = 1, #zone.Records do
    local record = zone.Records[k];
    if MinorLevel(record) >= level then
      local boxes = MinorBoxes(record, groups, limit);
      local rank = nil;
      local open = nil;
      local inBand = nil;
      if level == MINOR_LEVEL_FULL and not MINOR_PREFER_OPEN then
        rank = { -boxes, MinorFertility(self, record), -record.PlotIndex };
      elseif level == MINOR_LEVEL_FULL then
        local fertility = MinorFertility(self, record);
        open = MinorOpenness(self, record);
        inBand = fertility >= floor;
        rank = { -boxes, inBand and 1 or 0, open, fertility, -record.PlotIndex };
      else
        rank = MinorPlotRank(self, record.Plot, record.PlotIndex, MinorFertility(self, record));
        table.insert(rank, 1, -boxes);
      end
      if bestRank == nil or RankGreater(rank, bestRank) then
        best = record;
        bestRank = rank;
        bestBoxes = boxes;
        bestOpen = open;
        bestInBand = inBand;
      end
    end
  end
  return best, bestBoxes, bestOpen, bestInBand, bandPlots;
end

local function ZoneList(zones, field)
  local parts = {};
  for z = 1, #zones do
    parts[z] = tostring(zones[z][field]);
  end
  return table.concat(parts, ",");
end

-- Replaces AssignStartingPlots.__SetStartMinor. Each call places the next
-- city-state: a plot passing every stock check in the zone the rules above
-- choose, else one keeping both stock distances (zone rule again), else the
-- land plot closest to keeping them, anywhere (MinorPlotRank). The engine's
-- city-state region passed in is not used; the stock loop still decides how
-- many calls are made.
local function RoseSetStartMinor(self, plots)
  if self.RoseMinorPlan == nil then
    self.RoseMinorPlan = BuildMinorPlan(self) or false;
  end
  local plan = self.RoseMinorPlan;
  if plan == false then
    return StockMinorWithFallback(self, plots);
  end

  local _, minorLimit = MinorDistanceLimits(self);
  SyncMinorBlocks(plan, self.minorStartPlots, minorLimit);

  local counts = ZoneList(plan.Zones, "Count");
  local record = nil;
  local level = 0;
  local boxes = 0;
  local open = nil;
  local inBand = nil;
  local bandPlots = nil;
  local live = "-";
  for _, tryLevel in ipairs({ MINOR_LEVEL_FULL, MINOR_LEVEL_SPACED }) do
    local zone = ChooseMinorZone(plan.Zones, tryLevel);
    live = ZoneList(plan.Zones, "Live");
    if zone == nil then
      zone = ChooseMinorZone({ plan.Outside }, tryLevel);
    end
    if zone ~= nil then
      record, boxes, open, inBand, bandPlots = BestMinorRecord(self, plan, zone, tryLevel, minorLimit);
      level = tryLevel;
      break;
    end
  end
  if record == nil then
    local bestRank = nil;
    for k = 1, #plan.Records do
      local candidate = plan.Records[k];
      local rank = MinorPlotRank(self, candidate.Plot, candidate.PlotIndex, MinorFertility(self, candidate));
      if bestRank == nil or RankGreater(rank, bestRank) then
        record = candidate;
        bestRank = rank;
      end
    end
  end
  if record == nil then
    return StockMinorWithFallback(self, plots);
  end

  local plot = record.Plot;
  if level > 0 and (self:__MinorMajorCivBuffer(plot) ~= true or self:__MinorMinorCivBuffer(plot) ~= true)
    and RoseBetterStarts.MinorMismatchPrinted ~= true then
    -- The cached distances and the stock buffers disagree. Printed once.
    RoseBetterStarts.MinorMismatchPrinted = true;
    print("RBS_MINOR_CHECK_MISMATCH plot=" .. tostring(plot:GetIndex()));
  end
  if level == MINOR_LEVEL_FULL then
    -- As the stock pick does for a plot that passes every check.
    self:__TryToRemoveBonusResource(plot);
  end
  record.Zone.Count = record.Zone.Count + 1;
  plan.Picks = plan.Picks + 1;
  plan.LevelCounts[level] = plan.LevelCounts[level] + 1;
  plan.Checksum = AddChecksum(plan.Checksum, plot:GetIndex() + 1);
  RoseBetterStarts.MinorChecksum = plan.Checksum;

  local regionPlotCount = 0;
  if plots ~= nil then
    regionPlotCount = #plots;
  end
  print(
    "RBS_MINOR_PLACED n=" .. tostring(plan.Picks)
    .. " plot=" .. tostring(plot:GetIndex())
    .. " zone=" .. tostring(record.Zone.Index)
    .. " level=" .. MINOR_LEVEL_LABELS[level]
    .. " counts=" .. counts
    .. " live=" .. live
    .. " boxes=" .. tostring(boxes)
    .. " major_distance=" .. tostring(NearestDistance(plot:GetIndex(), self.majorCopy))
    .. " minor_distance=" .. tostring(NearestDistance(plot:GetIndex(), self.minorStartPlots))
    .. " fertility=" .. tostring(MinorFertility(self, record))
    .. " region_plots=" .. tostring(regionPlotCount)
    .. " open=" .. (open ~= nil and tostring(open) or "-")
    .. " in_band=" .. (inBand == nil and "-" or YesNo(inBand))
    .. " band_plots=" .. (bandPlots ~= nil and tostring(bandPlots) or "-")
  );
  return plot;
end

-- The city-state summary, printed when the stock script matches city-states
-- to their plots (after its placement loop; not reached when the map
-- ignores start biases).
local function PrintMinorEnd(self)
  local plan = self.RoseMinorPlan;
  if plan == nil or plan == false then
    return;
  end
  local checksum = plan.Checksum;
  print(
    "RBS_MINOR_END minors=" .. tostring(self.iNumMinorCivs or 0)
    .. " placed=" .. tostring(plan.Picks)
    .. " counts=" .. ZoneList(plan.Zones, "Count")
    .. " outside=" .. tostring(plan.Outside.Count)
    .. " full=" .. tostring(plan.LevelCounts[MINOR_LEVEL_FULL])
    .. " spaced=" .. tostring(plan.LevelCounts[MINOR_LEVEL_SPACED])
    .. " short=" .. tostring(plan.LevelCounts[0])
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

-- The Legendary start's resource step (stock __AddResourcesLegendary, Start
-- Position 3). The stock version means to give every major start the early
-- strategics, START_LEGENDARY_LUXURY_QUANTITY luxuries of a type already
-- within four tiles and START_LEGENDARY_BONUS_QUANTITY bonuses (two more for
-- each luxury it could not place), all within two tiles, but its luxury
-- lookup compares a resource index with a hash and finds nothing, and its
-- counters are shared by all starts, so the first start takes the bonuses
-- and, once a start sits within four tiles of another continent, every later
-- start gets none. Here each start gets its own counters (a start within
-- four tiles of another continent gets no luxury and, as the stock's
-- arithmetic intends, the compensating bonuses for one luxury fewer; the
-- border test counts land only, see LegendaryDivide; the bonuses are food
-- and production ones only), the luxuries are of
-- the types found within four tiles, and
-- every choice is the (plot, resource) pair with the smallest seed-derived
-- key on a legal empty plot one or two tiles away that is closer to this
-- start than to any other, never a start and never a natural wonder. The
-- stock strategic step runs unchanged. false runs the stock function.
local LEGENDARY_FIX = true;
local LEGENDARY_LUXURY_KEY_OFFSET = 5000;
local LEGENDARY_BONUS_KEY_OFFSET = 6000;

-- Whether land of two different continents lies within four tiles of the
-- start: the stock __IsContinentalDivide's intent, which also counts the
-- water around a coast (its continent type reads below 0) as a second
-- continent and so marks nearly every coastal start.
local function LegendaryDivide(start)
  local first = nil;
  local around = CollectWithin(start, 4);
  local own = start:GetContinentType();
  if own ~= nil and own >= 0 then
    first = own;
  end
  for n = 1, #around do
    local plot = Map.GetPlotByIndex(around[n].PlotIndex);
    local continent = nil;
    if plot ~= nil then
      continent = plot:GetContinentType();
    end
    if continent ~= nil and continent >= 0 then
      if first == nil then
        first = continent;
      elseif continent ~= first then
        return true;
      end
    end
  end
  return false;
end

-- The luxuries, and the bonuses the final top-up may place (food bonuses
-- that give Food and production bonuses that give Production; not the
-- Gold-only Copper, Crabs or Maize the stock step could pick), by index.
local function LegendaryResourceLists()
  local luxuries = {};
  for row in GameInfo.Resources() do
    if row.ResourceClassType == "RESOURCECLASS_LUXURY" then
      luxuries[#luxuries + 1] = { Index = row.Index, Type = row.ResourceType, Hash = row.Hash };
    end
  end
  local food, production = LoadTopUpBonuses();
  local bonuses = {};
  local seen = {};
  for _, list in ipairs({ food, production }) do
    for n = 1, #list do
      if seen[list[n].Index] ~= true then
        seen[list[n].Index] = true;
        bonuses[#bonuses + 1] = list[n];
      end
    end
  end
  table.sort(luxuries, function(left, right) return left.Index < right.Index; end);
  table.sort(bonuses, function(left, right) return left.Index < right.Index; end);
  return luxuries, bonuses;
end

-- Places one resource of the list on the best legal plot one or two tiles
-- from the start; returns the label "TYPE@plot" or nil.
local function PlaceLegendary(start, resources, starts, reserved, seed, offset)
  local options = {};
  local nearby = CollectWithin(start, 2);
  for n = 1, #nearby do
    local plotIndex = nearby[n].PlotIndex;
    local plot = Map.GetPlotByIndex(plotIndex);
    if plot ~= nil and reserved[plotIndex] ~= true and plot:GetResourceCount() == 0
      and not plot:IsNaturalWonder() then
      local own = nearby[n].Distance;
      local closer = true;
      for k = 1, #starts do
        if starts[k]:GetIndex() ~= start:GetIndex() and Map.GetPlotDistance(plotIndex, starts[k]:GetIndex()) <= own then
          closer = false;
          break;
        end
      end
      if closer then
        for r = 1, #resources do
          local resource = resources[r];
          if ResourceBuilder.CanHaveResource(plot, resource.Hash) then
            local key = 0;
            if RoseBetterStarts.GetTieBreakKey ~= nil then
              key = RoseBetterStarts.GetTieBreakKey(seed, start:GetIndex(), offset + resource.Index, plotIndex);
            end
            options[#options + 1] = { Key = key, Plot = plot, PlotIndex = plotIndex, Resource = resource };
          end
        end
      end
    end
  end
  table.sort(options, function(left, right)
    if left.Key ~= right.Key then
      return left.Key < right.Key;
    elseif left.PlotIndex ~= right.PlotIndex then
      return left.PlotIndex < right.PlotIndex;
    end
    return left.Resource.Index < right.Resource.Index;
  end);
  -- The best pair the plot reads back; a refused pair passes to the next.
  for k = 1, #options do
    local best = options[k];
    ResourceBuilder.SetResourceType(best.Plot, best.Resource.Hash, 1);
    if best.Plot:GetResourceCount() > 0 and best.Plot:GetResourceType() == best.Resource.Index then
      return tostring(best.Resource.Type) .. "@" .. tostring(best.PlotIndex), best;
    end
    if best.Plot:GetResourceCount() > 0 then
      ResourceBuilder.SetResourceType(best.Plot, -1);
    end
  end
  return nil;
end

local function LegendaryAdditions(self)
  local startIndex = 1;
  local startEra = GameInfo.Eras[GameConfiguration.GetStartEra()];
  if startEra ~= nil then
    startIndex = startEra.ChronologyIndex;
  end
  local luxuryQuota = GlobalParameters.START_LEGENDARY_LUXURY_QUANTITY or 1;
  local bonusQuota = GlobalParameters.START_LEGENDARY_BONUS_QUANTITY or 2;
  local luxuries, bonuses = LegendaryResourceLists();
  local seed = GetSeed();
  local starts = self.majorStartPlots or {};
  local reserved = {};
  for n = 1, #starts do
    reserved[starts[n]:GetIndex()] = true;
  end
  local checksum = 17;
  local added = 0;
  local luxuriesByStart = {};
  for n = 1, #starts do
    local start = starts[n];
    self:__BalancedStrategic(start, startIndex);
    local divide = LegendaryDivide(start);
    local luxuryLabels = {};
    local missed = 0;
    if divide then
      missed = math.max(0, luxuryQuota - 1);
    else
      -- The luxury types already within four tiles, in resource order.
      local seen = {};
      local wanted = {};
      local around = CollectWithin(start, 4);
      for k = 1, #around do
        if around[k].Resource >= 0 then
          seen[around[k].Resource] = true;
        end
      end
      for k = 1, #luxuries do
        if seen[luxuries[k].Index] == true then
          wanted[#wanted + 1] = luxuries[k];
        end
      end
      for q = 1, luxuryQuota do
        local label = nil;
        local placed = nil;
        if #wanted > 0 then
          label, placed = PlaceLegendary(start, wanted, starts, reserved, seed, LEGENDARY_LUXURY_KEY_OFFSET);
        end
        if label ~= nil then
          luxuryLabels[#luxuryLabels + 1] = label;
          checksum = AddChecksum(checksum, placed.PlotIndex + 1);
          checksum = AddChecksum(checksum, placed.Resource.Index + 1);
          added = added + 1;
        else
          missed = missed + 1;
        end
      end
    end
    luxuriesByStart[start:GetIndex()] = #luxuryLabels;
    local bonusWanted = bonusQuota + 2 * missed;
    local bonusLabels = {};
    for q = 1, bonusWanted do
      local label, placed = PlaceLegendary(start, bonuses, starts, reserved, seed, LEGENDARY_BONUS_KEY_OFFSET + 100 * q);
      if label == nil then
        break;
      end
      bonusLabels[#bonusLabels + 1] = label;
      checksum = AddChecksum(checksum, placed.PlotIndex + 1);
      checksum = AddChecksum(checksum, placed.Resource.Index + 1);
      added = added + 1;
    end
    checksum = AddChecksum(checksum, start:GetIndex() + 1);
    print(
      "RBS_LEGENDARY start=" .. tostring(start:GetIndex())
      .. " divide=" .. YesNo(divide)
      .. " luxury=" .. (#luxuryLabels > 0 and table.concat(luxuryLabels, ",") or (divide and "-" or "none"))
      .. " bonus_wanted=" .. tostring(bonusWanted)
      .. " bonus=" .. (#bonusLabels > 0 and table.concat(bonusLabels, ",") or "none")
    );
  end
  RoseBetterStarts.LegendaryChecksum = checksum;
  RoseBetterStarts.LegendaryAdded = added;
  RoseBetterStarts.LegendaryLuxuryAllowance = luxuriesByStart;
end

-- An error inside the Legendary step is logged and map generation goes on
-- with what was placed so far (the stock step does not run on top, since it
-- would add its own copies). The fingerprint then reads legendary=-1, and
-- the luxury cap allows no extra luxuries.
local function RoseAddResourcesLegendary(self)
  if not LEGENDARY_FIX then
    return BaseAddResourcesLegendary(self);
  end
  local ok, problem = pcall(LegendaryAdditions, self);
  if not ok then
    print("RBS_LEGENDARY_ERROR error=" .. tostring(problem));
    RoseBetterStarts.LegendaryChecksum = -1;
    RoseBetterStarts.LegendaryAdded = -1;
    RoseBetterStarts.LegendaryLuxuryAllowance = {};
  end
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
  BaseSetStartMajor = AssignStartingPlots.__SetStartMajor;
  BaseInitStartBias = AssignStartingPlots.__InitStartBias;
  BaseSetStartMinor = AssignStartingPlots.__SetStartMinor;
  AssignStartingPlots.__SetStartMajor = RoseSetStartMajor;
  AssignStartingPlots.__InitStartBias = RoseInitStartBiasAll;
  AssignStartingPlots.__SetStartMinor = RoseSetStartMinor;
  if AssignStartingPlots.__RemoveBonus ~= nil then
    BaseRemoveBonus = AssignStartingPlots.__RemoveBonus;
    AssignStartingPlots.__RemoveBonus = RoseRemoveBonus;
  end
  if AssignStartingPlots.__AddResourcesLegendary ~= nil then
    BaseAddResourcesLegendary = AssignStartingPlots.__AddResourcesLegendary;
    AssignStartingPlots.__AddResourcesLegendary = RoseAddResourcesLegendary;
  end
end
