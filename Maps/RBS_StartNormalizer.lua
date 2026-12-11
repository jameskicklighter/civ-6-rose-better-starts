-- ===========================================================================
-- Rose Better Starts
-- Deterministic, map-generation-only strategic resource normalization, then
-- a luxury floor and cap around each land start, then desert and river or
-- coastal mountains next to the starts cleared (civilizations whose bias
-- uses them excepted), then bonus resources that
-- raise weak land starts toward the median start, with chop features and,
-- as a last resort, terrain (the terrain balance; on Balanced also trimming
-- strong starts). Switched off, the bonus evening aims at the average.
-- ===========================================================================

RoseBetterStarts = RoseBetterStarts or {};

-- Start-bias enforcement for major civilizations (installed by Install below).
include "RBS_StartBias";
-- Equal-area regions on the maps that use them (installed per Create).
include "RBS_EqualRegions";

local VERSION = 13;
-- Diagnostic log lines (luxuries per start). Development copies keep them on;
-- a release ships with false. They only print: nothing they compute reaches
-- the map or the fingerprint, so peers with different settings still match.
local RBS_VERBOSE_LOGS = false;
local MAX_DISTANCE = 5;
-- When no copy or legal plot lies within MAX_DISTANCE, rings
-- MAX_DISTANCE + 1 to FALLBACK_DISTANCE are searched, nearest ring first,
-- for a plot closer to this start than to any other start.
local FALLBACK_DISTANCE = 10;
-- Bonus evening, after every strategic top-up: each land start whose food
-- and production score lies below the average of all land starts gets up to
-- BONUS_MAX_PER_START bonus resources on empty plots within
-- BONUS_MAX_DISTANCE that are closer to it than to any other start, and stops
-- once it reaches the average. No terrain, feature or river changes. Off,
-- nothing is added and neither the log nor the fingerprint has bonus fields.
local BONUS_EVENING = true;
local BONUS_MAX_PER_START = 3;
local BONUS_MAX_DISTANCE = 2;
-- The score counts the plots within this radius, the first ring at double
-- weight (the ring shape of RingFertility in RBS_StartBias.lua). The start
-- plot itself is left out, since the game sets a city centre's yields when
-- the city is founded. BONUS_MAX_DISTANCE matches the radius.
local BONUS_SCORE_RADIUS = 2;
-- Added to a bonus resource's index in the tie-break key, so bonus picks
-- never reuse the key sequence of a strategic placement.
local BONUS_KEY_OFFSET = 1000;
-- Luxury balance, after the strategic top-up and before the bonus evening
-- (whose score then sees the final luxuries). Each land start gets at least
-- LUXURY_MIN_TYPES distinct luxury types within LUXURY_RADIUS: a missing type
-- is added at distance LUXURY_MIN_DISTANCE to LUXURY_RADIUS, chosen from the
-- start's own surroundings (within LUXURY_LOCAL_DISTANCE), then its
-- continent, then the map, never a type the map lacks. Then no more than
-- LUXURY_MAX_TILES luxury tiles may lie within LUXURY_RADIUS; extra copies go
-- first, farthest first (on a Legendary start the cap is raised by the
-- luxuries the Legendary step placed at that start, so it does not take them
-- back). A second copy of a type gives no extra amenity,
-- hence the count by type. Only resources change. Off, nothing changes and
-- neither the log nor the fingerprint has luxury balance fields.
local LUXURY_BALANCE = true;
local LUXURY_RADIUS = 3;
local LUXURY_MIN_DISTANCE = 2;
local LUXURY_LOCAL_DISTANCE = 6;
local LUXURY_MIN_TYPES = 2;
local LUXURY_MAX_TILES = 3;
-- Tie-break key offsets no other pass uses.
local LUXURY_ADD_KEY_OFFSET = 3000;
local LUXURY_REMOVE_KEY_OFFSET = 4000;
-- Terrain balance, per Start Position setting (TERRAIN_BALANCE_SETTINGS).
-- After the luxury balance it first clears the land next to the starts, on
-- every setting:
-- A. Desert clearing (DesertClear, a radius; 0 or nil is off): around a
--    land start whose protected terrains (the enforced bias tiers and the
--    ability's terrains, below) do not hold flat desert, flat desert one to
--    DesertClear tiles out becomes grassland or plains, desert hills
--    grassland or plains hills (DESERT_CLEARING; the seed-derived key
--    picks which). A plot keeps its desert when it has a feature (floodplains
--    and oases stay), when the start's bias protects its terrain, when a
--    resource on it is not valid on the new terrain (Resource_ValidTerrains;
--    without that table, any resource), or when it is not closer to this
--    start than to every other start by more than TERRAFORM_ISOLATION.
--    Desert mountains are not cleared (step B may still make one hills).
-- B. Mountains next to the start (MountainHills): a first-ring mountain on a
--    river or the coast becomes hills of the same base terrain
--    (MOUNTAIN_HILLS), unless it has a feature (a volcano or natural wonder)
--    or the start's bias protects it; a start whose protected terrains hold
--    any mountain keeps all its mountains.
-- Then it pushes every land start toward the median land start within a
-- tolerance band, in two steps; Balanced works in both directions,
-- Standard and Legendary only lift (nothing is removed there, so the
-- Legendary extras are never taken back):
-- 1. Chops, after the clearing: the features that can be harvested
--    (every feature with a Feature_Removes row: woods, rainforest, marsh;
--    one each) within CHOP_RADIUS. A start below median - ChopTolerance
--    gets woods (rainforest where a neighbour already had rainforest)
--    CHOP_MIN_DISTANCE to CHOP_RADIUS out, the farthest first; with
--    ChopRemove, a start above median + ChopTolerance loses marsh, then
--    rainforest, then woods there, unless its yield score (step 2's
--    target, read before the chops) is below the target. At most
--    ChopMaxChanges per start; marsh is never added.
-- 2. Yields, in place of the bonus evening's average target: the target is
--    the median score (Target), read on the map as it stands then (on
--    Legendary after its extras). A start below it gets, while below, a
--    bonus resource (at most BonusMax), else woods, rainforest or (on flat
--    desert, at most OasisMax) an oasis within YIELD_CHANGE_DISTANCE, woods
--    and rainforest only while its chops stay at or below the band's top
--    (YieldFeatures), else, as a last resort, a terrain swap within
--    YIELD_CHANGE_DISTANCE (TerrainSwaps; TERRAIN_SWAPS: hills stay hills,
--    flat stays flat, and mountains, water, river courses and coastlines
--    never change), at most YieldMaxChanges in all. When none of those is
--    left, up to BonusExtra more bonus resources.
--    With Trim, a start more than TrimMargin above it loses up to TrimMax
--    bonus resources TRIM_DISTANCE out (never the last food or production
--    bonus within two tiles), else woods or rainforest there while its
--    chops stay inside the band.
-- Start biases come first: nothing removes a feature, swaps a terrain or
-- removes a resource of the civilization's own StartBias rows (the tiers
-- the start-bias module enforces), nor a terrain its ability scores
-- (CIV_SCORE_BONUSES). Every feature, terrain or trim change lies farther
-- than TERRAFORM_ISOLATION from every other start, and every added bonus
-- outside every other start's score (as in the bonus evening), so no change
-- reaches another start's chops, score or bias and the order of the starts
-- cannot change the map (only the per-start log counts). The woods and rainforest rungs need the chop band, so
-- they run only where Chop is on. Off, or on a setting whose entry is not
-- enabled, the old steps run unchanged (the average bonus evening, scored
-- with the same StartScore) and neither the log nor the fingerprint has
-- terraform fields.
local TERRAIN_BALANCE = true;
-- One entry per Start Position setting (1 Balanced, 2 Standard, 3
-- Legendary); every knob is read from the entry. Enabled = false, or no
-- entry, keeps that setting's old behaviour exactly.
local TERRAIN_BALANCE_SETTINGS = {
  [1] = {
    Enabled = true, Target = "median",
    DesertClear = 5, MountainHills = true,
    Chop = true, ChopRemove = true, ChopTolerance = 2, ChopMaxChanges = 4,
    BonusMax = 3, BonusExtra = 1, YieldFeatures = true, OasisMax = 1, TerrainSwaps = true, YieldMaxChanges = 6,
    Trim = true, TrimMargin = 6, TrimMax = 3
  },
  [2] = {
    Enabled = true, Target = "median",
    DesertClear = 5, MountainHills = true,
    Chop = true, ChopRemove = false, ChopTolerance = 3, ChopMaxChanges = 4,
    BonusMax = 3, BonusExtra = 1, YieldFeatures = true, OasisMax = 1, TerrainSwaps = true, YieldMaxChanges = 6,
    Trim = false, TrimMargin = 6, TrimMax = 3
  },
  [3] = {
    Enabled = true, Target = "median",
    DesertClear = 5, MountainHills = true,
    Chop = true, ChopRemove = false, ChopTolerance = 2, ChopMaxChanges = 4,
    BonusMax = 3, BonusExtra = 1, YieldFeatures = true, OasisMax = 1, TerrainSwaps = true, YieldMaxChanges = 6,
    Trim = false, TrimMargin = 6, TrimMax = 3
  }
};
local CHOP_RADIUS = 3;
local CHOP_MIN_DISTANCE = 2;
local YIELD_CHANGE_DISTANCE = 2;
local TRIM_DISTANCE = 2;
local TERRAFORM_ISOLATION = 3;
local CHOP_ADD_KEY_OFFSET = 7000;
local CHOP_REMOVE_KEY_OFFSET = 7500;
local YIELD_FEATURE_KEY_OFFSET = 8000;
local TERRAIN_SWAP_KEY_OFFSET = 8500;
local TRIM_RESOURCE_KEY_OFFSET = 9000;
local TRIM_FEATURE_KEY_OFFSET = 9500;
local DESERT_CLEAR_KEY_OFFSET = 10000;
-- Desert clearing: each desert terrain and the two it may become, the
-- relief kept.
local DESERT_CLEARING = {
  { From = "TERRAIN_DESERT",       Grass = "TERRAIN_GRASS",       Plains = "TERRAIN_PLAINS" },
  { From = "TERRAIN_DESERT_HILLS", Grass = "TERRAIN_GRASS_HILLS", Plains = "TERRAIN_PLAINS_HILLS" }
};
-- Mountains next to the start: each mountain and the hills it becomes.
local MOUNTAIN_HILLS = {
  { From = "TERRAIN_GRASS_MOUNTAIN",  To = "TERRAIN_GRASS_HILLS" },
  { From = "TERRAIN_PLAINS_MOUNTAIN", To = "TERRAIN_PLAINS_HILLS" },
  { From = "TERRAIN_DESERT_MOUNTAIN", To = "TERRAIN_DESERT_HILLS" },
  { From = "TERRAIN_TUNDRA_MOUNTAIN", To = "TERRAIN_TUNDRA_HILLS" },
  { From = "TERRAIN_SNOW_MOUNTAIN",   To = "TERRAIN_SNOW_HILLS" }
};
-- The only terrain changes: each a better terrain of the same relief.
local TERRAIN_SWAPS = {
  { From = "TERRAIN_DESERT",       To = "TERRAIN_PLAINS" },
  { From = "TERRAIN_DESERT_HILLS", To = "TERRAIN_PLAINS_HILLS" },
  { From = "TERRAIN_TUNDRA",       To = "TERRAIN_PLAINS" },
  { From = "TERRAIN_TUNDRA_HILLS", To = "TERRAIN_PLAINS_HILLS" },
  { From = "TERRAIN_SNOW",         To = "TERRAIN_TUNDRA" },
  { From = "TERRAIN_SNOW_HILLS",   To = "TERRAIN_TUNDRA_HILLS" }
};
-- Chop removal order: marsh first, woods last; any other chop feature after.
local CHOP_REMOVAL_RANKS = { FEATURE_MARSH = 0, FEATURE_JUNGLE = 1, FEATURE_FOREST = 2 };
-- Codes folded into the fingerprint, one per kind of change.
-- Rainforest sits on plains, as the game's feature generator leaves it: a
-- grassland plot that takes rainforest becomes plains (hills stay hills).
-- Grassland and plains score the same (two food, or one food and one
-- production), so the swap never changes a start's score.
local JUNGLE_TERRAINS = { TERRAIN_GRASS = "TERRAIN_PLAINS", TERRAIN_GRASS_HILLS = "TERRAIN_PLAINS_HILLS" };

local TERRAFORM_KIND_CODES = {
  chop_add = 1, chop_remove = 2, yield_feature = 3, terrain = 4, trim_resource = 5, trim_feature = 6,
  desert_clear = 7, mountain_hill = 8
};
local CHECKSUM_MODULUS = 2147483647;
local MIX_MULTIPLIER = 48271;

local STRATEGIC_RESOURCES = {
  { Type = "RESOURCE_HORSES",  PreferredRings = { 2, 3, 4, 5, 1 } },
  { Type = "RESOURCE_IRON",    PreferredRings = { 2, 3, 4, 5, 1 } },
  { Type = "RESOURCE_NITER",   PreferredRings = { 4, 5, 3, 2, 1 } },
  { Type = "RESOURCE_COAL",    PreferredRings = { 4, 5, 3, 2, 1 } },
  -- Oil may fall back to a Coast tile (sea or lake) when no land tile qualifies.
  { Type = "RESOURCE_OIL",     PreferredRings = { 4, 5, 3, 2, 1 }, OffshoreFallback = true },
  { Type = "RESOURCE_ALUMINUM", PreferredRings = { 4, 5, 3, 2, 1 } },
  { Type = "RESOURCE_URANIUM", PreferredRings = { 4, 5, 3, 2, 1 } }
};

local function GetConfigurationValue(configuration, key)
  if configuration == nil or configuration.GetValue == nil then
    return "unknown";
  end

  local value = configuration.GetValue(key);
  if value == nil then
    return "unknown";
  end

  return tostring(value);
end

local function AddChecksum(checksum, value)
  return (checksum * 31 + value) % CHECKSUM_MODULUS;
end

-- Park-Miller style mixing kept below 2^47 so double arithmetic stays exact.
local function Mix(state, value)
  return (state * MIX_MULTIPLIER + value) % CHECKSUM_MODULUS;
end

-- The map seed is part of the shared game configuration, so every multiplayer
-- participant derives the same value. It only breaks ties between equally
-- preferred plots; it never consumes the map generator's random stream.
local function GetMapSeed()
  local value = nil;
  if MapConfiguration ~= nil and MapConfiguration.GetValue ~= nil then
    value = tonumber(MapConfiguration.GetValue("RANDOM_SEED"));
  end
  if value == nil then
    return 0;
  end
  return math.floor(value) % CHECKSUM_MODULUS;
end

-- (a * b) mod CHECKSUM_MODULUS for a, b below 2^31, split so every
-- intermediate stays below 2^53 and remains exact in double arithmetic.
local function MulMod(a, b)
  local high = math.floor(a / 65536);
  local low = a % 65536;
  return ((high * b) % CHECKSUM_MODULUS * 65536 + low * b) % CHECKSUM_MODULUS;
end

-- Squaring rounds make the key non-linear in the plot index, so a different
-- seed reshuffles the candidate order instead of rotating one fixed order.
local function GetTieBreakKey(seed, startIndex, resourceIndex, plotIndex)
  local key = Mix(seed, startIndex + 1);
  key = Mix(key, resourceIndex + 1);
  key = Mix(key, plotIndex + 1);
  key = Mix(MulMod(key, key), plotIndex + 1);
  return Mix(MulMod(key, key), 0);
end

-- Shared with RBS_StartBias.lua, which breaks its own ties the same way.
RoseBetterStarts.GetMapSeed = GetMapSeed;
RoseBetterStarts.GetTieBreakKey = GetTieBreakKey;

-- Plots within MAX_DISTANCE of a start (or from minimum to maximum
-- distance), in ascending plot-index order. The
-- square offset window contains every plot within that hex distance. The
-- lookup range is twice the radius so the engine's own range check can never
-- trim the window (its metric is not documented); GetPlotDistance does the
-- real filtering, and the seen set guards wrapped duplicates.
local function CollectNearbyPlots(startPlot, minimum, maximum)
  minimum = minimum or 0;
  maximum = maximum or MAX_DISTANCE;
  local startIndex = startPlot:GetIndex();
  local startX = startPlot:GetX();
  local startY = startPlot:GetY();
  local nearby = {};
  local seen = {};

  for dy = -maximum, maximum do
    for dx = -maximum, maximum do
      local plot = Map.GetPlotXY(startX, startY, dx, dy, maximum * 2);
      if plot ~= nil then
        local plotIndex = plot:GetIndex();
        if seen[plotIndex] ~= true then
          seen[plotIndex] = true;
          local distance = Map.GetPlotDistance(startIndex, plotIndex);
          if distance >= minimum and distance <= maximum then
            nearby[#nearby + 1] = { Plot = plot, PlotIndex = plotIndex, Distance = distance };
          end
        end
      end
    end
  end

  table.sort(nearby, function(left, right)
    return left.PlotIndex < right.PlotIndex;
  end);
  return nearby;
end

local function GetRingRank(resourceDefinition, distance)
  for rank = 1, #resourceDefinition.PreferredRings do
    if resourceDefinition.PreferredRings[rank] == distance then
      return rank;
    end
  end

  return MAX_DISTANCE + 1;
end

-- Spectator mods (e.g. Better Spectator Mod) add a major slot with this leader.
-- Map generation still gives it a start, but no civilization will settle there.
local function IsSpectator(playerID)
  if PlayerConfigurations == nil then
    return false;
  end
  local config = PlayerConfigurations[playerID];
  if config == nil then
    return false;
  end
  return config:GetLeaderTypeName() == "LEADER_SPECTATOR"
    or config:GetCivilizationTypeName() == "CIVILIZATION_SPECTATOR";
end

-- The stock script divides the land into one region per alive major,
-- spectators included, and gives each one a start, so with a spectator slot
-- a ninth of the map stayed empty around one of its best starts. During
-- AssignStartingPlots.Create the player manager's major list is filtered,
-- so neither the stock script nor the start-bias plan sees a spectator; the
-- list is restored whatever happens inside Create. Afterwards every
-- spectator gets the passable land plot farthest from all starts
-- (RBS_SPECTATOR), so its units, if its mod gives it any, stand where
-- nobody settles; the normalizer then skips it as before (RBS_SKIP). The
-- slot's leader and civilization come from the shared lobby
-- configuration, so every machine filters the same slots.
local function AliveSpectators()
  local spectators = {};
  if PlayerManager == nil or PlayerManager.GetAliveMajorIDs == nil or PlayerManager.GetAliveMajorsCount == nil then
    return spectators;
  end
  local ids = PlayerManager.GetAliveMajorIDs();
  local count = PlayerManager.GetAliveMajorsCount();
  for n = 1, count do
    if IsSpectator(ids[n]) then
      spectators[#spectators + 1] = ids[n];
    end
  end
  return spectators;
end

-- Replaces the two major-list functions with filtered ones for the duration
-- of Create; returns the function that restores them and the major count
-- read back through the manager before and after, so the caller can tell
-- whether the replacement took effect (the game's table is not the offline
-- mock; a count that did not drop means the stock script still sees the
-- spectator, as without the mod).
local function InstallSpectatorFilter(spectators)
  if #spectators == 0 or type(PlayerManager) ~= "table" then
    return function() end, -1, -1;
  end
  local isSpectator = {};
  for n = 1, #spectators do
    isSpectator[spectators[n]] = true;
  end
  local baseIDs = PlayerManager.GetAliveMajorIDs;
  local baseCount = PlayerManager.GetAliveMajorsCount;
  local function FilteredIDs()
    local ids = baseIDs();
    local count = baseCount();
    local filtered = {};
    for n = 1, count do
      if isSpectator[ids[n]] ~= true then
        filtered[#filtered + 1] = ids[n];
      end
    end
    return filtered;
  end
  local before = baseCount();
  PlayerManager.GetAliveMajorIDs = FilteredIDs;
  PlayerManager.GetAliveMajorsCount = function()
    return #FilteredIDs();
  end;
  local after = PlayerManager.GetAliveMajorsCount();
  return function()
    PlayerManager.GetAliveMajorIDs = baseIDs;
    PlayerManager.GetAliveMajorsCount = baseCount;
  end, before, after;
end

local SPECTATOR_MIN_LAND_NEIGHBOURS = 2;

local function PassableLandNeighbours(plot)
  local count = 0;
  for direction = 0, 5 do
    local other = Map.GetAdjacentPlot(plot:GetX(), plot:GetY(), direction);
    if other ~= nil and not other:IsWater() and not other:IsImpassable() then
      count = count + 1;
    end
  end
  return count;
end

-- Each spectator gets the passable land plot, with at least
-- SPECTATOR_MIN_LAND_NEIGHBOURS passable land neighbours so its units can
-- stand there, whose distance to the nearest start (majors, city-states,
-- spectators placed before it) is largest; the lowest plot index on a tie.
local function AssignSpectatorStarts(spectators)
  RoseBetterStarts.SpectatorCount = #spectators;
  if #spectators == 0 then
    return;
  end
  local isSpectator = {};
  for n = 1, #spectators do
    isSpectator[spectators[n]] = true;
  end
  local taken = {};
  local function Collect(ids, count)
    for n = 1, count do
      local player = Players[ids[n]];
      if player ~= nil and isSpectator[ids[n]] ~= true then
        local plot = player:GetStartingPlot();
        if plot ~= nil then
          taken[#taken + 1] = plot:GetIndex();
        end
      end
    end
  end
  Collect(PlayerManager.GetAliveMajorIDs(), PlayerManager.GetAliveMajorsCount());
  Collect(PlayerManager.GetAliveMinorIDs(), PlayerManager.GetAliveMinorsCount());

  for n = 1, #spectators do
    local bestIndex = nil;
    local bestDistance = -1;
    for plotIndex = 0, Map.GetPlotCount() - 1 do
      local plot = Map.GetPlotByIndex(plotIndex);
      if plot ~= nil and not plot:IsWater() and not plot:IsImpassable() then
        local nearest = nil;
        for t = 1, #taken do
          local distance = Map.GetPlotDistance(plotIndex, taken[t]);
          if nearest == nil or distance < nearest then
            nearest = distance;
            if nearest <= bestDistance then
              break;
            end
          end
        end
        if nearest == nil then
          nearest = 0;
        end
        if nearest > bestDistance and PassableLandNeighbours(plot) >= SPECTATOR_MIN_LAND_NEIGHBOURS then
          bestDistance = nearest;
          bestIndex = plotIndex;
        end
      end
    end
    local playerID = spectators[n];
    local player = Players[playerID];
    if bestIndex ~= nil and player ~= nil then
      player:SetStartingPlot(Map.GetPlotByIndex(bestIndex));
      taken[#taken + 1] = bestIndex;
      print("RBS_SPECTATOR player=" .. tostring(playerID)
        .. " plot=" .. tostring(bestIndex)
        .. " distance=" .. tostring(bestDistance));
    else
      print("RBS_SPECTATOR player=" .. tostring(playerID) .. " plot=-1 distance=-1");
    end
  end
end

local function CollectStartingPlots(playerIDs, playerCount, startsByIndex, reservedStartPlots, ownerStarts)
  for listIndex = 1, playerCount do
    local playerID = playerIDs[listIndex];
    local player = Players[playerID];
    if player ~= nil then
      local startPlot = player:GetStartingPlot();
      local spectator = startsByIndex ~= nil and IsSpectator(playerID);
      if spectator then
        print("RBS_SKIP player=" .. tostring(playerID)
          .. " start=" .. tostring(startPlot ~= nil and startPlot:GetIndex() or -1)
          .. " reason=SPECTATOR");
      end
      if startPlot ~= nil then
        local startIndex = startPlot:GetIndex();
        reservedStartPlots[startIndex] = true;
        if not spectator then
          ownerStarts[#ownerStarts + 1] = startIndex;
        end
        if startsByIndex ~= nil and not spectator then
          startsByIndex[#startsByIndex + 1] = {
            PlayerID = playerID,
            Plot = startPlot,
            PlotIndex = startIndex,
            Nearby = CollectNearbyPlots(startPlot)
          };
        end
      elseif startsByIndex ~= nil and not spectator then
        print("RBS_UNSATISFIED player=" .. tostring(playerID) .. " start=-1 resource=ALL reason=NO_STARTING_PLOT");
      end
    end
  end
end

local function CollectMajorStarts()
  local starts = {};
  local reservedStartPlots = {};
  local ownerStarts = {};

  local majorIDs = PlayerManager.GetAliveMajorIDs();
  CollectStartingPlots(majorIDs, PlayerManager.GetAliveMajorsCount(), starts, reservedStartPlots, ownerStarts);

  local minorIDs = PlayerManager.GetAliveMinorIDs();
  CollectStartingPlots(minorIDs, PlayerManager.GetAliveMinorsCount(), nil, reservedStartPlots, ownerStarts);

  table.sort(starts, function(left, right)
    if left.PlotIndex == right.PlotIndex then
      return left.PlayerID < right.PlayerID;
    end
    return left.PlotIndex < right.PlotIndex;
  end);

  return starts, reservedStartPlots, ownerStarts;
end

-- Nearest existing copy; ties keep the lowest plot index (nearby is sorted).
local function FindExistingResource(nearby, resourceIndex)
  local nearestPlot = nil;
  local nearestDistance = MAX_DISTANCE + 1;

  for nearbyNumber = 1, #nearby do
    local entry = nearby[nearbyNumber];
    local plot = entry.Plot;
    if entry.Distance < nearestDistance
      and plot:GetResourceCount() > 0
      and plot:GetResourceType() == resourceIndex then
      nearestPlot = plot;
      nearestDistance = entry.Distance;
    end
  end

  return nearestPlot, nearestDistance;
end

-- Best legal plot by preferred ring. Plots in the same ring are ordered by a
-- seed-derived key so placements scatter around the start instead of always
-- taking the lowest plot index; plot index settles any remaining tie.
-- Land search takes land plots only. The offshore search takes water plots
-- only and skips ring 1, the tiles next to the future capital. Lakes are
-- allowed: base generation places Oil on any legal Coast tile, lakes included,
-- and Offshore Oil Rigs can be built there.
local function FindPlacementPlot(startRecord, resourceDefinition, resourceIndex, resourceHash, reservedStartPlots, seed, offshore)
  local bestPlot = nil;
  local bestDistance = -1;
  local bestRank = MAX_DISTANCE + 1;
  local bestKey = CHECKSUM_MODULUS;
  local bestPlotIndex = -1;
  local nearby = startRecord.Nearby;
  local minimumDistance = offshore and 2 or 1;

  for nearbyNumber = 1, #nearby do
    local entry = nearby[nearbyNumber];
    local distance = entry.Distance;
    local plotIndex = entry.PlotIndex;
    if distance >= minimumDistance and reservedStartPlots[plotIndex] ~= true then
      local rank = GetRingRank(resourceDefinition, distance);
      if rank <= bestRank then
        local key = GetTieBreakKey(seed, startRecord.PlotIndex, resourceIndex, plotIndex);
        local better = rank < bestRank
          or key < bestKey
          or (key == bestKey and plotIndex < bestPlotIndex);
        local plot = entry.Plot;
        local water = plot:IsWater();
        if better
          and water == offshore
          and not plot:IsImpassable()
          and not plot:IsNaturalWonder()
          and plot:GetResourceCount() == 0
          and ResourceBuilder.CanHaveResource(plot, resourceHash) then
          bestPlot = plot;
          bestDistance = distance;
          bestRank = rank;
          bestKey = key;
          bestPlotIndex = plotIndex;
        end
      end
    end
  end

  return bestPlot, bestDistance;
end

-- Rings MAX_DISTANCE + 1 to FALLBACK_DISTANCE of a start, collected on first
-- use.
local function FarPlots(startRecord)
  if startRecord.Far == nil then
    startRecord.Far = CollectNearbyPlots(startRecord.Plot, MAX_DISTANCE + 1, FALLBACK_DISTANCE);
  end
  return startRecord.Far;
end

-- A plot at this distance from the start that is farther from every other
-- start (civilizations and city-states, spectators excluded), so the
-- fallback never serves a neighbour first.
local function IsCloserThanOthers(plotIndex, distance, startIndex, ownerStarts)
  for n = 1, #ownerStarts do
    local other = ownerStarts[n];
    if other ~= startIndex and Map.GetPlotDistance(plotIndex, other) <= distance then
      return false;
    end
  end
  return true;
end

-- Nearest existing copy in the fallback rings that is closer to this start
-- than to any other; ties keep the lowest plot index.
local function FindFarResource(startRecord, resourceIndex, ownerStarts)
  local far = FarPlots(startRecord);
  local nearestPlot = nil;
  local nearestDistance = FALLBACK_DISTANCE + 1;

  for n = 1, #far do
    local entry = far[n];
    local plot = entry.Plot;
    if entry.Distance < nearestDistance
      and plot:GetResourceCount() > 0
      and plot:GetResourceType() == resourceIndex
      and IsCloserThanOthers(entry.PlotIndex, entry.Distance, startRecord.PlotIndex, ownerStarts) then
      nearestPlot = plot;
      nearestDistance = entry.Distance;
    end
  end

  return nearestPlot, nearestDistance;
end

-- Fallback placement: the same legality as FindPlacementPlot, in the
-- fallback rings, nearest ring first, then the seed-derived key, then plot
-- index; only plots closer to this start than to any other.
local function FindFallbackPlot(startRecord, resourceIndex, resourceHash, reservedStartPlots, seed, offshore, ownerStarts)
  local far = FarPlots(startRecord);
  local bestPlot = nil;
  local bestDistance = FALLBACK_DISTANCE + 1;
  local bestKey = CHECKSUM_MODULUS;
  local bestPlotIndex = -1;

  for n = 1, #far do
    local entry = far[n];
    local distance = entry.Distance;
    local plotIndex = entry.PlotIndex;
    if distance <= bestDistance and reservedStartPlots[plotIndex] ~= true then
      local key = GetTieBreakKey(seed, startRecord.PlotIndex, resourceIndex, plotIndex);
      local better = distance < bestDistance
        or key < bestKey
        or (key == bestKey and plotIndex < bestPlotIndex);
      local plot = entry.Plot;
      if better
        and plot:IsWater() == offshore
        and not plot:IsImpassable()
        and not plot:IsNaturalWonder()
        and plot:GetResourceCount() == 0
        and ResourceBuilder.CanHaveResource(plot, resourceHash)
        and IsCloserThanOthers(plotIndex, distance, startRecord.PlotIndex, ownerStarts) then
        bestPlot = plot;
        bestDistance = distance;
        bestKey = key;
        bestPlotIndex = plotIndex;
      end
    end
  end

  return bestPlot, bestDistance;
end

-- For the log only: plots in the fallback rings that hold this resource or
-- could take it (land, and Coast for Oil) but lie at least as close to
-- another start, so the ownership rule turned them down.
local function CountCloserToOther(startRecord, resourceDefinition, resourceIndex, resourceHash, reservedStartPlots, ownerStarts)
  local far = FarPlots(startRecord);
  local count = 0;
  for n = 1, #far do
    local entry = far[n];
    local plot = entry.Plot;
    local holds = plot:GetResourceCount() > 0 and plot:GetResourceType() == resourceIndex;
    local legal = reservedStartPlots[entry.PlotIndex] ~= true
      and (not plot:IsWater() or resourceDefinition.OffshoreFallback == true)
      and not plot:IsImpassable()
      and not plot:IsNaturalWonder()
      and plot:GetResourceCount() == 0
      and ResourceBuilder.CanHaveResource(plot, resourceHash);
    if (holds or legal)
      and not IsCloserThanOthers(entry.PlotIndex, entry.Distance, startRecord.PlotIndex, ownerStarts) then
      count = count + 1;
    end
  end
  return count;
end

-- Plot:GetResourceType returns a database index, while ResourceBuilder's
-- placement functions use the resource type hash.
local function EnsureResource(startRecord, resourceDefinition, resourceIndex, resourceHash, reservedStartPlots, seed, ownerStarts)
  local existingPlot, existingDistance = FindExistingResource(startRecord.Nearby, resourceIndex);
  if existingPlot ~= nil then
    print(
      "RBS_RESOURCE player=" .. tostring(startRecord.PlayerID)
      .. " start=" .. tostring(startRecord.PlotIndex)
      .. " resource=" .. resourceDefinition.Type
      .. " status=EXISTING"
      .. " plot=" .. tostring(existingPlot:GetIndex())
      .. " distance=" .. tostring(existingDistance)
    );
    return true;
  end

  local placementPlot, placementDistance = FindPlacementPlot(
    startRecord,
    resourceDefinition,
    resourceIndex,
    resourceHash,
    reservedStartPlots,
    seed,
    false
  );
  local placedStatus = "PLACED";
  local unsatisfiedReason = "NO_LEGAL_LAND_PLOT_WITHIN_5";

  if placementPlot == nil and resourceDefinition.OffshoreFallback then
    placementPlot, placementDistance = FindPlacementPlot(
      startRecord,
      resourceDefinition,
      resourceIndex,
      resourceHash,
      reservedStartPlots,
      seed,
      true
    );
    placedStatus = "PLACED_OFFSHORE";
    unsatisfiedReason = "NO_LEGAL_LAND_OR_OFFSHORE_PLOT_WITHIN_5";
  end

  if placementPlot == nil then
    local farPlot, farDistance = FindFarResource(startRecord, resourceIndex, ownerStarts);
    if farPlot ~= nil then
      print(
        "RBS_RESOURCE player=" .. tostring(startRecord.PlayerID)
        .. " start=" .. tostring(startRecord.PlotIndex)
        .. " resource=" .. resourceDefinition.Type
        .. " status=EXISTING_FAR"
        .. " plot=" .. tostring(farPlot:GetIndex())
        .. " distance=" .. tostring(farDistance)
      );
      return true;
    end
    placementPlot, placementDistance = FindFallbackPlot(
      startRecord, resourceIndex, resourceHash, reservedStartPlots, seed, false, ownerStarts);
    placedStatus = "PLACED_FAR";
    unsatisfiedReason = "NO_LEGAL_LAND_PLOT_WITHIN_" .. tostring(FALLBACK_DISTANCE);
    if placementPlot == nil and resourceDefinition.OffshoreFallback then
      placementPlot, placementDistance = FindFallbackPlot(
        startRecord, resourceIndex, resourceHash, reservedStartPlots, seed, true, ownerStarts);
      placedStatus = "PLACED_OFFSHORE_FAR";
      unsatisfiedReason = "NO_LEGAL_LAND_OR_OFFSHORE_PLOT_WITHIN_" .. tostring(FALLBACK_DISTANCE);
    end
  end

  if placementPlot == nil then
    print(
      "RBS_UNSATISFIED player=" .. tostring(startRecord.PlayerID)
      .. " start=" .. tostring(startRecord.PlotIndex)
      .. " resource=" .. resourceDefinition.Type
      .. " reason=" .. unsatisfiedReason
      .. " closer_to_other=" .. tostring(CountCloserToOther(startRecord, resourceDefinition, resourceIndex, resourceHash, reservedStartPlots, ownerStarts))
    );
    return false;
  end

  ResourceBuilder.SetResourceType(placementPlot, resourceHash, 1);
  local placedResourceIndex = placementPlot:GetResourceType();
  if placedResourceIndex ~= resourceIndex then
    print(
      "RBS_UNSATISFIED player=" .. tostring(startRecord.PlayerID)
      .. " start=" .. tostring(startRecord.PlotIndex)
      .. " resource=" .. resourceDefinition.Type
      .. " reason=SET_RESOURCE_FAILED"
      .. " expected_index=" .. tostring(resourceIndex)
      .. " actual_index=" .. tostring(placedResourceIndex)
    );
    return false;
  end

  print(
    "RBS_RESOURCE player=" .. tostring(startRecord.PlayerID)
    .. " start=" .. tostring(startRecord.PlotIndex)
    .. " resource=" .. resourceDefinition.Type
    .. " status=" .. placedStatus
    .. " plot=" .. tostring(placementPlot:GetIndex())
    .. " distance=" .. tostring(placementDistance)
  );
  return true;
end

local SCORED_YIELDS = { YIELD_FOOD = true, YIELD_PRODUCTION = true };

-- Food plus production per type name from one yield-change table. A sum
-- does not depend on the order the rows arrive in.
local function SumScoredYields(changeTable, typeColumn)
  local sums = {};
  for row in changeTable() do
    if SCORED_YIELDS[row.YieldType] == true then
      local typeName = row[typeColumn];
      sums[typeName] = (sums[typeName] or 0) + row.YieldChange;
    end
  end
  return sums;
end

-- The same sums keyed by database index, the value the plot getters return.
local function ScoredYieldsByIndex(infoTable, typeColumn, sums)
  local byIndex = {};
  for row in infoTable() do
    byIndex[row.Index] = sums[row[typeColumn]] or 0;
  end
  return byIndex;
end

-- Terrain, feature and resource yields from the database (never
-- plot:GetYield), and the bonus resources that add food or production, in
-- index order. Nil when a table is missing.
local function LoadBonusYields()
  if GameInfo == nil
    or GameInfo.Terrains == nil or GameInfo.Features == nil or GameInfo.Resources == nil
    or GameInfo.Terrain_YieldChanges == nil or GameInfo.Feature_YieldChanges == nil
    or GameInfo.Resource_YieldChanges == nil then
    return nil;
  end

  local resourceSums = SumScoredYields(GameInfo.Resource_YieldChanges, "ResourceType");
  local yields = {
    Terrain = ScoredYieldsByIndex(GameInfo.Terrains, "TerrainType",
      SumScoredYields(GameInfo.Terrain_YieldChanges, "TerrainType")),
    Feature = ScoredYieldsByIndex(GameInfo.Features, "FeatureType",
      SumScoredYields(GameInfo.Feature_YieldChanges, "FeatureType")),
    Resource = ScoredYieldsByIndex(GameInfo.Resources, "ResourceType", resourceSums),
    Bonuses = {}
  };
  -- Strategic resources add nothing before their reveal technology, so the
  -- score leaves them out (the top-up has just placed some).
  for row in GameInfo.Resources() do
    if row.ResourceClassType == "RESOURCECLASS_STRATEGIC" then
      yields.Resource[row.Index] = 0;
    end
  end

  for row in GameInfo.Resources() do
    local gain = resourceSums[row.ResourceType] or 0;
    if row.ResourceClassType == "RESOURCECLASS_BONUS" and gain > 0 then
      yields.Bonuses[#yields.Bonuses + 1] = {
        Type = row.ResourceType,
        Index = row.Index,
        Hash = row.Hash,
        Yield = gain
      };
    end
  end
  table.sort(yields.Bonuses, function(left, right)
    return left.Index < right.Index;
  end);

  return yields;
end

-- An impassable plot counts 0; water counts with its own yields.
local function PlotScoredYield(plot, yields)
  if plot:IsImpassable() then
    return 0;
  end
  local total = yields.Terrain[plot:GetTerrainType()] or 0;
  local featureIndex = plot:GetFeatureType();
  if featureIndex ~= nil and featureIndex >= 0 then
    total = total + (yields.Feature[featureIndex] or 0);
  end
  if plot:GetResourceCount() > 0 then
    total = total + (yields.Resource[plot:GetResourceType()] or 0);
  end
  return total;
end

local function ScoreWeight(distance)
  if distance < 1 then
    return 0;
  elseif distance == 1 then
    return 2;
  elseif distance <= BONUS_SCORE_RADIUS then
    return 1;
  end
  return 0;
end

-- Food or production a civilization's ability adds on a terrain, which the
-- tile yields do not show (the same abilities as CIV_TILE_BONUSES in
-- RBS_StartBias.lua, here at their real yield): Mother Russia +1 Production
-- on tundra, Canada's farms on tundra +1 Food, Songs of the Jeli +1 Food at
-- the City Center per adjacent desert (counted on the desert tile, first
-- ring only). Faith is not scored. Canada's food needs a farm, so at most
-- MaxTiles tundra tiles count, the nearest (heaviest) first.
local CIV_SCORE_BONUSES = {
  CIVILIZATION_RUSSIA = { MaxDistance = 2, Terrains = { TERRAIN_TUNDRA = 1, TERRAIN_TUNDRA_HILLS = 1 } },
  CIVILIZATION_CANADA = { MaxDistance = 2, MaxTiles = 3, Terrains = { TERRAIN_TUNDRA = 1, TERRAIN_TUNDRA_HILLS = 1 } },
  CIVILIZATION_MALI = { MaxDistance = 1, Terrains = { TERRAIN_DESERT = 1, TERRAIN_DESERT_HILLS = 1 } }
};

-- terrain index -> extra yield for the start's civilization, or nil.
local function CivScoreBonus(startRecord)
  if PlayerConfigurations == nil or GameInfo == nil or GameInfo.Terrains == nil then
    return nil;
  end
  local config = PlayerConfigurations[startRecord.PlayerID];
  if config == nil then
    return nil;
  end
  local bonus = CIV_SCORE_BONUSES[config:GetCivilizationTypeName()];
  if bonus == nil then
    return nil;
  end
  local byIndex = {};
  for terrainType, value in pairs(bonus.Terrains) do
    local row = GameInfo.Terrains[terrainType];
    if row ~= nil then
      byIndex[row.Index] = value;
    end
  end
  return { MaxDistance = bonus.MaxDistance, MaxTiles = bonus.MaxTiles, ByIndex = byIndex };
end

-- The ability's part of StartScore: weight times the extra yield on every
-- passable tile from 1 to MaxDistance; with MaxTiles, only that many tiles,
-- the heaviest first. With changedIndex, that plot is scored as if its
-- terrain were changedTerrain (a terrain swap's gain).
local function CivBonusCredit(startRecord, changedIndex, changedTerrain)
  local civBonus = startRecord.CivScoreBonus;
  if not civBonus then
    return 0;
  end
  local credits = {};
  local nearby = startRecord.Nearby;
  for n = 1, #nearby do
    local entry = nearby[n];
    local distance = entry.Distance;
    if distance >= 1 and distance <= BONUS_SCORE_RADIUS and distance <= civBonus.MaxDistance
      and not entry.Plot:IsImpassable() then
      local terrain = entry.Plot:GetTerrainType();
      if entry.PlotIndex == changedIndex then
        terrain = changedTerrain;
      end
      local value = civBonus.ByIndex[terrain] or 0;
      if value > 0 then
        credits[#credits + 1] = ScoreWeight(distance) * value;
      end
    end
  end
  local count = #credits;
  if civBonus.MaxTiles ~= nil and count > civBonus.MaxTiles then
    table.sort(credits, function(left, right) return left > right; end);
    count = civBonus.MaxTiles;
  end
  local total = 0;
  for n = 1, count do
    total = total + credits[n];
  end
  return total;
end

local function StartScore(startRecord, yields)
  if startRecord.CivScoreBonus == nil then
    startRecord.CivScoreBonus = CivScoreBonus(startRecord) or false;
  end
  local nearby = startRecord.Nearby;
  local total = 0;
  for n = 1, #nearby do
    local entry = nearby[n];
    if entry.Distance <= BONUS_SCORE_RADIUS then
      total = total + ScoreWeight(entry.Distance) * PlotScoredYield(entry.Plot, yields);
    end
  end
  return total + CivBonusCredit(startRecord);
end

-- The legal (plot, bonus) pair with the largest score gain; ties go to the
-- seed-derived key, then the plot index, then the resource index. A pair
-- whose placement failed before is skipped. The plot must be closer to this
-- start than to any other and, for a first-ring plot, also farther than
-- BONUS_SCORE_RADIUS from every other start, so no bonus enters another
-- start's score. isolation widens that reach; nil keeps
-- BONUS_SCORE_RADIUS, which is all a resource needs, since chops count
-- features only.
local function FindBonusPair(startRecord, yields, reservedStartPlots, ownerStarts, seed, failedPairs, isolation)
  local best = nil;
  local nearby = startRecord.Nearby;
  local bonuses = yields.Bonuses;
  local reach = isolation or BONUS_SCORE_RADIUS;

  for n = 1, #nearby do
    local entry = nearby[n];
    local distance = entry.Distance;
    local plotIndex = entry.PlotIndex;
    local weight = ScoreWeight(distance);
    if distance >= 1
      and distance <= BONUS_MAX_DISTANCE
      and weight > 0
      and reservedStartPlots[plotIndex] ~= true then
      local plot = entry.Plot;
      if not plot:IsImpassable()
        and not plot:IsNaturalWonder()
        and plot:GetResourceCount() == 0
        and IsCloserThanOthers(plotIndex, math.max(distance, reach), startRecord.PlotIndex, ownerStarts) then
        for bonusNumber = 1, #bonuses do
          local bonus = bonuses[bonusNumber];
          local gain = weight * bonus.Yield;
          if best == nil or gain >= best.Gain then
            local key = GetTieBreakKey(seed, startRecord.PlotIndex, BONUS_KEY_OFFSET + bonus.Index, plotIndex);
            local better = best == nil
              or gain > best.Gain
              or key < best.Key
              or (key == best.Key and plotIndex < best.PlotIndex)
              or (key == best.Key and plotIndex == best.PlotIndex and bonus.Index < best.Bonus.Index);
            if better
              and failedPairs[tostring(plotIndex) .. ":" .. tostring(bonus.Index)] ~= true
              and ResourceBuilder.CanHaveResource(plot, bonus.Hash) then
              best = {
                Plot = plot,
                PlotIndex = plotIndex,
                Distance = distance,
                Bonus = bonus,
                Gain = gain,
                Key = key
              };
            end
          end
        end
      end
    end
  end

  return best;
end

-- The land starts with their scores, from the lowest score up (ties: plot
-- index, then player), and the total score. Without yields every score is 0
-- and the plot index decides.
local function LandStartsByScore(starts, yields)
  local land = {};
  local total = 0;
  for startNumber = 1, #starts do
    local startRecord = starts[startNumber];
    if not startRecord.Plot:IsWater() then
      local score = 0;
      if yields ~= nil then
        score = StartScore(startRecord, yields);
      end
      land[#land + 1] = { Record = startRecord, Score = score };
      total = total + score;
    end
  end

  table.sort(land, function(left, right)
    if left.Score ~= right.Score then
      return left.Score < right.Score;
    end
    if left.Record.PlotIndex ~= right.Record.PlotIndex then
      return left.Record.PlotIndex < right.Record.PlotIndex;
    end
    return left.Record.PlayerID < right.Record.PlayerID;
  end);
  return land, total;
end

-- Places the pair FindBonusPair chose and reads it back. A placement the
-- game refused is marked in failedPairs and logged; a kept one is appended
-- to placements as { PlayerID, PlotIndex, ResourceIndex }. Returns true when
-- the bonus is on the map.
local function PlaceBonusPair(startRecord, pair, failedPairs, placements)
  ResourceBuilder.SetResourceType(pair.Plot, pair.Bonus.Hash, 1);
  local placedResourceIndex = pair.Plot:GetResourceType();
  if placedResourceIndex ~= pair.Bonus.Index then
    failedPairs[tostring(pair.PlotIndex) .. ":" .. tostring(pair.Bonus.Index)] = true;
    print(
      "RBS_BONUS_FAILED player=" .. tostring(startRecord.PlayerID)
      .. " start=" .. tostring(startRecord.PlotIndex)
      .. " resource=" .. pair.Bonus.Type
      .. " plot=" .. tostring(pair.PlotIndex)
      .. " expected_index=" .. tostring(pair.Bonus.Index)
      .. " actual_index=" .. tostring(placedResourceIndex)
    );
    return false;
  end
  placements[#placements + 1] = {
    PlayerID = startRecord.PlayerID,
    PlotIndex = pair.PlotIndex,
    ResourceIndex = pair.Bonus.Index
  };
  print(
    "RBS_BONUS player=" .. tostring(startRecord.PlayerID)
    .. " start=" .. tostring(startRecord.PlotIndex)
    .. " resource=" .. pair.Bonus.Type
    .. " plot=" .. tostring(pair.PlotIndex)
    .. " distance=" .. tostring(pair.Distance)
    .. " gain=" .. tostring(pair.Gain)
  );
  return true;
end

-- Land starts from the lowest score up. The target is the average score of
-- every land start before any bonus, rounded up, so score >= target exactly
-- when score * starts >= total. A bonus plot lies outside every other
-- start's score and reach (FindBonusPair), so it cannot change another
-- start's result. Placed bonuses are appended to placements as
-- { PlayerID, PlotIndex, ResourceIndex }.
local function EvenBonusResources(starts, reservedStartPlots, ownerStarts, seed, placements)
  local yields = LoadBonusYields();
  if yields == nil then
    print("RBS_BONUS_END target=-1 starts=0 raised=0 added=0 reason=NO_YIELD_TABLES");
    return;
  end

  local land, total = LandStartsByScore(starts, yields);
  if #land == 0 then
    print("RBS_BONUS_END target=-1 starts=0 raised=0 added=0");
    return;
  end

  local target = math.floor((total + #land - 1) / #land);

  local raised = 0;
  for landNumber = 1, #land do
    local startRecord = land[landNumber].Record;
    local score = land[landNumber].Score;
    local added = 0;
    local failedPairs = {};

    while added < BONUS_MAX_PER_START and score < target do
      local pair = FindBonusPair(startRecord, yields, reservedStartPlots, ownerStarts, seed, failedPairs);
      if pair == nil then
        break;
      end

      if PlaceBonusPair(startRecord, pair, failedPairs, placements) then
        added = added + 1;
      end
      -- Read back from the map, so a failed placement that left another
      -- resource still counts as it stands.
      score = StartScore(startRecord, yields);
    end

    if added > 0 then
      raised = raised + 1;
    end
    print(
      "RBS_BONUS_START player=" .. tostring(startRecord.PlayerID)
      .. " start=" .. tostring(startRecord.PlotIndex)
      .. " score_before=" .. tostring(land[landNumber].Score)
      .. " score_after=" .. tostring(score)
      .. " target=" .. tostring(target)
      .. " added=" .. tostring(added)
    );
  end

  print(
    "RBS_BONUS_END target=" .. tostring(target)
    .. " starts=" .. tostring(#land)
    .. " raised=" .. tostring(raised)
    .. " added=" .. tostring(#placements)
  );
end

local LUXURY_TIER_NAMES = { "local", "continent", "map" };

-- The luxury tiles within LUXURY_RADIUS of a start on the current map, in
-- plot-index order, with the copies per type and the distinct type count.
local function LuxuryState(startRecord, luxuryByIndex)
  local state = { Tiles = {}, Copies = {}, Types = 0 };
  local nearby = startRecord.Nearby;
  for n = 1, #nearby do
    local entry = nearby[n];
    if entry.Distance <= LUXURY_RADIUS and entry.Plot:GetResourceCount() > 0 then
      local resourceIndex = entry.Plot:GetResourceType();
      if luxuryByIndex[resourceIndex] ~= nil then
        state.Tiles[#state.Tiles + 1] = { Entry = entry, ResourceIndex = resourceIndex };
        if state.Copies[resourceIndex] == nil then
          state.Copies[resourceIndex] = 0;
          state.Types = state.Types + 1;
        end
        state.Copies[resourceIndex] = state.Copies[resourceIndex] + 1;
      end
    end
  end
  return state;
end

-- The luxury types within LUXURY_LOCAL_DISTANCE of a start: its own
-- surroundings.
local function LocalLuxuryTypes(startRecord, luxuryByIndex)
  local localTypes = {};
  local around = CollectNearbyPlots(startRecord.Plot, 0, LUXURY_LOCAL_DISTANCE);
  for n = 1, #around do
    local plot = around[n].Plot;
    if plot:GetResourceCount() > 0 and luxuryByIndex[plot:GetResourceType()] ~= nil then
      localTypes[plot:GetResourceType()] = true;
    end
  end
  return localTypes;
end

-- The types the floor may add, in index order, each with its tier: 1 when
-- the type is in localTypes, 2 when it lies on the start's continent, 3 when
-- it lies anywhere on the map. Types already within LUXURY_RADIUS are left
-- out.
local function LuxuryCandidateTypes(state, luxuries, localTypes, onContinent, onMap)
  local candidates = {};
  for luxuryNumber = 1, #luxuries do
    local luxury = luxuries[luxuryNumber];
    if state.Copies[luxury.Index] == nil then
      local tier = nil;
      if localTypes[luxury.Index] == true then
        tier = 1;
      elseif onContinent ~= nil and onContinent[luxury.Index] == true then
        tier = 2;
      elseif onMap[luxury.Index] == true then
        tier = 3;
      end
      if tier ~= nil then
        candidates[#candidates + 1] = { Luxury = luxury, Tier = tier };
      end
    end
  end
  return candidates;
end

-- The pair to add: lowest tier, then the seed-derived key, then plot index,
-- then resource index. The plot lies LUXURY_MIN_DISTANCE to LUXURY_RADIUS
-- from the start and farther than LUXURY_RADIUS from every other start, so
-- it can never enter another start's count.
local function FindLuxuryPair(startRecord, candidates, reservedStartPlots, ownerStarts, seed, failedPairs)
  local best = nil;
  local nearby = startRecord.Nearby;
  for n = 1, #nearby do
    local entry = nearby[n];
    local plotIndex = entry.PlotIndex;
    if entry.Distance >= LUXURY_MIN_DISTANCE
      and entry.Distance <= LUXURY_RADIUS
      and reservedStartPlots[plotIndex] ~= true then
      local plot = entry.Plot;
      if not plot:IsImpassable()
        and not plot:IsNaturalWonder()
        and plot:GetResourceCount() == 0
        and IsCloserThanOthers(plotIndex, LUXURY_RADIUS, startRecord.PlotIndex, ownerStarts) then
        for candidateNumber = 1, #candidates do
          local candidate = candidates[candidateNumber];
          local luxury = candidate.Luxury;
          if best == nil or candidate.Tier <= best.Tier then
            local key = GetTieBreakKey(seed, startRecord.PlotIndex, LUXURY_ADD_KEY_OFFSET + luxury.Index, plotIndex);
            local better = best == nil
              or candidate.Tier < best.Tier
              or key < best.Key
              or (key == best.Key and plotIndex < best.PlotIndex)
              or (key == best.Key and plotIndex == best.PlotIndex and luxury.Index < best.Luxury.Index);
            if better
              and failedPairs[tostring(plotIndex) .. ":" .. tostring(luxury.Index)] ~= true
              and ResourceBuilder.CanHaveResource(plot, luxury.Hash) then
              best = {
                Plot = plot,
                PlotIndex = plotIndex,
                Luxury = luxury,
                Tier = candidate.Tier,
                Key = key
              };
            end
          end
        end
      end
    end
  end
  return best;
end

-- The tile to remove: a copy of a type with another copy within
-- LUXURY_RADIUS first, then a distinct type; farthest first, then the
-- seed-derived key, then plot index. Only tiles farther than LUXURY_RADIUS
-- from every other start, so a neighbour's luxury is never touched, and
-- never a removal that would leave fewer than LUXURY_MIN_TYPES types.
local function FindLuxuryRemoval(startRecord, state, reservedStartPlots, ownerStarts, seed, failedRemovals)
  local best = nil;
  for tileNumber = 1, #state.Tiles do
    local tile = state.Tiles[tileNumber];
    local entry = tile.Entry;
    local plotIndex = entry.PlotIndex;
    local duplicate = state.Copies[tile.ResourceIndex] > 1;
    if reservedStartPlots[plotIndex] ~= true
      and failedRemovals[plotIndex] ~= true
      and (duplicate or state.Types - 1 >= LUXURY_MIN_TYPES)
      and IsCloserThanOthers(plotIndex, LUXURY_RADIUS, startRecord.PlotIndex, ownerStarts) then
      local group = duplicate and 0 or 1;
      local key = GetTieBreakKey(seed, startRecord.PlotIndex, LUXURY_REMOVE_KEY_OFFSET + tile.ResourceIndex, plotIndex);
      local better = best == nil
        or group < best.Group
        or (group == best.Group and entry.Distance > best.Distance)
        or (group == best.Group and entry.Distance == best.Distance and key < best.Key)
        or (group == best.Group and entry.Distance == best.Distance and key == best.Key and plotIndex < best.PlotIndex);
      if better then
        best = {
          Plot = entry.Plot,
          PlotIndex = plotIndex,
          Distance = entry.Distance,
          ResourceIndex = tile.ResourceIndex,
          Group = group,
          Key = key
        };
      end
    end
  end
  return best;
end

-- Land starts in the bonus pass's order (score from the lowest up, on the
-- map before any luxury change). The types present around each start, on
-- each continent and on the map are read once, before any change, so one
-- start's changes never alter another start's tiers. An added tile has no
-- other start within LUXURY_RADIUS and a removed one neither, so no start's
-- changes reach another start's count. Every change is appended to changes as
-- { PlayerID, PlotIndex, ResourceIndex, Action } (1 added, 2 removed).
local function BalanceLuxuries(starts, reservedStartPlots, ownerStarts, seed, changes)
  local luxuries = {};
  local luxuryByIndex = {};
  for row in GameInfo.Resources() do
    if row.ResourceClassType == "RESOURCECLASS_LUXURY" then
      luxuries[#luxuries + 1] = { Type = row.ResourceType, Index = row.Index, Hash = row.Hash };
    end
  end
  table.sort(luxuries, function(left, right)
    return left.Index < right.Index;
  end);
  for luxuryNumber = 1, #luxuries do
    luxuryByIndex[luxuries[luxuryNumber].Index] = luxuries[luxuryNumber];
  end

  local onMap = {};
  local onContinent = {};
  for plotIndex = 0, Map.GetPlotCount() - 1 do
    local plot = Map.GetPlotByIndex(plotIndex);
    if plot ~= nil and plot:GetResourceCount() > 0 then
      local resourceIndex = plot:GetResourceType();
      if luxuryByIndex[resourceIndex] ~= nil then
        onMap[resourceIndex] = true;
        local continent = plot:GetContinentType();
        if continent ~= nil and continent >= 0 then
          if onContinent[continent] == nil then
            onContinent[continent] = {};
          end
          onContinent[continent][resourceIndex] = true;
        end
      end
    end
  end

  local land = LandStartsByScore(starts, LoadBonusYields());
  for landNumber = 1, #land do
    land[landNumber].LocalTypes = LocalLuxuryTypes(land[landNumber].Record, luxuryByIndex);
  end
  local addedTotal = 0;
  local removedTotal = 0;
  local fewestTypes = nil;
  local mostTypes = nil;

  for landNumber = 1, #land do
    local startRecord = land[landNumber].Record;
    local playerID = startRecord.PlayerID;
    local continent = startRecord.Plot:GetContinentType();
    local continentTypes = nil;
    if continent ~= nil and continent >= 0 then
      continentTypes = onContinent[continent];
    end
    local before = LuxuryState(startRecord, luxuryByIndex);
    local state = before;
    local addedFields = {};
    local removedFields = {};

    -- Floor.
    local failedPairs = {};
    while state.Types < LUXURY_MIN_TYPES do
      local candidates = LuxuryCandidateTypes(state, luxuries, land[landNumber].LocalTypes, continentTypes, onMap);
      local pair = FindLuxuryPair(startRecord, candidates, reservedStartPlots, ownerStarts, seed, failedPairs);
      if pair == nil then
        addedFields[#addedFields + 1] = "none";
        break;
      end
      ResourceBuilder.SetResourceType(pair.Plot, pair.Luxury.Hash, 1);
      local placedResourceIndex = pair.Plot:GetResourceType();
      if placedResourceIndex ~= pair.Luxury.Index then
        failedPairs[tostring(pair.PlotIndex) .. ":" .. tostring(pair.Luxury.Index)] = true;
        print(
          "RBS_LUX_FAILED player=" .. tostring(playerID)
          .. " start=" .. tostring(startRecord.PlotIndex)
          .. " action=add"
          .. " resource=" .. pair.Luxury.Type
          .. " plot=" .. tostring(pair.PlotIndex)
          .. " expected_index=" .. tostring(pair.Luxury.Index)
          .. " actual_index=" .. tostring(placedResourceIndex)
        );
      else
        addedTotal = addedTotal + 1;
        changes[#changes + 1] = {
          PlayerID = playerID, PlotIndex = pair.PlotIndex, ResourceIndex = pair.Luxury.Index, Action = 1
        };
        addedFields[#addedFields + 1] = pair.Luxury.Type .. "@" .. tostring(pair.PlotIndex)
          .. ":" .. LUXURY_TIER_NAMES[pair.Tier];
      end
      state = LuxuryState(startRecord, luxuryByIndex);
    end

    -- Cap.
    local failedRemovals = {};
    local allowance = 0;
    if RoseBetterStarts.LegendaryLuxuryAllowance ~= nil then
      allowance = RoseBetterStarts.LegendaryLuxuryAllowance[startRecord.PlotIndex] or 0;
    end
    while #state.Tiles > LUXURY_MAX_TILES + allowance do
      local removal = FindLuxuryRemoval(startRecord, state, reservedStartPlots, ownerStarts, seed, failedRemovals);
      if removal == nil then
        break;
      end
      ResourceBuilder.SetResourceType(removal.Plot, -1);
      local leftResourceIndex = removal.Plot:GetResourceType();
      local typeName = luxuryByIndex[removal.ResourceIndex].Type;
      if leftResourceIndex ~= -1 then
        failedRemovals[removal.PlotIndex] = true;
        print(
          "RBS_LUX_FAILED player=" .. tostring(playerID)
          .. " start=" .. tostring(startRecord.PlotIndex)
          .. " action=remove"
          .. " resource=" .. typeName
          .. " plot=" .. tostring(removal.PlotIndex)
          .. " expected_index=-1"
          .. " actual_index=" .. tostring(leftResourceIndex)
        );
      else
        removedTotal = removedTotal + 1;
        changes[#changes + 1] = {
          PlayerID = playerID, PlotIndex = removal.PlotIndex, ResourceIndex = removal.ResourceIndex, Action = 2
        };
        removedFields[#removedFields + 1] = typeName .. "@" .. tostring(removal.PlotIndex);
      end
      state = LuxuryState(startRecord, luxuryByIndex);
    end

    if fewestTypes == nil or state.Types < fewestTypes then
      fewestTypes = state.Types;
    end
    if mostTypes == nil or state.Types > mostTypes then
      mostTypes = state.Types;
    end
    print(
      "RBS_LUX player=" .. tostring(playerID)
      .. " start=" .. tostring(startRecord.PlotIndex)
      .. " types3_before=" .. tostring(before.Types)
      .. " count3_before=" .. tostring(#before.Tiles)
      .. " added=" .. (#addedFields > 0 and table.concat(addedFields, ",") or "-")
      .. " removed=" .. (#removedFields > 0 and table.concat(removedFields, ",") or "-")
      .. " types3_after=" .. tostring(state.Types)
      .. " count3_after=" .. tostring(#state.Tiles)
    );
  end

  print(
    "RBS_LUX_END starts=" .. tostring(#land)
    .. " added=" .. tostring(addedTotal)
    .. " removed=" .. tostring(removedTotal)
    .. " types3_min=" .. tostring(fewestTypes or 0)
    .. " types3_max=" .. tostring(mostTypes or 0)
  );
end

-- ---------------------------------------------------------------------------
-- Terrain balance (the settings enabled in TERRAIN_BALANCE_SETTINGS).
-- ---------------------------------------------------------------------------

-- The tables the terrain balance reads, loaded once per step. Chop is nil
-- when Feature_Removes is missing (then nothing counts as a chop feature),
-- ValidTerrains nil when Feature_ValidTerrains is missing (then no plot with
-- a feature has its terrain swapped). Food and Production are the bonus
-- yields per resource index, for the trim's food and production guard.
local function LoadTerraformData()
  local data = {
    Chop = nil, ChopRank = {}, Forest = nil, Jungle = nil, Oasis = nil, JungleTerrain = {}, ValidTerrains = nil, SwapTo = {},
    TerrainName = {}, FeatureName = {}, ResourceName = {}, Bonus = {}, Food = {}, Production = {}
  };
  for row in GameInfo.Terrains() do
    data.TerrainName[row.Index] = row.TerrainType;
  end
  for row in GameInfo.Features() do
    data.FeatureName[row.Index] = row.FeatureType;
  end
  for row in GameInfo.Resources() do
    data.ResourceName[row.Index] = row.ResourceType;
    if row.ResourceClassType == "RESOURCECLASS_BONUS" then
      data.Bonus[row.Index] = true;
    end
  end
  local forest = GameInfo.Features["FEATURE_FOREST"];
  if forest ~= nil then
    data.Forest = forest.Index;
  end
  local jungle = GameInfo.Features["FEATURE_JUNGLE"];
  if jungle ~= nil then
    data.Jungle = jungle.Index;
  end
  local oasis = GameInfo.Features["FEATURE_OASIS"];
  if oasis ~= nil then
    data.Oasis = oasis.Index;
  end
  for grassType, plainsType in pairs(JUNGLE_TERRAINS) do
    local grass = GameInfo.Terrains[grassType];
    local plains = GameInfo.Terrains[plainsType];
    if grass ~= nil and plains ~= nil then
      data.JungleTerrain[grass.Index] = plains.Index;
    end
  end
  if GameInfo.Feature_Removes ~= nil then
    data.Chop = {};
    for row in GameInfo.Feature_Removes() do
      local feature = GameInfo.Features[row.FeatureType];
      if feature ~= nil then
        data.Chop[feature.Index] = true;
        data.ChopRank[feature.Index] = CHOP_REMOVAL_RANKS[row.FeatureType] or 3;
      end
    end
  end
  if GameInfo.Feature_ValidTerrains ~= nil then
    data.ValidTerrains = {};
    for row in GameInfo.Feature_ValidTerrains() do
      local feature = GameInfo.Features[row.FeatureType];
      local terrain = GameInfo.Terrains[row.TerrainType];
      if feature ~= nil and terrain ~= nil then
        data.ValidTerrains[feature.Index] = data.ValidTerrains[feature.Index] or {};
        data.ValidTerrains[feature.Index][terrain.Index] = true;
      end
    end
  end
  for swapNumber = 1, #TERRAIN_SWAPS do
    local from = GameInfo.Terrains[TERRAIN_SWAPS[swapNumber].From];
    local to = GameInfo.Terrains[TERRAIN_SWAPS[swapNumber].To];
    if from ~= nil and to ~= nil then
      data.SwapTo[from.Index] = to.Index;
    end
  end
  if GameInfo.Resource_YieldChanges ~= nil then
    for row in GameInfo.Resource_YieldChanges() do
      local resource = GameInfo.Resources[row.ResourceType];
      if resource ~= nil then
        if row.YieldType == "YIELD_FOOD" then
          data.Food[resource.Index] = (data.Food[resource.Index] or 0) + row.YieldChange;
        elseif row.YieldType == "YIELD_PRODUCTION" then
          data.Production[resource.Index] = (data.Production[resource.Index] or 0) + row.YieldChange;
        end
      end
    end
  end
  return data;
end

-- The type name for the log; "-" for none.
local function TypeName(names, index)
  if index == nil or index < 0 then
    return "-";
  end
  return names[index] or tostring(index);
end

-- What the terrain balance must leave alone for this start's civilization:
-- its StartBias features, terrains and resources, and the terrains its
-- ability scores (CIV_SCORE_BONUSES). Sets keyed by database index, cached
-- on the start record.
local function BiasProtection(startRecord)
  if startRecord.Protection ~= nil then
    return startRecord.Protection;
  end
  local protection = { Features = {}, Terrains = {}, Resources = {} };
  local civType = nil;
  if PlayerConfigurations ~= nil and PlayerConfigurations[startRecord.PlayerID] ~= nil then
    civType = PlayerConfigurations[startRecord.PlayerID]:GetCivilizationTypeName();
  end
  if civType ~= nil then
    -- Only the tiers the start-bias module enforces are protected: tiers 1
    -- and 2, and the civilization's strongest tier when it has neither (a
    -- weaker catch-all row, such as Maya's tier-3 terrains, never counts).
    local strongest = nil;
    local biasTables = { GameInfo.StartBiasTerrains, GameInfo.StartBiasFeatures,
      GameInfo.StartBiasResources, GameInfo.StartBiasRivers };
    for t = 1, #biasTables do
      if biasTables[t] ~= nil then
        for row in biasTables[t]() do
          local tier = tonumber(row.Tier);
          if row.CivilizationType == civType and tier ~= nil and (strongest == nil or tier < strongest) then
            strongest = tier;
          end
        end
      end
    end
    local function Counts(row)
      local tier = tonumber(row.Tier);
      return tier == nil or tier <= 2 or tier == strongest;
    end
    local function Collect(biasTable, column, infoTable, into)
      if biasTable == nil or infoTable == nil then
        return;
      end
      for row in biasTable() do
        if row.CivilizationType == civType and row[column] ~= nil and Counts(row) then
          local target = infoTable[row[column]];
          if target ~= nil then
            into[target.Index] = true;
          end
        end
      end
    end
    Collect(GameInfo.StartBiasFeatures, "FeatureType", GameInfo.Features, protection.Features);
    Collect(GameInfo.StartBiasTerrains, "TerrainType", GameInfo.Terrains, protection.Terrains);
    Collect(GameInfo.StartBiasResources, "ResourceType", GameInfo.Resources, protection.Resources);
    local bonus = CIV_SCORE_BONUSES[civType];
    if bonus ~= nil then
      for terrainType, _ in pairs(bonus.Terrains) do
        local row = GameInfo.Terrains[terrainType];
        if row ~= nil then
          protection.Terrains[row.Index] = true;
        end
      end
    end
  end
  startRecord.Protection = protection;
  return protection;
end

-- The median of a list of integers: the middle value, or for an even count
-- the two middle values' mean rounded up.
local function MedianOf(values)
  local sorted = {};
  for n = 1, #values do
    sorted[n] = values[n];
  end
  table.sort(sorted);
  local count = #sorted;
  if count == 0 then
    return nil;
  end
  if count % 2 == 1 then
    return sorted[math.floor((count + 1) / 2)];
  end
  local half = math.floor(count / 2);
  return math.floor((sorted[half] + sorted[half + 1] + 1) / 2);
end

-- Chop features one to CHOP_RADIUS tiles from the start.
local function ChopCount(startRecord, chop)
  local count = 0;
  local nearby = startRecord.Nearby;
  for n = 1, #nearby do
    local entry = nearby[n];
    if entry.Distance >= 1 and entry.Distance <= CHOP_RADIUS then
      local featureIndex = entry.Plot:GetFeatureType();
      if featureIndex ~= nil and featureIndex >= 0 and chop[featureIndex] == true then
        count = count + 1;
      end
    end
  end
  return count;
end

-- The feature a plot had before the terrain balance changed it. The
-- rainforest rule reads neighbours this way, so one start's changes never
-- steer another start's picks.
local function OriginalFeature(state, plot)
  local original = state.OriginalFeature[plot:GetIndex()];
  if original ~= nil then
    return original;
  end
  return plot:GetFeatureType();
end

local function NextToOriginalFeature(state, plot, featureIndex)
  for direction = 0, 5 do
    local other = Map.GetAdjacentPlot(plot:GetX(), plot:GetY(), direction);
    if other ~= nil and OriginalFeature(state, other) == featureIndex then
      return true;
    end
  end
  return false;
end

-- Whether a neighbour of the plot has a feature now (featureIndex nil: any
-- feature). Only for plots within YIELD_CHANGE_DISTANCE of the start: their
-- neighbours lie within TERRAFORM_ISOLATION, where only this start's own
-- changes reach, so the start order cannot change the answer. Farther out
-- (the chop step) read OriginalFeature instead.
local function NextToFeature(plot, featureIndex)
  for direction = 0, 5 do
    local other = Map.GetAdjacentPlot(plot:GetX(), plot:GetY(), direction);
    if other ~= nil then
      local otherFeature = other:GetFeatureType();
      if otherFeature ~= nil and otherFeature >= 0 and (featureIndex == nil or otherFeature == featureIndex) then
        return true;
      end
    end
  end
  return false;
end

-- A land plot the balance may change: passable, no natural wonder, no
-- start, no resource, and farther than TERRAFORM_ISOLATION from every other
-- start.
local function OpenTerraformPlot(entry, startRecord, reservedStartPlots, ownerStarts)
  local plot = entry.Plot;
  return reservedStartPlots[entry.PlotIndex] ~= true
    and not plot:IsWater()
    and not plot:IsImpassable()
    and not plot:IsNaturalWonder()
    and plot:GetResourceCount() == 0
    and IsCloserThanOthers(entry.PlotIndex, math.max(entry.Distance, TERRAFORM_ISOLATION), startRecord.PlotIndex, ownerStarts);
end

-- Whether rainforest may go on a plot, and the terrain it then needs (nil
-- for none): grassland becomes plains (JUNGLE_TERRAINS), but not where the
-- civilization's bias uses that grassland.
local function JungleTerrainFor(data, plot, protection)
  local terrain = plot:GetTerrainType();
  local to = data.JungleTerrain[terrain];
  if to == nil then
    return true, nil;
  end
  if protection.Terrains[terrain] == true then
    return false, nil;
  end
  return true, to;
end

-- The woods or rainforest a plot without a feature may take, and the
-- terrain rainforest needs there (JungleTerrainFor): rainforest when a
-- neighbour had rainforest and the plot can have it, else woods when it can
-- have them, else nil. Only chop features count.
local function ChopFeatureFor(state, data, plot, protection)
  if data.Jungle ~= nil and data.Chop[data.Jungle] == true
    and NextToOriginalFeature(state, plot, data.Jungle)
    and TerrainBuilder.CanHaveFeature(plot, data.Jungle) then
    local allowed, terrain = JungleTerrainFor(data, plot, protection);
    if allowed then
      return data.Jungle, terrain;
    end
  end
  if data.Forest ~= nil and data.Chop[data.Forest] == true
    and TerrainBuilder.CanHaveFeature(plot, data.Forest) then
    return data.Forest, nil;
  end
  return nil, nil;
end

-- Sets a plot's feature (-1 removes it) and reads it back; true when it
-- took. The plot's feature before the balance is kept for the rainforest
-- rule.
local function ChangeFeature(state, plot, featureIndex)
  local plotIndex = plot:GetIndex();
  if state.OriginalFeature[plotIndex] == nil then
    state.OriginalFeature[plotIndex] = plot:GetFeatureType();
  end
  TerrainBuilder.SetFeatureType(plot, featureIndex);
  return plot:GetFeatureType() == featureIndex;
end

-- Swaps a plot's terrain and reads it back; true when the new terrain took
-- and the plot kept its feature. Otherwise the old terrain and feature are
-- set again, so a refused swap leaves the plot as it was where the game
-- allows.
local function ChangeTerrain(state, plot, terrainIndex)
  local plotIndex = plot:GetIndex();
  local oldTerrain = plot:GetTerrainType();
  local oldFeature = plot:GetFeatureType();
  if state.OriginalFeature[plotIndex] == nil then
    state.OriginalFeature[plotIndex] = oldFeature;
  end
  TerrainBuilder.SetTerrainType(plot, terrainIndex);
  if plot:GetTerrainType() == terrainIndex and plot:GetFeatureType() == oldFeature then
    return true;
  end
  if plot:GetTerrainType() ~= oldTerrain then
    TerrainBuilder.SetTerrainType(plot, oldTerrain);
  end
  if plot:GetFeatureType() ~= oldFeature then
    TerrainBuilder.SetFeatureType(plot, oldFeature);
  end
  return false;
end

-- Adds a feature to a plot without one and, when given, sets the terrain it
-- needs; true when both took. A refused terrain removes the feature again,
-- so the plot is left as it was where the game allows.
local function AddFeature(state, plot, featureIndex, terrainIndex)
  if not ChangeFeature(state, plot, featureIndex) then
    return false;
  end
  if terrainIndex == nil or ChangeTerrain(state, plot, terrainIndex) then
    return true;
  end
  TerrainBuilder.SetFeatureType(plot, -1);
  return false;
end

-- Failed changes are kept per plot and per layer (feature, terrain,
-- resource), so a plot the game refused once is not tried again.
local TERRAFORM_LAYERS = {
  chop_add = "f", chop_remove = "f", yield_feature = "f", trim_feature = "f",
  terrain = "t", desert_clear = "t", mountain_hill = "t", trim_resource = "r"
};

local function TerraformRefused(state, kind, plotIndex)
  return state.Failed[TERRAFORM_LAYERS[kind] .. ":" .. tostring(plotIndex)] == true;
end

-- Logs a change and appends it to state.Changes as { Kind, PlotIndex,
-- NewIndex } (the kind's code and the new type index, -1 for a removal).
-- Rainforest that turned grassland into plains also appends that terrain
-- change (the terrain kind's code) and logs terrain=from>to.
local function RecordTerraform(state, startRecord, kind, pick, fromName, toName, gain, newIndex, terrainNames)
  state.Changes[#state.Changes + 1] = {
    Kind = TERRAFORM_KIND_CODES[kind], PlotIndex = pick.PlotIndex, NewIndex = newIndex
  };
  local terrainField = "";
  if pick.Terrain ~= nil then
    state.Changes[#state.Changes + 1] = {
      Kind = TERRAFORM_KIND_CODES.terrain, PlotIndex = pick.PlotIndex, NewIndex = pick.Terrain
    };
    terrainField = " terrain=" .. TypeName(terrainNames, pick.TerrainFrom) .. ">" .. TypeName(terrainNames, pick.Terrain);
  end
  print(
    "RBS_TERRAFORM player=" .. tostring(startRecord.PlayerID)
    .. " start=" .. tostring(startRecord.PlotIndex)
    .. " kind=" .. kind
    .. " plot=" .. tostring(pick.PlotIndex)
    .. " distance=" .. tostring(pick.Distance)
    .. " from=" .. fromName
    .. " to=" .. toName
    .. " gain=" .. tostring(gain)
    .. terrainField
  );
end

local function RecordTerraformFailure(state, startRecord, kind, pick, expectedName, actualName)
  state.Failed[TERRAFORM_LAYERS[kind] .. ":" .. tostring(pick.PlotIndex)] = true;
  print(
    "RBS_TERRAFORM_FAILED player=" .. tostring(startRecord.PlayerID)
    .. " start=" .. tostring(startRecord.PlotIndex)
    .. " kind=" .. kind
    .. " plot=" .. tostring(pick.PlotIndex)
    .. " expected=" .. expectedName
    .. " actual=" .. actualName
  );
end

-- Whether the start's protected terrains (BiasProtection: the enforced
-- StartBias tiers and the CIV_SCORE_BONUSES terrains) hold flat desert.
local function IsDesertCiv(startRecord)
  local desert = GameInfo.Terrains["TERRAIN_DESERT"];
  return desert ~= nil and BiasProtection(startRecord).Terrains[desert.Index] == true;
end

-- Whether the start's protected terrains hold any mountain terrain.
local function IsMountainCiv(startRecord)
  local protected = BiasProtection(startRecord).Terrains;
  for row in GameInfo.Terrains() do
    if protected[row.Index] == true and string.sub(row.TerrainType, -9) == "_MOUNTAIN" then
      return true;
    end
  end
  return false;
end

-- resource index -> set of terrain indices it may sit on
-- (Resource_ValidTerrains); nil when the table is missing.
local function LoadResourceTerrains()
  if GameInfo.Resource_ValidTerrains == nil then
    return nil;
  end
  local valid = {};
  for row in GameInfo.Resource_ValidTerrains() do
    local resource = GameInfo.Resources[row.ResourceType];
    local terrain = GameInfo.Terrains[row.TerrainType];
    if resource ~= nil and terrain ~= nil then
      valid[resource.Index] = valid[resource.Index] or {};
      valid[resource.Index][terrain.Index] = true;
    end
  end
  return valid;
end

-- Whether the plot's resource, if any, may sit on the terrain; without
-- Resource_ValidTerrains, a plot with a resource never may.
local function ResourceKept(plot, terrainIndex, resourceTerrains)
  if plot:GetResourceCount() == 0 then
    return true;
  end
  if resourceTerrains == nil then
    return false;
  end
  local valid = resourceTerrains[plot:GetResourceType()];
  return valid ~= nil and valid[terrainIndex] == true;
end

-- A clearing change's score gain: the start's score after the change minus
-- before (0 beyond BONUS_SCORE_RADIUS or without the yield tables).
local function ClearingGain(startRecord, yields, distance, scoreBefore)
  if yields == nil or distance > BONUS_SCORE_RADIUS then
    return 0;
  end
  return StartScore(startRecord, yields) - scoreBefore;
end

-- Step A (DesertClear). Land starts in plot-index order, each start's plots
-- in plot-index order. Every change lies closer to its own start than to
-- any other start, and farther than TERRAFORM_ISOLATION from every other
-- start, so no start's changes reach another start's candidates.
local function ClearDesert(state, starts, reservedStartPlots, ownerStarts, seed)
  local radius = state.Settings.DesertClear or 0;
  if radius <= 0 then
    return;
  end
  radius = math.min(radius, MAX_DISTANCE);
  local yields = LoadBonusYields();
  local resourceTerrains = LoadResourceTerrains();
  local data = LoadTerraformData();
  local clearTo = {};
  for n = 1, #DESERT_CLEARING do
    local from = GameInfo.Terrains[DESERT_CLEARING[n].From];
    local grass = GameInfo.Terrains[DESERT_CLEARING[n].Grass];
    local plains = GameInfo.Terrains[DESERT_CLEARING[n].Plains];
    if from ~= nil and grass ~= nil and plains ~= nil then
      clearTo[from.Index] = { Grass = grass.Index, Plains = plains.Index };
    end
  end

  local landCount = 0;
  local desertCivs = 0;
  local clearedTotal = 0;
  local failedTotal = 0;
  for startNumber = 1, #starts do
    local startRecord = starts[startNumber];
    if not startRecord.Plot:IsWater() then
      landCount = landCount + 1;
      local desertCiv = IsDesertCiv(startRecord);
      local candidates, cleared, failed = 0, 0, 0;
      local skippedFeature, skippedProtected, skippedOther, skippedResource = 0, 0, 0, 0;
      local status;
      if desertCiv then
        desertCivs = desertCivs + 1;
        status = "desert_civ";
      else
        local protection = BiasProtection(startRecord);
        local nearby = startRecord.Nearby;
        for n = 1, #nearby do
          local entry = nearby[n];
          local distance = entry.Distance;
          local plot = entry.Plot;
          local oldTerrain = plot:GetTerrainType();
          local targets = clearTo[oldTerrain];
          if distance >= 1 and distance <= radius and targets ~= nil
            and not plot:IsWater() and not plot:IsImpassable() then
            candidates = candidates + 1;
            local featureIndex = plot:GetFeatureType();
            local newTerrain = targets.Plains;
            if GetTieBreakKey(seed, startRecord.PlotIndex, DESERT_CLEAR_KEY_OFFSET, entry.PlotIndex) % 2 == 0 then
              newTerrain = targets.Grass;
            end
            if featureIndex ~= nil and featureIndex >= 0 then
              skippedFeature = skippedFeature + 1;
            elseif protection.Terrains[oldTerrain] == true then
              skippedProtected = skippedProtected + 1;
            elseif reservedStartPlots[entry.PlotIndex] == true
              or not IsCloserThanOthers(entry.PlotIndex, math.max(distance, TERRAFORM_ISOLATION), startRecord.PlotIndex, ownerStarts) then
              skippedOther = skippedOther + 1;
            elseif not ResourceKept(plot, newTerrain, resourceTerrains) then
              skippedResource = skippedResource + 1;
            else
              local scoreBefore = 0;
              if yields ~= nil and distance <= BONUS_SCORE_RADIUS then
                scoreBefore = StartScore(startRecord, yields);
              end
              local pick = { Plot = plot, PlotIndex = entry.PlotIndex, Distance = distance };
              if ChangeTerrain(state, plot, newTerrain) then
                cleared = cleared + 1;
                RecordTerraform(state, startRecord, "desert_clear", pick, TypeName(data.TerrainName, oldTerrain),
                  TypeName(data.TerrainName, newTerrain), ClearingGain(startRecord, yields, distance, scoreBefore), newTerrain);
              else
                failed = failed + 1;
                RecordTerraformFailure(state, startRecord, "desert_clear", pick,
                  TypeName(data.TerrainName, newTerrain), TypeName(data.TerrainName, plot:GetTerrainType()));
              end
            end
          end
        end
        if cleared > 0 then
          status = "cleared";
        elseif candidates == 0 then
          status = "no_desert";
        else
          status = "kept";
        end
      end
      clearedTotal = clearedTotal + cleared;
      failedTotal = failedTotal + failed;
      print(
        "RBS_DESERT_START player=" .. tostring(startRecord.PlayerID)
        .. " start=" .. tostring(startRecord.PlotIndex)
        .. " candidates=" .. tostring(candidates)
        .. " cleared=" .. tostring(cleared)
        .. " failed=" .. tostring(failed)
        .. " skipped_feature=" .. tostring(skippedFeature)
        .. " skipped_protected=" .. tostring(skippedProtected)
        .. " skipped_other_start=" .. tostring(skippedOther)
        .. " skipped_resource=" .. tostring(skippedResource)
        .. " status=" .. status
      );
    end
  end
  print(
    "RBS_DESERT_END radius=" .. tostring(radius)
    .. " starts=" .. tostring(landCount)
    .. " desert_civs=" .. tostring(desertCivs)
    .. " cleared=" .. tostring(clearedTotal)
    .. " failed=" .. tostring(failedTotal)
  );
end

-- Step B (MountainHills). Land starts in plot-index order; only first-ring
-- plots, which lie within TERRAFORM_ISOLATION of no other start. A start
-- prints its line only when it has a first-ring mountain on a river or the
-- coast.
local function FlattenMountains(state, starts, reservedStartPlots, ownerStarts)
  if state.Settings.MountainHills ~= true then
    return;
  end
  local yields = LoadBonusYields();
  local resourceTerrains = LoadResourceTerrains();
  local data = LoadTerraformData();
  local hillsFor = {};
  for n = 1, #MOUNTAIN_HILLS do
    local from = GameInfo.Terrains[MOUNTAIN_HILLS[n].From];
    local to = GameInfo.Terrains[MOUNTAIN_HILLS[n].To];
    if from ~= nil and to ~= nil then
      hillsFor[from.Index] = to.Index;
    end
  end

  local landCount = 0;
  local mountainCivs = 0;
  local changedTotal = 0;
  local failedTotal = 0;
  for startNumber = 1, #starts do
    local startRecord = starts[startNumber];
    if not startRecord.Plot:IsWater() then
      landCount = landCount + 1;
      local mountainCiv = IsMountainCiv(startRecord);
      if mountainCiv then
        mountainCivs = mountainCivs + 1;
      end
      local protection = BiasProtection(startRecord);
      local candidates, changed, failed = 0, 0, 0;
      local skippedFeature, skippedProtected, skippedOther, skippedResource = 0, 0, 0, 0;
      local nearby = startRecord.Nearby;
      for n = 1, #nearby do
        local entry = nearby[n];
        local plot = entry.Plot;
        local oldTerrain = plot:GetTerrainType();
        local newTerrain = hillsFor[oldTerrain];
        if entry.Distance == 1 and newTerrain ~= nil and not plot:IsWater()
          and (plot:IsRiver() or plot:IsCoastalLand()) then
          candidates = candidates + 1;
          local featureIndex = plot:GetFeatureType();
          if mountainCiv then
            -- The whole start keeps its mountains.
          elseif featureIndex ~= nil and featureIndex >= 0 then
            skippedFeature = skippedFeature + 1;
          elseif protection.Terrains[oldTerrain] == true then
            skippedProtected = skippedProtected + 1;
          elseif reservedStartPlots[entry.PlotIndex] == true
            or not IsCloserThanOthers(entry.PlotIndex, TERRAFORM_ISOLATION, startRecord.PlotIndex, ownerStarts) then
            skippedOther = skippedOther + 1;
          elseif not ResourceKept(plot, newTerrain, resourceTerrains) then
            skippedResource = skippedResource + 1;
          else
            local scoreBefore = 0;
            if yields ~= nil then
              scoreBefore = StartScore(startRecord, yields);
            end
            local pick = { Plot = plot, PlotIndex = entry.PlotIndex, Distance = entry.Distance };
            if ChangeTerrain(state, plot, newTerrain) then
              changed = changed + 1;
              RecordTerraform(state, startRecord, "mountain_hill", pick, TypeName(data.TerrainName, oldTerrain),
                TypeName(data.TerrainName, newTerrain), ClearingGain(startRecord, yields, entry.Distance, scoreBefore), newTerrain);
            else
              failed = failed + 1;
              RecordTerraformFailure(state, startRecord, "mountain_hill", pick,
                TypeName(data.TerrainName, newTerrain), TypeName(data.TerrainName, plot:GetTerrainType()));
            end
          end
        end
      end
      changedTotal = changedTotal + changed;
      failedTotal = failedTotal + failed;
      if candidates > 0 then
        local status = "changed";
        if mountainCiv then
          status = "mountain_civ";
        elseif changed == 0 then
          status = "kept";
        end
        print(
          "RBS_MOUNTAIN_START player=" .. tostring(startRecord.PlayerID)
          .. " start=" .. tostring(startRecord.PlotIndex)
          .. " candidates=" .. tostring(candidates)
          .. " changed=" .. tostring(changed)
          .. " failed=" .. tostring(failed)
          .. " skipped_feature=" .. tostring(skippedFeature)
          .. " skipped_protected=" .. tostring(skippedProtected)
          .. " skipped_other_start=" .. tostring(skippedOther)
          .. " skipped_resource=" .. tostring(skippedResource)
          .. " status=" .. status
        );
      end
    end
  end
  print(
    "RBS_MOUNTAIN_END starts=" .. tostring(landCount)
    .. " mountain_civs=" .. tostring(mountainCivs)
    .. " changed=" .. tostring(changedTotal)
    .. " failed=" .. tostring(failedTotal)
  );
end

-- The plot to add a chop feature to: CHOP_MIN_DISTANCE to CHOP_RADIUS out,
-- no feature, open (OpenTerraformPlot), and a feature it can take
-- (ChopFeatureFor); the farthest first, then the seed-derived key, then the
-- plot index.
local function FindChopAddition(state, data, startRecord, reservedStartPlots, ownerStarts, seed)
  local best = nil;
  local nearby = startRecord.Nearby;
  for n = 1, #nearby do
    local entry = nearby[n];
    local distance = entry.Distance;
    if distance >= CHOP_MIN_DISTANCE and distance <= CHOP_RADIUS
      and (best == nil or distance >= best.Distance)
      and not TerraformRefused(state, "chop_add", entry.PlotIndex)
      and entry.Plot:GetFeatureType() < 0
      and OpenTerraformPlot(entry, startRecord, reservedStartPlots, ownerStarts) then
      local featureIndex, terrainIndex = ChopFeatureFor(state, data, entry.Plot, BiasProtection(startRecord));
      if featureIndex ~= nil then
        local key = GetTieBreakKey(seed, startRecord.PlotIndex, CHOP_ADD_KEY_OFFSET + featureIndex, entry.PlotIndex);
        local better = best == nil
          or distance > best.Distance
          or key < best.Key
          or (key == best.Key and entry.PlotIndex < best.PlotIndex);
        if better then
          best = {
            Plot = entry.Plot, PlotIndex = entry.PlotIndex, Distance = distance, Feature = featureIndex, Key = key,
            Terrain = terrainIndex, TerrainFrom = entry.Plot:GetTerrainType()
          };
        end
      end
    end
  end
  return best;
end

-- The chop feature to remove: CHOP_MIN_DISTANCE to CHOP_RADIUS out, on a
-- plot with no resource (a resource may need its feature) and no natural
-- wonder, never a feature of the civilization's start bias, farther than
-- TERRAFORM_ISOLATION from every other start; marsh, then rainforest, then
-- woods, the farthest first, then the seed-derived key, then the plot index.
local function FindChopRemoval(state, data, startRecord, protection, reservedStartPlots, ownerStarts, seed)
  local best = nil;
  local nearby = startRecord.Nearby;
  for n = 1, #nearby do
    local entry = nearby[n];
    local distance = entry.Distance;
    local plot = entry.Plot;
    local featureIndex = plot:GetFeatureType();
    if distance >= CHOP_MIN_DISTANCE and distance <= CHOP_RADIUS
      and featureIndex ~= nil and featureIndex >= 0
      and data.Chop[featureIndex] == true
      and protection.Features[featureIndex] ~= true
      and not TerraformRefused(state, "chop_remove", entry.PlotIndex)
      and reservedStartPlots[entry.PlotIndex] ~= true
      and plot:GetResourceCount() == 0
      and not plot:IsNaturalWonder()
      and IsCloserThanOthers(entry.PlotIndex, math.max(distance, TERRAFORM_ISOLATION), startRecord.PlotIndex, ownerStarts) then
      local rank = data.ChopRank[featureIndex] or 3;
      local key = GetTieBreakKey(seed, startRecord.PlotIndex, CHOP_REMOVE_KEY_OFFSET + featureIndex, entry.PlotIndex);
      local better = best == nil
        or rank < best.Rank
        or (rank == best.Rank and distance > best.Distance)
        or (rank == best.Rank and distance == best.Distance and key < best.Key)
        or (rank == best.Rank and distance == best.Distance and key == best.Key and entry.PlotIndex < best.PlotIndex);
      if better then
        best = {
          Plot = plot, PlotIndex = entry.PlotIndex, Distance = distance, Feature = featureIndex, Rank = rank, Key = key
        };
      end
    end
  end
  return best;
end

-- The yields step's target over land starts (LandStartsByScore): the median
-- score (Target "median"), else the rounded-up average.
local function YieldTarget(settings, land, total)
  if settings.Target == "median" then
    local scores = {};
    for landNumber = 1, #land do
      scores[landNumber] = land[landNumber].Score;
    end
    return MedianOf(scores);
  end
  return math.floor((total + #land - 1) / #land);
end

-- Step 1 (when Chop). Land starts in plot-index order. The median is taken
-- over every land start's count before any change; no change lies within
-- TERRAFORM_ISOLATION of another start, so no start's changes alter another
-- start's count. Each land start keeps its band (ChopLow, ChopHigh) for the
-- yield step.
local function BalanceChops(state, starts, reservedStartPlots, ownerStarts, seed)
  if not state.Settings.Chop then
    return;
  end
  local data = LoadTerraformData();
  if data.Chop == nil then
    print("RBS_CHOP_END median=-1 starts=0 changes=0 reason=NO_CHOP_FEATURES");
    return;
  end

  local land = {};
  local counts = {};
  for startNumber = 1, #starts do
    local startRecord = starts[startNumber];
    if not startRecord.Plot:IsWater() then
      land[#land + 1] = startRecord;
      counts[#counts + 1] = ChopCount(startRecord, data.Chop);
    end
  end
  if #land == 0 then
    print("RBS_CHOP_END median=-1 starts=0 changes=0");
    return;
  end

  local median = MedianOf(counts);
  local settings = state.Settings;
  local low = math.max(0, median - settings.ChopTolerance);
  local high = median + settings.ChopTolerance;
  local changesBefore = #state.Changes;

  -- Removal never takes chops from a start whose yield score, read before
  -- the chops, is below the yields step's target.
  local weak = {};
  if settings.ChopRemove then
    local yields = LoadBonusYields();
    if yields ~= nil then
      local scored, total = LandStartsByScore(starts, yields);
      if #scored > 0 then
        local target = YieldTarget(settings, scored, total);
        for scoredNumber = 1, #scored do
          if scored[scoredNumber].Score < target then
            weak[scored[scoredNumber].Record] = true;
          end
        end
      end
    end
  end

  for landNumber = 1, #land do
    local startRecord = land[landNumber];
    startRecord.ChopLow = low;
    startRecord.ChopHigh = high;
    local protection = BiasProtection(startRecord);
    local count = counts[landNumber];
    local added = 0;
    local removed = 0;

    while count < low and added + removed < settings.ChopMaxChanges do
      local pick = FindChopAddition(state, data, startRecord, reservedStartPlots, ownerStarts, seed);
      if pick == nil then
        break;
      end
      if AddFeature(state, pick.Plot, pick.Feature, pick.Terrain) then
        added = added + 1;
        RecordTerraform(state, startRecord, "chop_add", pick, "-", TypeName(data.FeatureName, pick.Feature), 1, pick.Feature,
          data.TerrainName);
      else
        RecordTerraformFailure(state, startRecord, "chop_add", pick,
          TypeName(data.FeatureName, pick.Feature), TypeName(data.FeatureName, pick.Plot:GetFeatureType()));
      end
      count = ChopCount(startRecord, data.Chop);
    end

    while settings.ChopRemove and weak[startRecord] ~= true and count > high and added + removed < settings.ChopMaxChanges do
      local pick = FindChopRemoval(state, data, startRecord, protection, reservedStartPlots, ownerStarts, seed);
      if pick == nil then
        break;
      end
      if ChangeFeature(state, pick.Plot, -1) then
        removed = removed + 1;
        RecordTerraform(state, startRecord, "chop_remove", pick, TypeName(data.FeatureName, pick.Feature), "-", -1, -1);
      else
        RecordTerraformFailure(state, startRecord, "chop_remove", pick,
          "-", TypeName(data.FeatureName, pick.Plot:GetFeatureType()));
      end
      count = ChopCount(startRecord, data.Chop);
    end

    -- in_band, or why not: the change cap was spent (cap) or no plot was
    -- left (no_plot); above for a start over the band where nothing is
    -- removed (ChopRemove off), weak where its yield score is below target.
    local status = "in_band";
    if count > high and not settings.ChopRemove then
      status = "above";
    elseif count > high and weak[startRecord] == true then
      status = "weak";
    elseif count < low or count > high then
      status = (added + removed >= settings.ChopMaxChanges) and "cap" or "no_plot";
    end
    print(
      "RBS_CHOP_START player=" .. tostring(startRecord.PlayerID)
      .. " start=" .. tostring(startRecord.PlotIndex)
      .. " count_before=" .. tostring(counts[landNumber])
      .. " count_after=" .. tostring(count)
      .. " median=" .. tostring(median)
      .. " low=" .. tostring(low)
      .. " high=" .. tostring(high)
      .. " added=" .. tostring(added)
      .. " removed=" .. tostring(removed)
      .. " status=" .. status
    );
  end

  print(
    "RBS_CHOP_END median=" .. tostring(median)
    .. " starts=" .. tostring(#land)
    .. " changes=" .. tostring(#state.Changes - changesBefore)
  );
end

-- Verbose only, when the terrain balance does not run: each land start's
-- chop count and the median. Prints only.
local function LogChops(starts)
  local data = LoadTerraformData();
  if data.Chop == nil then
    return;
  end
  local counts = {};
  for startNumber = 1, #starts do
    local startRecord = starts[startNumber];
    if not startRecord.Plot:IsWater() then
      local count = ChopCount(startRecord, data.Chop);
      counts[#counts + 1] = count;
      print(
        "RBS_CHOP_START player=" .. tostring(startRecord.PlayerID)
        .. " start=" .. tostring(startRecord.PlotIndex)
        .. " count_before=" .. tostring(count)
        .. " mode=log"
      );
    end
  end
  print(
    "RBS_CHOP_END median=" .. tostring(MedianOf(counts) or -1)
    .. " starts=" .. tostring(#counts)
    .. " changes=0 mode=log"
  );
end

-- The lift's woods, rainforest or oasis: one to YIELD_CHANGE_DISTANCE out,
-- no feature, open (OpenTerraformPlot), a feature the plot can have. Woods,
-- or rainforest beside rainforest, only while the start's chop count stays
-- within its band and not beside an oasis; an oasis (not a chop) while the
-- start has fewer than OasisMax added ones, as Features.xml allows it: no
-- neighbour with a feature, no coast, no river. The largest score gain
-- first, then the seed-derived key, the plot index and the feature index.
local function FindYieldFeature(state, data, yields, startRecord, reservedStartPlots, ownerStarts, seed)
  if data.Chop == nil or startRecord.ChopHigh == nil then
    return nil;
  end
  local chopCount = ChopCount(startRecord, data.Chop);
  local options = {};
  if data.Forest ~= nil then
    options[#options + 1] = data.Forest;
  end
  if data.Jungle ~= nil then
    options[#options + 1] = data.Jungle;
  end
  if data.Oasis ~= nil and (startRecord.OasesAdded or 0) < (state.Settings.OasisMax or 0) then
    options[#options + 1] = data.Oasis;
  end
  local best = nil;
  local nearby = startRecord.Nearby;
  for n = 1, #nearby do
    local entry = nearby[n];
    local distance = entry.Distance;
    local weight = ScoreWeight(distance);
    if distance >= 1 and distance <= YIELD_CHANGE_DISTANCE and weight > 0
      and not TerraformRefused(state, "yield_feature", entry.PlotIndex)
      and entry.Plot:GetFeatureType() < 0
      and OpenTerraformPlot(entry, startRecord, reservedStartPlots, ownerStarts) then
      local plotTerrain = entry.Plot:GetTerrainType();
      for optionNumber = 1, #options do
        local featureIndex = options[optionNumber];
        local allowed, terrainIndex = true, nil;
        if featureIndex == data.Jungle then
          allowed, terrainIndex = JungleTerrainFor(data, entry.Plot, BiasProtection(startRecord));
        end
        -- CIV_SCORE_BONUSES never name grassland or plains, so the terrain
        -- tables alone give the swap's score change.
        local gain = weight * (yields.Feature[featureIndex] or 0);
        if terrainIndex ~= nil then
          gain = gain + weight * ((yields.Terrain[terrainIndex] or 0) - (yields.Terrain[plotTerrain] or 0));
        end
        local isChop = data.Chop[featureIndex] == true;
        local inBand = not isChop or chopCount + 1 <= startRecord.ChopHigh;
        if gain > 0 and inBand and (best == nil or gain >= best.Gain) then
          local key = GetTieBreakKey(seed, startRecord.PlotIndex, YIELD_FEATURE_KEY_OFFSET + featureIndex, entry.PlotIndex);
          local better = best == nil
            or gain > best.Gain
            or key < best.Key
            or (key == best.Key and entry.PlotIndex < best.PlotIndex)
            or (key == best.Key and entry.PlotIndex == best.PlotIndex and featureIndex < best.Feature);
          local placeable;
          if featureIndex == data.Oasis then
            placeable = not NextToFeature(entry.Plot, nil) and not entry.Plot:IsCoastalLand() and not entry.Plot:IsRiver();
          else
            placeable = (data.Oasis == nil or not NextToFeature(entry.Plot, data.Oasis))
              and (featureIndex ~= data.Jungle or NextToOriginalFeature(state, entry.Plot, data.Jungle));
          end
          if better and allowed and placeable
            and TerrainBuilder.CanHaveFeature(entry.Plot, featureIndex) then
            best = {
              Plot = entry.Plot, PlotIndex = entry.PlotIndex, Distance = distance, Feature = featureIndex,
              Gain = gain, Key = key, Terrain = terrainIndex, TerrainFrom = plotTerrain
            };
          end
        end
      end
    end
  end
  return best;
end

-- The last resort: a terrain swap (TERRAIN_SWAPS) one to
-- YIELD_CHANGE_DISTANCE out on an open plot (OpenTerraformPlot), never of a
-- terrain the civilization's bias or ability uses, and on a plot with a
-- feature only when the feature is valid on the new terrain
-- (Feature_ValidTerrains). The largest score gain first, then the
-- seed-derived key, then the plot index.
local function FindTerrainSwap(state, data, yields, startRecord, protection, reservedStartPlots, ownerStarts, seed)
  local best = nil;
  local nearby = startRecord.Nearby;
  local civCredit = CivBonusCredit(startRecord);
  for n = 1, #nearby do
    local entry = nearby[n];
    local distance = entry.Distance;
    local weight = ScoreWeight(distance);
    if distance >= 1 and distance <= YIELD_CHANGE_DISTANCE and weight > 0
      and not TerraformRefused(state, "terrain", entry.PlotIndex) then
      local plot = entry.Plot;
      local oldTerrain = plot:GetTerrainType();
      local newTerrain = data.SwapTo[oldTerrain];
      if newTerrain ~= nil and protection.Terrains[oldTerrain] ~= true then
        local featureIndex = plot:GetFeatureType();
        local featureKept = featureIndex == nil or featureIndex < 0
          or (data.ValidTerrains ~= nil and data.ValidTerrains[featureIndex] ~= nil
            and data.ValidTerrains[featureIndex][newTerrain] == true);
        local gain = weight * ((yields.Terrain[newTerrain] or 0) - (yields.Terrain[oldTerrain] or 0))
          + CivBonusCredit(startRecord, entry.PlotIndex, newTerrain) - civCredit;
        if featureKept and gain > 0 and (best == nil or gain >= best.Gain)
          and OpenTerraformPlot(entry, startRecord, reservedStartPlots, ownerStarts) then
          local key = GetTieBreakKey(seed, startRecord.PlotIndex, TERRAIN_SWAP_KEY_OFFSET + newTerrain, entry.PlotIndex);
          local better = best == nil
            or gain > best.Gain
            or key < best.Key
            or (key == best.Key and entry.PlotIndex < best.PlotIndex);
          if better then
            best = {
              Plot = plot, PlotIndex = entry.PlotIndex, Distance = distance, From = oldTerrain, To = newTerrain,
              Gain = gain, Key = key
            };
          end
        end
      end
    end
  end
  return best;
end

-- Bonus resources one to two tiles out that give food, and that give
-- production (the trim keeps at least one of each where there was one).
local function BonusYieldCounts(startRecord, data)
  local food = 0;
  local production = 0;
  local nearby = startRecord.Nearby;
  for n = 1, #nearby do
    local entry = nearby[n];
    if entry.Distance >= 1 and entry.Distance <= 2 and entry.Plot:GetResourceCount() > 0 then
      local resourceIndex = entry.Plot:GetResourceType();
      if data.Bonus[resourceIndex] == true then
        if (data.Food[resourceIndex] or 0) > 0 then
          food = food + 1;
        end
        if (data.Production[resourceIndex] or 0) > 0 then
          production = production + 1;
        end
      end
    end
  end
  return food, production;
end

-- The trim's bonus resource: TRIM_DISTANCE out (never next to the start),
-- a bonus resource (never a luxury or strategic) that is not one of the
-- civilization's bias resources, not the last food or the last production
-- bonus within two tiles, on a plot farther than TERRAFORM_ISOLATION from
-- every other start. The largest score loss first, then the seed-derived
-- key, then the plot index.
local function FindTrimResource(state, data, yields, startRecord, protection, reservedStartPlots, ownerStarts, seed)
  local food, production = BonusYieldCounts(startRecord, data);
  local best = nil;
  local nearby = startRecord.Nearby;
  for n = 1, #nearby do
    local entry = nearby[n];
    local plot = entry.Plot;
    if entry.Distance == TRIM_DISTANCE and plot:GetResourceCount() > 0
      and not TerraformRefused(state, "trim_resource", entry.PlotIndex) then
      local resourceIndex = plot:GetResourceType();
      local loss = ScoreWeight(entry.Distance) * (yields.Resource[resourceIndex] or 0);
      if data.Bonus[resourceIndex] == true
        and protection.Resources[resourceIndex] ~= true
        and loss > 0
        and not ((data.Food[resourceIndex] or 0) > 0 and food <= 1)
        and not ((data.Production[resourceIndex] or 0) > 0 and production <= 1)
        and reservedStartPlots[entry.PlotIndex] ~= true
        and not plot:IsNaturalWonder()
        and IsCloserThanOthers(entry.PlotIndex, math.max(entry.Distance, TERRAFORM_ISOLATION), startRecord.PlotIndex, ownerStarts) then
        local key = GetTieBreakKey(seed, startRecord.PlotIndex, TRIM_RESOURCE_KEY_OFFSET + resourceIndex, entry.PlotIndex);
        local better = best == nil
          or loss > best.Loss
          or (loss == best.Loss and key < best.Key)
          or (loss == best.Loss and key == best.Key and entry.PlotIndex < best.PlotIndex);
        if better then
          best = {
            Plot = plot, PlotIndex = entry.PlotIndex, Distance = entry.Distance, Resource = resourceIndex,
            Loss = loss, Key = key
          };
        end
      end
    end
  end
  return best;
end

-- The trim's woods or rainforest: TRIM_DISTANCE out, no resource, no
-- natural wonder, not a feature of the civilization's bias, only while the
-- start's chop count stays within its band, farther than
-- TERRAFORM_ISOLATION from every other start. The largest score loss first,
-- then the seed-derived key, then the plot index.
local function FindTrimFeature(state, data, yields, startRecord, protection, reservedStartPlots, ownerStarts, seed)
  if data.Chop == nil or startRecord.ChopLow == nil then
    return nil;
  end
  local chopCount = ChopCount(startRecord, data.Chop);
  local best = nil;
  local nearby = startRecord.Nearby;
  for n = 1, #nearby do
    local entry = nearby[n];
    local plot = entry.Plot;
    local featureIndex = plot:GetFeatureType();
    if entry.Distance == TRIM_DISTANCE
      and featureIndex ~= nil and featureIndex >= 0
      and (featureIndex == data.Forest or featureIndex == data.Jungle)
      and protection.Features[featureIndex] ~= true
      and not TerraformRefused(state, "trim_feature", entry.PlotIndex) then
      local loss = ScoreWeight(entry.Distance) * (yields.Feature[featureIndex] or 0);
      local chopAfter = chopCount - ((data.Chop[featureIndex] == true) and 1 or 0);
      if loss > 0 and chopAfter >= startRecord.ChopLow
        and plot:GetResourceCount() == 0
        and reservedStartPlots[entry.PlotIndex] ~= true
        and not plot:IsNaturalWonder()
        and IsCloserThanOthers(entry.PlotIndex, math.max(entry.Distance, TERRAFORM_ISOLATION), startRecord.PlotIndex, ownerStarts) then
        local key = GetTieBreakKey(seed, startRecord.PlotIndex, TRIM_FEATURE_KEY_OFFSET + featureIndex, entry.PlotIndex);
        local better = best == nil
          or loss > best.Loss
          or (loss == best.Loss and key < best.Key)
          or (loss == best.Loss and key == best.Key and entry.PlotIndex < best.PlotIndex);
        if better then
          best = {
            Plot = plot, PlotIndex = entry.PlotIndex, Distance = entry.Distance, Feature = featureIndex,
            Loss = loss, Key = key
          };
        end
      end
    end
  end
  return best;
end

-- Step 2, the bonus evening where the terrain balance runs: land starts
-- from the lowest score up, scored after the chop step; the target is the
-- median score (Target "median"; any other value: the average rounded up,
-- as the average mode). Each rung of the lift is tried only when the rungs
-- before it have nothing left: a bonus resource (FindBonusPair, kept out of
-- every other start's chops), woods or rainforest (FindYieldFeature, when
-- YieldFeatures), a terrain swap (FindTerrainSwap, when TerrainSwaps).
-- Then, when Trim, a start above target + TrimMargin is trimmed: a bonus
-- resource (FindTrimResource), else woods or rainforest (FindTrimFeature),
-- the largest loss first, until it is no longer above. Bonus placements go
-- to placements as in the average mode; every other change to state.Changes.
local function EvenBonusToMedian(state, starts, reservedStartPlots, ownerStarts, seed, placements)
  local settings = state.Settings;
  local yields = LoadBonusYields();
  if yields == nil then
    print("RBS_BONUS_END target=-1 starts=0 raised=0 added=0 reason=NO_YIELD_TABLES mode=" .. tostring(settings.Target));
    return;
  end
  local data = LoadTerraformData();

  local land, total = LandStartsByScore(starts, yields);
  if #land == 0 then
    print("RBS_BONUS_END target=-1 starts=0 raised=0 added=0 mode=" .. tostring(settings.Target));
    return;
  end
  local target = YieldTarget(settings, land, total);

  local raised = 0;
  for landNumber = 1, #land do
    local startRecord = land[landNumber].Record;
    local score = land[landNumber].Score;
    local protection = BiasProtection(startRecord);
    local added = 0;
    local features = 0;
    local terrains = 0;
    local trimmed = 0;
    local failedPairs = {};
    -- BonusMax, raised by BonusExtra once no feature or swap is left.
    local bonusLimit = settings.BonusMax;
    local extraLimit = settings.BonusMax + (settings.BonusExtra or 0);

    while added + features + terrains < settings.YieldMaxChanges and score < target do
      local pair = nil;
      if added < bonusLimit then
        pair = FindBonusPair(startRecord, yields, reservedStartPlots, ownerStarts, seed, failedPairs);
      end
      if pair ~= nil then
        if PlaceBonusPair(startRecord, pair, failedPairs, placements) then
          added = added + 1;
        end
      else
        local pick = nil;
        if settings.YieldFeatures then
          pick = FindYieldFeature(state, data, yields, startRecord, reservedStartPlots, ownerStarts, seed);
        end
        if pick ~= nil then
          if AddFeature(state, pick.Plot, pick.Feature, pick.Terrain) then
            features = features + 1;
            if pick.Feature == data.Oasis then
              startRecord.OasesAdded = (startRecord.OasesAdded or 0) + 1;
            end
            RecordTerraform(state, startRecord, "yield_feature", pick, "-",
              TypeName(data.FeatureName, pick.Feature), pick.Gain, pick.Feature, data.TerrainName);
          else
            RecordTerraformFailure(state, startRecord, "yield_feature", pick,
              TypeName(data.FeatureName, pick.Feature), TypeName(data.FeatureName, pick.Plot:GetFeatureType()));
          end
        else
          local swap = nil;
          if settings.TerrainSwaps then
            swap = FindTerrainSwap(state, data, yields, startRecord, protection, reservedStartPlots, ownerStarts, seed);
          end
          if swap == nil then
            if bonusLimit >= extraLimit or added < bonusLimit then
              break;
            end
            -- Nothing but bonuses can lift it: allow BonusExtra more.
            bonusLimit = extraLimit;
          elseif ChangeTerrain(state, swap.Plot, swap.To) then
            terrains = terrains + 1;
            RecordTerraform(state, startRecord, "terrain", swap, TypeName(data.TerrainName, swap.From),
              TypeName(data.TerrainName, swap.To), swap.Gain, swap.To);
          else
            RecordTerraformFailure(state, startRecord, "terrain", swap,
              TypeName(data.TerrainName, swap.To), TypeName(data.TerrainName, swap.Plot:GetTerrainType()));
          end
        end
      end
      -- Read back from the map, so a refused change counts as it stands.
      score = StartScore(startRecord, yields);
    end

    while settings.Trim and trimmed < settings.TrimMax and score > target + settings.TrimMargin do
      local cut = FindTrimResource(state, data, yields, startRecord, protection, reservedStartPlots, ownerStarts, seed);
      if cut ~= nil then
        ResourceBuilder.SetResourceType(cut.Plot, -1);
        local leftResourceIndex = cut.Plot:GetResourceType();
        if leftResourceIndex ~= -1 then
          RecordTerraformFailure(state, startRecord, "trim_resource", cut, "-", TypeName(data.ResourceName, leftResourceIndex));
        else
          trimmed = trimmed + 1;
          RecordTerraform(state, startRecord, "trim_resource", cut, TypeName(data.ResourceName, cut.Resource), "-", -cut.Loss, -1);
        end
      else
        local feature = FindTrimFeature(state, data, yields, startRecord, protection, reservedStartPlots, ownerStarts, seed);
        if feature == nil then
          break;
        end
        if ChangeFeature(state, feature.Plot, -1) then
          trimmed = trimmed + 1;
          RecordTerraform(state, startRecord, "trim_feature", feature, TypeName(data.FeatureName, feature.Feature), "-", -feature.Loss, -1);
        else
          RecordTerraformFailure(state, startRecord, "trim_feature", feature, "-", TypeName(data.FeatureName, feature.Plot:GetFeatureType()));
        end
      end
      score = StartScore(startRecord, yields);
    end

    if added + features + terrains > 0 then
      raised = raised + 1;
    end
    print(
      "RBS_BONUS_START player=" .. tostring(startRecord.PlayerID)
      .. " start=" .. tostring(startRecord.PlotIndex)
      .. " score_before=" .. tostring(land[landNumber].Score)
      .. " score_after=" .. tostring(score)
      .. " target=" .. tostring(target)
      .. " added=" .. tostring(added)
      .. " mode=" .. tostring(settings.Target)
      .. " features=" .. tostring(features)
      .. " terrain=" .. tostring(terrains)
      .. " trimmed=" .. tostring(trimmed)
      .. " extra=" .. tostring(math.max(0, added - settings.BonusMax))
    );
  end

  print(
    "RBS_BONUS_END target=" .. tostring(target)
    .. " starts=" .. tostring(#land)
    .. " raised=" .. tostring(raised)
    .. " added=" .. tostring(#placements)
    .. " mode=" .. tostring(settings.Target)
  );
end

-- Verbose only: the luxuries within LUXURY_LOG_NEAR and MAX_DISTANCE of
-- each land start on the final map, and the spread over all land starts.
local LUXURY_LOG_NEAR = 3;

local function LogLuxuries(starts)
  local isLuxury = {};
  for row in GameInfo.Resources() do
    if row.ResourceClassType == "RESOURCECLASS_LUXURY" then
      isLuxury[row.Index] = row.ResourceType;
    end
  end

  local fewest = nil;
  local most = nil;
  local total = 0;
  local counted = 0;
  for startNumber = 1, #starts do
    local startRecord = starts[startNumber];
    if not startRecord.Plot:IsWater() then
      local near = 0;
      local within = 0;
      local seenTypes = {};
      local typeCount = 0;
      local fields = {};
      local nearby = startRecord.Nearby;
      for n = 1, #nearby do
        local entry = nearby[n];
        local plot = entry.Plot;
        if plot:GetResourceCount() > 0 then
          local typeName = isLuxury[plot:GetResourceType()];
          if typeName ~= nil then
            within = within + 1;
            if entry.Distance <= LUXURY_LOG_NEAR then
              near = near + 1;
            end
            if seenTypes[typeName] ~= true then
              seenTypes[typeName] = true;
              typeCount = typeCount + 1;
            end
            fields[#fields + 1] = typeName .. "@" .. tostring(entry.Distance);
          end
        end
      end
      print(
        "RBS_LUXURY player=" .. tostring(startRecord.PlayerID)
        .. " start=" .. tostring(startRecord.PlotIndex)
        .. " within" .. tostring(LUXURY_LOG_NEAR) .. "=" .. tostring(near)
        .. " within" .. tostring(MAX_DISTANCE) .. "=" .. tostring(within)
        .. " types=" .. tostring(typeCount)
        .. " list=" .. (#fields > 0 and table.concat(fields, ",") or "-")
      );
      if fewest == nil or near < fewest then
        fewest = near;
      end
      if most == nil or near > most then
        most = near;
      end
      total = total + near;
      counted = counted + 1;
    end
  end
  print(
    "RBS_LUXURY_END starts=" .. tostring(counted)
    .. " within" .. tostring(LUXURY_LOG_NEAR) .. "_min=" .. tostring(fewest or 0)
    .. " within" .. tostring(LUXURY_LOG_NEAR) .. "_max=" .. tostring(most or 0)
    .. " within" .. tostring(LUXURY_LOG_NEAR) .. "_total=" .. tostring(total)
  );
end

local function PrintFingerprint(starts, skippedOceanStarts, unsatisfiedCount, ownerStarts, luxuryChanges, bonusPlacements, terraformChanges)
  local checksum = 17;

  for startNumber = 1, #starts do
    local startRecord = starts[startNumber];
    local fields = {};
    checksum = AddChecksum(checksum, startRecord.PlayerID + 1);
    checksum = AddChecksum(checksum, startRecord.PlotIndex + 1);

    if startRecord.Plot:IsWater() then
      fields[1] = "OCEAN_START";
      checksum = AddChecksum(checksum, 97);
    else
      for resourceNumber = 1, #STRATEGIC_RESOURCES do
        local resourceDefinition = STRATEGIC_RESOURCES[resourceNumber];
        local resourceRow = GameInfo.Resources[resourceDefinition.Type];
        local resourcePlot = nil;
        local resourceDistance = MAX_DISTANCE + 1;

        if resourceRow ~= nil then
          resourcePlot, resourceDistance = FindExistingResource(startRecord.Nearby, resourceRow.Index);
          if resourcePlot == nil then
            resourcePlot, resourceDistance = FindFarResource(startRecord, resourceRow.Index, ownerStarts);
          end
        end

        local resourcePlotIndex = -1;
        if resourcePlot ~= nil then
          resourcePlotIndex = resourcePlot:GetIndex();
          fields[#fields + 1] = resourceDefinition.Type
            .. ":" .. tostring(resourcePlotIndex)
            .. "@" .. tostring(resourceDistance);
        else
          fields[#fields + 1] = resourceDefinition.Type .. ":MISSING";
          resourceDistance = -1;
        end

        checksum = AddChecksum(checksum, resourceNumber);
        checksum = AddChecksum(checksum, resourcePlotIndex + 1);
        checksum = AddChecksum(checksum, resourceDistance + 1);
      end
    end

    print(
      "RBS_START_FINGERPRINT player=" .. tostring(startRecord.PlayerID)
      .. " start=" .. tostring(startRecord.PlotIndex)
      .. " data=" .. table.concat(fields, ",")
    );
  end

  checksum = AddChecksum(checksum, skippedOceanStarts);
  checksum = AddChecksum(checksum, unsatisfiedCount);
  checksum = AddChecksum(checksum, RoseBetterStarts.BiasChecksum or 0);
  checksum = AddChecksum(checksum, RoseBetterStarts.MinorChecksum or 0);
  checksum = AddChecksum(checksum, RoseBetterStarts.RegionsChecksum or 0);
  local regionModeCodes = { engine = 0, equal = 1, fallback = 2, refused = 3 };
  checksum = AddChecksum(checksum, regionModeCodes[RoseBetterStarts.RegionsMode or "engine"] or 4);
  if RoseBetterStarts.LargerPangaea == true then
    checksum = AddChecksum(checksum, 1);
  end
  local legendaryField = "";
  if RoseBetterStarts.LegendaryChecksum ~= nil then
    checksum = AddChecksum(checksum, RoseBetterStarts.LegendaryChecksum);
    legendaryField = " legendary=" .. tostring(RoseBetterStarts.LegendaryAdded or 0);
  end
  -- Change order, which the luxury pass fixes.
  local luxuryField = "";
  if luxuryChanges ~= nil then
    local addedCount = 0;
    local removedCount = 0;
    for changeNumber = 1, #luxuryChanges do
      local change = luxuryChanges[changeNumber];
      checksum = AddChecksum(checksum, change.PlayerID + 1);
      checksum = AddChecksum(checksum, change.PlotIndex + 1);
      checksum = AddChecksum(checksum, change.ResourceIndex + 1);
      checksum = AddChecksum(checksum, change.Action);
      if change.Action == 1 then
        addedCount = addedCount + 1;
      else
        removedCount = removedCount + 1;
      end
    end
    luxuryField = " lux=" .. tostring(addedCount) .. "/" .. tostring(removedCount);
  end
  -- Placement order, which the bonus pass fixes.
  local bonusField = "";
  if bonusPlacements ~= nil then
    for placementNumber = 1, #bonusPlacements do
      local placement = bonusPlacements[placementNumber];
      checksum = AddChecksum(checksum, placement.PlayerID + 1);
      checksum = AddChecksum(checksum, placement.PlotIndex + 1);
      checksum = AddChecksum(checksum, placement.ResourceIndex + 1);
    end
    bonusField = " bonus=" .. tostring(#bonusPlacements);
  end
  -- Change order, which the terrain balance fixes.
  local terraformField = "";
  if terraformChanges ~= nil then
    for changeNumber = 1, #terraformChanges do
      local change = terraformChanges[changeNumber];
      checksum = AddChecksum(checksum, change.Kind);
      checksum = AddChecksum(checksum, change.PlotIndex + 1);
      checksum = AddChecksum(checksum, change.NewIndex + 1);
    end
    terraformField = " terraform=" .. tostring(#terraformChanges);
  end

  print(
    "RBS_FINGERPRINT version=" .. tostring(VERSION)
    .. " map=" .. tostring(RoseBetterStarts.BaseMapFile or GetConfigurationValue(MapConfiguration, "MAP_SCRIPT"))
    .. " map_seed=" .. GetConfigurationValue(MapConfiguration, "RANDOM_SEED")
    .. " game_seed=" .. GetConfigurationValue(GameConfiguration, "GAME_SYNC_RANDOM_SEED")
    .. " majors=" .. tostring(#starts)
    .. " skipped_ocean=" .. tostring(skippedOceanStarts)
    .. " unsatisfied=" .. tostring(unsatisfiedCount)
    .. " spectators=" .. tostring(RoseBetterStarts.SpectatorCount or 0)
    .. " spectator_filter=" .. tostring(RoseBetterStarts.SpectatorFilter or "none")
    .. " bias_version=" .. tostring(RoseBetterStarts.StartBiasVersion or 0)
    .. " bias_enabled=" .. tostring(RoseBetterStarts.StartBiasEnabled == true)
    .. " bias=" .. tostring(RoseBetterStarts.BiasChecksum or 0)
    .. " minor=" .. tostring(RoseBetterStarts.MinorChecksum or 0)
    .. " regions_mode=" .. tostring(RoseBetterStarts.RegionsMode or "engine")
    .. " regions=" .. tostring(RoseBetterStarts.RegionsChecksum or 0)
    .. " larger=" .. tostring(RoseBetterStarts.LargerPangaea == true and 1 or 0)
    .. luxuryField
    .. bonusField
    .. legendaryField
    .. terraformField
    .. " checksum=" .. tostring(checksum)
  );
end

function RoseBetterStarts.NormalizeMajorStrategics()
  local starts, reservedStartPlots, ownerStarts = CollectMajorStarts();
  local seed = GetMapSeed();
  local skippedOceanStarts = 0;
  local unsatisfiedCount = 0;

  print(
    "RBS_BEGIN version=" .. tostring(VERSION)
    .. " map=" .. tostring(RoseBetterStarts.BaseMapFile or GetConfigurationValue(MapConfiguration, "MAP_SCRIPT"))
    .. " radius=" .. tostring(MAX_DISTANCE)
    .. " fallback_radius=" .. tostring(FALLBACK_DISTANCE)
    .. " majors=" .. tostring(#starts)
  );

  for startNumber = 1, #starts do
    local startRecord = starts[startNumber];

    -- A start at least five tiles from every non-wrapping edge must report 91 plots.
    print(
      "RBS_AREA player=" .. tostring(startRecord.PlayerID)
      .. " start=" .. tostring(startRecord.PlotIndex)
      .. " plots=" .. tostring(#startRecord.Nearby)
    );

    if startRecord.Plot:IsWater() then
      skippedOceanStarts = skippedOceanStarts + 1;
      print(
        "RBS_SKIP player=" .. tostring(startRecord.PlayerID)
        .. " start=" .. tostring(startRecord.PlotIndex)
        .. " reason=OCEAN_START"
      );
    else
      for resourceNumber = 1, #STRATEGIC_RESOURCES do
        local resourceDefinition = STRATEGIC_RESOURCES[resourceNumber];
        local resourceRow = GameInfo.Resources[resourceDefinition.Type];

        if resourceRow == nil then
          unsatisfiedCount = unsatisfiedCount + 1;
          print(
            "RBS_UNSATISFIED player=" .. tostring(startRecord.PlayerID)
            .. " start=" .. tostring(startRecord.PlotIndex)
            .. " resource=" .. resourceDefinition.Type
            .. " reason=RESOURCE_NOT_FOUND"
          );
        elseif not EnsureResource(
          startRecord,
          resourceDefinition,
          resourceRow.Index,
          resourceRow.Hash,
          reservedStartPlots,
          seed,
          ownerStarts
        ) then
          unsatisfiedCount = unsatisfiedCount + 1;
        end
      end
    end
  end

  -- The luxury balance, then the bonus evening, over the same starts once
  -- every top-up is in place. An error inside either is logged and map
  -- generation goes on with the changes made so far, which the fingerprint
  -- still carries.
  local luxuryChanges = nil;
  if LUXURY_BALANCE then
    luxuryChanges = {};
    local okLuxury, luxuryError = pcall(BalanceLuxuries, starts, reservedStartPlots, ownerStarts, seed, luxuryChanges);
    if not okLuxury then
      print("RBS_LUX_ERROR changes=" .. tostring(#luxuryChanges) .. " error=" .. tostring(luxuryError));
    end
  end

  -- The terrain balance's clearing and chop steps, where this Start
  -- Position setting's entry is enabled; its yield step replaces the bonus
  -- evening's average below.
  local terraform = nil;
  local settings = nil;
  if RoseBetterStarts.StartConfig ~= nil then
    settings = TERRAIN_BALANCE_SETTINGS[RoseBetterStarts.StartConfig];
  end
  if TERRAIN_BALANCE and settings ~= nil and settings.Enabled == true then
    terraform = { Changes = {}, OriginalFeature = {}, Failed = {}, Settings = settings };
    local okDesert, desertError = pcall(ClearDesert, terraform, starts, reservedStartPlots, ownerStarts, seed);
    if not okDesert then
      print("RBS_DESERT_ERROR changes=" .. tostring(#terraform.Changes) .. " error=" .. tostring(desertError));
    end
    local okMountain, mountainError = pcall(FlattenMountains, terraform, starts, reservedStartPlots, ownerStarts);
    if not okMountain then
      print("RBS_MOUNTAIN_ERROR changes=" .. tostring(#terraform.Changes) .. " error=" .. tostring(mountainError));
    end
    local okChop, chopError = pcall(BalanceChops, terraform, starts, reservedStartPlots, ownerStarts, seed);
    if not okChop then
      print("RBS_CHOP_ERROR changes=" .. tostring(#terraform.Changes) .. " error=" .. tostring(chopError));
    end
  elseif RBS_VERBOSE_LOGS then
    local okChopLog, chopLogError = pcall(LogChops, starts);
    if not okChopLog then
      print("RBS_CHOP_ERROR changes=0 error=" .. tostring(chopLogError));
    end
  end

  local bonusPlacements = nil;
  if BONUS_EVENING then
    bonusPlacements = {};
    local okBonus, bonusError;
    if terraform ~= nil then
      okBonus, bonusError = pcall(EvenBonusToMedian, terraform, starts, reservedStartPlots, ownerStarts, seed, bonusPlacements);
    else
      okBonus, bonusError = pcall(EvenBonusResources, starts, reservedStartPlots, ownerStarts, seed, bonusPlacements);
    end
    if not okBonus then
      print("RBS_BONUS_ERROR added=" .. tostring(#bonusPlacements) .. " error=" .. tostring(bonusError));
    end
  end

  if RBS_VERBOSE_LOGS then
    local okLog, logError = pcall(LogLuxuries, starts);
    if not okLog then
      print("RBS_LUXURY_ERROR error=" .. tostring(logError));
    end
  end

  PrintFingerprint(starts, skippedOceanStarts, unsatisfiedCount, ownerStarts, luxuryChanges, bonusPlacements,
    terraform ~= nil and terraform.Changes or nil);
end

function RoseBetterStarts.Install(baseMapFile)
  if RoseBetterStarts.Installed then
    return;
  end

  if AssignStartingPlots == nil or AssignStartingPlots.Create == nil then
    error("Rose Better Starts could not find AssignStartingPlots.Create");
  end

  RoseBetterStarts.Installed = true;
  RoseBetterStarts.BaseMapFile = baseMapFile;

  if RoseBetterStarts.InstallStartBias ~= nil then
    RoseBetterStarts.InstallStartBias();
  end

  local baseCreate = AssignStartingPlots.Create;
  AssignStartingPlots.Create = function(args)
    local spectators = AliveSpectators();
    local restore = function() end;
    RoseBetterStarts.SpectatorFilter = "none";
    -- Set again by this generation's placement, if it runs.
    RoseBetterStarts.BiasChecksum = nil;
    RoseBetterStarts.MinorChecksum = nil;
    RoseBetterStarts.LegendaryChecksum = nil;
    RoseBetterStarts.LegendaryAdded = nil;
    RoseBetterStarts.LegendaryLuxuryAllowance = nil;
    -- The Start Position setting, read as the stock script reads it
    -- (args.START_CONFIG, Standard when absent); its entry in
    -- TERRAIN_BALANCE_SETTINGS decides whether the terrain balance runs.
    RoseBetterStarts.StartConfig = 2;
    if args ~= nil and args.START_CONFIG ~= nil then
      RoseBetterStarts.StartConfig = args.START_CONFIG;
    end
    if #spectators > 0 then
      local okInstall, restoreOrError, before, after = pcall(InstallSpectatorFilter, spectators);
      local applied = false;
      if okInstall then
        restore = restoreOrError;
        applied = (after == before - #spectators);
      else
        before = -1;
        after = -1;
      end
      if not applied then
        -- Leave the stock script the unfiltered list, as without the mod.
        restore();
        restore = function() end;
        RoseBetterStarts.SpectatorFilter = "no";
      else
        RoseBetterStarts.SpectatorFilter = "yes";
      end
      print("RBS_SPECTATOR_FILTER spectators=" .. tostring(#spectators)
        .. " applied=" .. tostring(applied and "yes" or "no")
        .. " majors=" .. tostring(before) .. "->" .. tostring(after));
    end
    -- After the spectator filter, so the regions are counted for the real
    -- civilizations only.
    local restoreRegions = function() end;
    if RoseBetterStarts.InstallEqualRegions ~= nil then
      local okRegions, restoreOrError = pcall(RoseBetterStarts.InstallEqualRegions, RoseBetterStarts.BaseMapFile, args);
      if okRegions then
        restoreRegions = restoreOrError;
      else
        RoseBetterStarts.RegionsMode = "refused";
        print("RBS_REGIONS mode=refused applied=no reason=install_error");
      end
    end
    local ok, startDatabase = pcall(baseCreate, args);
    restoreRegions();
    restore();
    if not ok then
      error(startDatabase, 0);
    end
    AssignSpectatorStarts(spectators);
    RoseBetterStarts.NormalizeMajorStrategics();
    return startDatabase;
  end;
end
