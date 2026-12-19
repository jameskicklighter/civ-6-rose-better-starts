-- ===========================================================================
-- Rose Better Starts
-- The luxury balance: types and tiles next to each land start and in its
-- reach.
-- ===========================================================================

RoseBetterStarts = RoseBetterStarts or {};
RoseBetterStarts.Shared = RoseBetterStarts.Shared or {};
local Shared = RoseBetterStarts.Shared;

-- From the parts loaded before this one.
local MAX_DISTANCE = Shared.MAX_DISTANCE;
local GetTieBreakKey = Shared.GetTieBreakKey;
local CollectNearbyPlots = Shared.CollectNearbyPlots;
local IsCloserThanOthers = Shared.IsCloserThanOthers;
local LoadBonusYields = Shared.LoadBonusYields;
local MedianOf = Shared.MedianOf;
local LandStartsByScore = Shared.LandStartsByScore;

-- Luxury balance, after the strategic top-up and before the bonus evening
-- (whose score then sees the final luxuries). Each land start gets at least
-- LUXURY_MIN_TYPES distinct luxury types within LUXURY_RADIUS: a missing type
-- is added at distance LUXURY_MIN_DISTANCE to LUXURY_RADIUS. The generator
-- gives each continent land luxuries of its own and spreads the sea ones over
-- the whole map, so a tile gets a type of its own continent, or a sea type on
-- water: first one of the start's surroundings (LUXURY_LOCAL_DISTANCE), then
-- any of the continent, then a sea type, and only as a last resort a type
-- from elsewhere on the map, never one the map lacks. Then no more than
-- LUXURY_MAX_TILES luxury tiles may lie within LUXURY_RADIUS; extra copies go
-- first, farthest first (on a Legendary start the cap is raised by the
-- luxuries the Legendary step placed at that start, so it does not take them
-- back). The reach of a start is the land within LUXURY_REACH closer to it
-- than to any other civilization, without the land a city-state holds (within
-- LUXURY_RADIUS of it and no closer to the start), where its first cities go.
-- The cap never
-- takes a start's luxury tiles in reach below the median of the land starts,
-- and a start with fewer than LUXURY_REACH_MIN_TYPES types in reach gets the
-- missing ones there, beyond LUXURY_RADIUS, of the tile's own continent or
-- the sea only. LUXURY_REACH nil turns both off. A second copy of a type gives no extra amenity,
-- hence the count by type. Only resources change. Off, nothing changes and
-- neither the log nor the fingerprint has luxury balance fields.
local LUXURY_BALANCE = true;
local LUXURY_RADIUS = 3;
local LUXURY_MIN_DISTANCE = 2;
local LUXURY_LOCAL_DISTANCE = 6;
local LUXURY_MIN_TYPES = 2;
local LUXURY_MAX_TILES = 3;
local LUXURY_REACH = 10;
local LUXURY_REACH_MIN_TYPES = 4;
-- Tie-break key offsets no other pass uses.
local LUXURY_ADD_KEY_OFFSET = 3000;
local LUXURY_REMOVE_KEY_OFFSET = 4000;
local LUXURY_REACH_KEY_OFFSET = 12000;

local LUXURY_TIER_NAMES = { "local", "continent", "sea", "map" };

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

-- The types the floors may add: those on the map that copies (a set by
-- resource index) does not hold, in index order.
local function LuxuryCandidateTypes(copies, luxuries, types)
  local candidates = {};
  for luxuryNumber = 1, #luxuries do
    local luxury = luxuries[luxuryNumber];
    if copies[luxury.Index] == nil and types.OnMap[luxury.Index] == true then
      candidates[#candidates + 1] = luxury;
    end
  end
  return candidates;
end

-- How well a type fits a plot: 1 a type native to the plot that lies in
-- localTypes, 2 any type of the plot's continent, 3 a sea type on water,
-- 4 a type from elsewhere on the map.
local function LuxuryTier(plot, resourceIndex, localTypes, types)
  local native = nil;
  local tier = 2;
  if plot:IsWater() then
    native = types.Sea;
    tier = 3;
  else
    native = types.OnContinent[plot:GetContinentType()];
  end
  if native == nil or native[resourceIndex] ~= true then
    return 4;
  end
  if localTypes[resourceIndex] == true then
    return 1;
  end
  return tier;
end

-- Whether a plot can be given a luxury at all. It lies farther than
-- LUXURY_RADIUS from every other start, so it can never enter another
-- start's count.
local function OpenForLuxury(entry, startRecord, reservedStartPlots, ownerStarts)
  local plot = entry.Plot;
  return reservedStartPlots[entry.PlotIndex] ~= true
    and not plot:IsImpassable()
    and not plot:IsNaturalWonder()
    and plot:GetResourceCount() == 0
    and IsCloserThanOthers(entry.PlotIndex, LUXURY_RADIUS, startRecord.PlotIndex, ownerStarts);
end

-- The pair to add among plots, minimum to maximum out: lowest tier (none
-- above lastTier), with nearestFirst then the nearest, then the seed-derived
-- key, then plot index, then resource index.
local function FindLuxuryPair(startRecord, plots, candidates, localTypes, types, options, reservedStartPlots, ownerStarts, seed, failedPairs)
  local best = nil;
  for n = 1, #plots do
    local entry = plots[n];
    local plotIndex = entry.PlotIndex;
    if entry.Distance >= options.Minimum and entry.Distance <= options.Maximum
      and OpenForLuxury(entry, startRecord, reservedStartPlots, ownerStarts) then
      local distance = options.NearestFirst and entry.Distance or 0;
      for candidateNumber = 1, #candidates do
        local luxury = candidates[candidateNumber];
        local tier = LuxuryTier(entry.Plot, luxury.Index, localTypes, types);
        if tier <= options.LastTier
          and (best == nil or tier < best.Tier or (tier == best.Tier and distance <= best.Distance)) then
          local key = GetTieBreakKey(seed, startRecord.PlotIndex, options.KeyOffset + luxury.Index, plotIndex);
          local better = best == nil
            or tier < best.Tier
            or distance < best.Distance
            or key < best.Key
            or (key == best.Key and plotIndex < best.PlotIndex)
            or (key == best.Key and plotIndex == best.PlotIndex and luxury.Index < best.Luxury.Index);
          if better
            and failedPairs[tostring(plotIndex) .. ":" .. tostring(luxury.Index)] ~= true
            and ResourceBuilder.CanHaveResource(entry.Plot, luxury.Hash) then
            best = {
              Plot = entry.Plot,
              PlotIndex = plotIndex,
              Luxury = luxury,
              Tier = tier,
              Distance = distance,
              Key = key
            };
          end
        end
      end
    end
  end
  return best;
end

local LUXURY_FLOOR_OPTIONS = {
  Minimum = LUXURY_MIN_DISTANCE, Maximum = LUXURY_RADIUS, LastTier = 4, KeyOffset = LUXURY_ADD_KEY_OFFSET
};
local LUXURY_REACH_OPTIONS = {
  Minimum = LUXURY_RADIUS + 1, Maximum = LUXURY_REACH, LastTier = 3, KeyOffset = LUXURY_REACH_KEY_OFFSET, NearestFirst = true
};

-- The plots in a start's reach: within LUXURY_REACH and closer to it than to
-- every other land start of a civilization, less the plots within
-- LUXURY_RADIUS of a city-state that are no closer to the start.
local function LuxuryReachPlots(startRecord, land, ownerStarts)
  local reach = {};
  local around = CollectNearbyPlots(startRecord.Plot, 0, LUXURY_REACH);
  for n = 1, #around do
    local entry = around[n];
    local own = true;
    for landNumber = 1, #land do
      local other = land[landNumber].Record.PlotIndex;
      if other ~= startRecord.PlotIndex and Map.GetPlotDistance(entry.PlotIndex, other) <= entry.Distance then
        own = false;
        break;
      end
    end
    for ownerNumber = 1, #ownerStarts do
      local other = ownerStarts[ownerNumber];
      if not own then
        break;
      end
      if ownerStarts.Minor[other] == true then
        local distance = Map.GetPlotDistance(entry.PlotIndex, other);
        own = distance > LUXURY_RADIUS or distance > entry.Distance;
      end
    end
    if own then
      reach[#reach + 1] = entry;
    end
  end
  return reach;
end

-- The luxury tiles on plots, with the copies per type and the type count.
local function LuxuryReachState(plots, luxuryByIndex)
  local state = { Tiles = 0, Types = 0, Copies = {} };
  for n = 1, #plots do
    local plot = plots[n].Plot;
    if plot:GetResourceCount() > 0 then
      local resourceIndex = plot:GetResourceType();
      if luxuryByIndex[resourceIndex] ~= nil then
        state.Tiles = state.Tiles + 1;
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

-- Places a pair and reads it back. Returns whether the luxury stands; a
-- refused one is logged and kept in failedPairs.
local function PlaceLuxuryPair(startRecord, pair, failedPairs, changes)
  ResourceBuilder.SetResourceType(pair.Plot, pair.Luxury.Hash, 1);
  local placedResourceIndex = pair.Plot:GetResourceType();
  if placedResourceIndex ~= pair.Luxury.Index then
    failedPairs[tostring(pair.PlotIndex) .. ":" .. tostring(pair.Luxury.Index)] = true;
    print(
      "RBS_LUX_FAILED player=" .. tostring(startRecord.PlayerID)
      .. " start=" .. tostring(startRecord.PlotIndex)
      .. " action=add"
      .. " resource=" .. pair.Luxury.Type
      .. " plot=" .. tostring(pair.PlotIndex)
      .. " expected_index=" .. tostring(pair.Luxury.Index)
      .. " actual_index=" .. tostring(placedResourceIndex)
    );
    return false;
  end
  changes[#changes + 1] = {
    PlayerID = startRecord.PlayerID, PlotIndex = pair.PlotIndex, ResourceIndex = pair.Luxury.Index, Action = 1
  };
  return true;
end

local function LuxuryPairField(pair)
  return pair.Luxury.Type .. "@" .. tostring(pair.PlotIndex) .. ":" .. LUXURY_TIER_NAMES[pair.Tier];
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
-- each continent, at sea and on the map, and the luxuries in each start's
-- reach, are read once, before any change, so one start's changes never
-- alter another start's tiers or the median. An added tile has no other
-- start within LUXURY_RADIUS and a removed one neither, and the reaches do
-- not overlap, so no start's changes reach another start's counts. Every change is appended to changes as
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

  local types = { OnMap = {}, OnContinent = {}, Sea = {} };
  for plotIndex = 0, Map.GetPlotCount() - 1 do
    local plot = Map.GetPlotByIndex(plotIndex);
    if plot ~= nil and plot:GetResourceCount() > 0 then
      local resourceIndex = plot:GetResourceType();
      if luxuryByIndex[resourceIndex] ~= nil then
        types.OnMap[resourceIndex] = true;
        local continent = plot:GetContinentType();
        if plot:IsWater() then
          types.Sea[resourceIndex] = true;
        elseif continent ~= nil and continent >= 0 then
          if types.OnContinent[continent] == nil then
            types.OnContinent[continent] = {};
          end
          types.OnContinent[continent][resourceIndex] = true;
        end
      end
    end
  end

  local land = LandStartsByScore(starts, LoadBonusYields());
  for landNumber = 1, #land do
    land[landNumber].LocalTypes = LocalLuxuryTypes(land[landNumber].Record, luxuryByIndex);
  end
  local typicalReach = nil;
  if LUXURY_REACH ~= nil and #land > 0 then
    local reachTiles = {};
    for landNumber = 1, #land do
      land[landNumber].Reach = LuxuryReachPlots(land[landNumber].Record, land, ownerStarts);
      land[landNumber].ReachBefore = LuxuryReachState(land[landNumber].Reach, luxuryByIndex);
      reachTiles[landNumber] = land[landNumber].ReachBefore.Tiles;
    end
    typicalReach = MedianOf(reachTiles);
  end
  local addedTotal = 0;
  local removedTotal = 0;
  local fewestTypes = nil;
  local mostTypes = nil;

  for landNumber = 1, #land do
    local startRecord = land[landNumber].Record;
    local playerID = startRecord.PlayerID;
    local before = LuxuryState(startRecord, luxuryByIndex);
    local state = before;
    local addedFields = {};
    local removedFields = {};

    -- Floor.
    local failedPairs = {};
    while state.Types < LUXURY_MIN_TYPES do
      local candidates = LuxuryCandidateTypes(state.Copies, luxuries, types);
      local pair = FindLuxuryPair(startRecord, startRecord.Nearby, candidates, land[landNumber].LocalTypes, types,
        LUXURY_FLOOR_OPTIONS, reservedStartPlots, ownerStarts, seed, failedPairs);
      if pair == nil then
        addedFields[#addedFields + 1] = "none";
        break;
      end
      if PlaceLuxuryPair(startRecord, pair, failedPairs, changes) then
        addedTotal = addedTotal + 1;
        addedFields[#addedFields + 1] = LuxuryPairField(pair);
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
      if typicalReach ~= nil and LuxuryReachState(land[landNumber].Reach, luxuryByIndex).Tiles <= typicalReach then
        break;
      end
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

    -- The floor of types in reach.
    local reachField = "";
    if typicalReach ~= nil then
      local reach = LuxuryReachState(land[landNumber].Reach, luxuryByIndex);
      local reachFields = {};
      while reach.Types < LUXURY_REACH_MIN_TYPES do
        local pair = FindLuxuryPair(startRecord, land[landNumber].Reach, LuxuryCandidateTypes(reach.Copies, luxuries, types), {}, types,
          LUXURY_REACH_OPTIONS, reservedStartPlots, ownerStarts, seed, failedPairs);
        if pair == nil then
          reachFields[#reachFields + 1] = "none";
          break;
        end
        if PlaceLuxuryPair(startRecord, pair, failedPairs, changes) then
          addedTotal = addedTotal + 1;
          reachFields[#reachFields + 1] = LuxuryPairField(pair);
        end
        reach = LuxuryReachState(land[landNumber].Reach, luxuryByIndex);
      end
      reachField = " reach_before=" .. tostring(land[landNumber].ReachBefore.Tiles) .. "/" .. tostring(land[landNumber].ReachBefore.Types)
        .. " reach_added=" .. (#reachFields > 0 and table.concat(reachFields, ",") or "-")
        .. " reach_after=" .. tostring(reach.Tiles) .. "/" .. tostring(reach.Types);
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
      .. reachField
    );
  end

  print(
    "RBS_LUX_END starts=" .. tostring(#land)
    .. " added=" .. tostring(addedTotal)
    .. " removed=" .. tostring(removedTotal)
    .. " types3_min=" .. tostring(fewestTypes or 0)
    .. " types3_max=" .. tostring(mostTypes or 0)
    .. (typicalReach ~= nil and (" reach_median=" .. tostring(typicalReach)) or "")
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

-- For the parts loaded after this one.
Shared.LUXURY_BALANCE = LUXURY_BALANCE;
Shared.BalanceLuxuries = BalanceLuxuries;
Shared.LogLuxuries = LogLuxuries;
