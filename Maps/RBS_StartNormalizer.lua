-- ===========================================================================
-- Rose Better Starts
-- Deterministic, map-generation-only strategic resource normalization, then
-- a luxury floor and cap around each land start, then bonus resources that
-- raise weak land starts toward the average start.
-- ===========================================================================

RoseBetterStarts = RoseBetterStarts or {};

-- Start-bias enforcement for major civilizations (installed by Install below).
include "RBS_StartBias";
-- Equal-area regions on the maps that use them (installed per Create).
include "RBS_EqualRegions";

local VERSION = 9;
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
-- first, farthest first. A second copy of a type gives no extra amenity,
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
-- ring only). Faith is not scored.
local CIV_SCORE_BONUSES = {
  CIVILIZATION_RUSSIA = { MaxDistance = 2, Terrains = { TERRAIN_TUNDRA = 1, TERRAIN_TUNDRA_HILLS = 1 } },
  CIVILIZATION_CANADA = { MaxDistance = 2, Terrains = { TERRAIN_TUNDRA = 1, TERRAIN_TUNDRA_HILLS = 1 } },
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
  return { MaxDistance = bonus.MaxDistance, ByIndex = byIndex };
end

local function StartScore(startRecord, yields)
  if startRecord.CivScoreBonus == nil then
    startRecord.CivScoreBonus = CivScoreBonus(startRecord) or false;
  end
  local civBonus = startRecord.CivScoreBonus;
  local nearby = startRecord.Nearby;
  local total = 0;
  for n = 1, #nearby do
    local entry = nearby[n];
    if entry.Distance <= BONUS_SCORE_RADIUS then
      local value = PlotScoredYield(entry.Plot, yields);
      if civBonus and entry.Distance <= civBonus.MaxDistance and not entry.Plot:IsImpassable() then
        value = value + (civBonus.ByIndex[entry.Plot:GetTerrainType()] or 0);
      end
      total = total + ScoreWeight(entry.Distance) * value;
    end
  end
  return total;
end

-- The legal (plot, bonus) pair with the largest score gain; ties go to the
-- seed-derived key, then the plot index, then the resource index. A pair
-- whose placement failed before is skipped. The plot must be closer to this
-- start than to any other and, for a first-ring plot, also farther than
-- BONUS_SCORE_RADIUS from every other start, so no bonus enters another
-- start's score.
local function FindBonusPair(startRecord, yields, reservedStartPlots, ownerStarts, seed, failedPairs)
  local best = nil;
  local nearby = startRecord.Nearby;
  local bonuses = yields.Bonuses;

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
        and IsCloserThanOthers(plotIndex, math.max(distance, BONUS_SCORE_RADIUS), startRecord.PlotIndex, ownerStarts) then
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
      else
        added = added + 1;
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
    while #state.Tiles > LUXURY_MAX_TILES do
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

local function PrintFingerprint(starts, skippedOceanStarts, unsatisfiedCount, ownerStarts, luxuryChanges, bonusPlacements)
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

  local bonusPlacements = nil;
  if BONUS_EVENING then
    bonusPlacements = {};
    local okBonus, bonusError = pcall(EvenBonusResources, starts, reservedStartPlots, ownerStarts, seed, bonusPlacements);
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

  PrintFingerprint(starts, skippedOceanStarts, unsatisfiedCount, ownerStarts, luxuryChanges, bonusPlacements);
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
