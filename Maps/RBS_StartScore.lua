-- ===========================================================================
-- Rose Better Starts
-- The food and production score of a start, and the bonus resources that
-- raise it.
-- ===========================================================================

RoseBetterStarts = RoseBetterStarts or {};
RoseBetterStarts.Shared = RoseBetterStarts.Shared or {};
local Shared = RoseBetterStarts.Shared;

-- From the parts loaded before this one.
local GetTieBreakKey = Shared.GetTieBreakKey;
local CollectNearbyPlots = Shared.CollectNearbyPlots;
local IsCloserThanOthers = Shared.IsCloserThanOthers;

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
-- weight (the ring shape of RingFertility in RBS_BiasPlan.lua). The start
-- plot itself is left out, since the game sets a city centre's yields when
-- the city is founded. BONUS_MAX_DISTANCE matches the radius.
local BONUS_SCORE_RADIUS = 2;
-- Added to a bonus resource's index in the tie-break key, so bonus picks
-- never reuse the key sequence of a strategic placement.
local BONUS_KEY_OFFSET = 1000;

local SCORED_YIELDS = { YIELD_FOOD = true, YIELD_PRODUCTION = true };

-- Food plus production per type name from one yield-change table. A sum
-- does not depend on the order the rows arrive in. With yieldType, that
-- yield alone.
local function SumScoredYields(changeTable, typeColumn, yieldType)
  local sums = {};
  for row in changeTable() do
    if SCORED_YIELDS[row.YieldType] == true and (yieldType == nil or row.YieldType == yieldType) then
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
    -- The food part of the three; the rest of each sum is production.
    Food = {
      Terrain = ScoredYieldsByIndex(GameInfo.Terrains, "TerrainType",
        SumScoredYields(GameInfo.Terrain_YieldChanges, "TerrainType", "YIELD_FOOD")),
      Feature = ScoredYieldsByIndex(GameInfo.Features, "FeatureType",
        SumScoredYields(GameInfo.Feature_YieldChanges, "FeatureType", "YIELD_FOOD")),
      Resource = ScoredYieldsByIndex(GameInfo.Resources, "ResourceType",
        SumScoredYields(GameInfo.Resource_YieldChanges, "ResourceType", "YIELD_FOOD"))
    },
    Bonuses = {}
  };
  -- Strategic resources add nothing before their reveal technology, so the
  -- score leaves them out (the top-up has just placed some).
  for row in GameInfo.Resources() do
    if row.ResourceClassType == "RESOURCECLASS_STRATEGIC" then
      yields.Resource[row.Index] = 0;
      yields.Food.Resource[row.Index] = 0;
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
-- RBS_BiasRules.lua, here at their real yield): Mother Russia +1 Production
-- on tundra, Canada's farms on tundra +1 Food, Songs of the Jeli +1 Food at
-- the City Center per adjacent desert (counted on the desert tile, first
-- ring only). Faith is not scored. Canada's food needs a farm, so at most
-- MaxTiles tundra tiles count, the nearest (heaviest) first. Yield is the
-- yield the ability adds to.
local CIV_SCORE_BONUSES = {
  CIVILIZATION_RUSSIA = { MaxDistance = 2, Yield = "Production", Terrains = { TERRAIN_TUNDRA = 1, TERRAIN_TUNDRA_HILLS = 1 } },
  CIVILIZATION_CANADA = { MaxDistance = 2, MaxTiles = 3, Yield = "Food", Terrains = { TERRAIN_TUNDRA = 1, TERRAIN_TUNDRA_HILLS = 1 } },
  CIVILIZATION_MALI = { MaxDistance = 1, Yield = "Food", Terrains = { TERRAIN_DESERT = 1, TERRAIN_DESERT_HILLS = 1 } }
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
  return { MaxDistance = bonus.MaxDistance, MaxTiles = bonus.MaxTiles, Yield = bonus.Yield, ByIndex = byIndex };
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

-- StartScore split into its food and its production.
local function StartMix(startRecord, yields)
  local score = StartScore(startRecord, yields);
  local nearby = startRecord.Nearby;
  local food = 0;
  for n = 1, #nearby do
    local entry = nearby[n];
    if entry.Distance <= BONUS_SCORE_RADIUS then
      food = food + ScoreWeight(entry.Distance) * PlotScoredYield(entry.Plot, yields.Food);
    end
  end
  if startRecord.CivScoreBonus and startRecord.CivScoreBonus.Yield == "Food" then
    food = food + CivBonusCredit(startRecord);
  end
  return food, score - food;
end

-- The part of a score gain that goes to need ("Food" or "Production"), given
-- the gain's food; the whole gain when need is nil.
local function NeededGain(need, gain, foodGain)
  if need == "Food" then
    return foodGain;
  elseif need == "Production" then
    return gain - foodGain;
  end
  return gain;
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

-- For the final top-up in RBS_TopUp.lua: entries is a list of
-- { PlayerID, Plot }, the final starts. Returns a set keyed by plot index of
-- the land starts whose score lies above the median of them all, which need
-- no extra food or production, and a second set keyed the same way with
-- each of those starts' food and production (StartMix). Both empty without
-- the yield tables.
function RoseBetterStarts.StartsAboveMedian(entries)
  local above = {};
  local mixes = {};
  local yields = LoadBonusYields();
  if yields == nil then
    return above, mixes;
  end
  local records = {};
  local scores = {};
  for n = 1, #entries do
    local plot = entries[n].Plot;
    if not plot:IsWater() then
      local record = {
        PlayerID = entries[n].PlayerID, Plot = plot, PlotIndex = plot:GetIndex(), Nearby = CollectNearbyPlots(plot)
      };
      record.Score = StartScore(record, yields);
      records[#records + 1] = record;
      scores[#scores + 1] = record.Score;
    end
  end
  if #records == 0 then
    return above, mixes;
  end
  local median = MedianOf(scores);
  for n = 1, #records do
    if records[n].Score > median then
      above[records[n].PlotIndex] = true;
      local food, production = StartMix(records[n], yields);
      mixes[records[n].PlotIndex] = { Food = food, Production = production };
    end
  end
  return above, mixes;
end

-- The legal (plot, bonus) pair with the largest score gain; ties go to the
-- seed-derived key, then the plot index, then the resource index. A pair
-- whose placement failed before is skipped. The plot must be closer to this
-- start than to any other and, for a first-ring plot, also farther than
-- BONUS_SCORE_RADIUS from every other start, so no bonus enters another
-- start's score. isolation widens that reach; nil keeps
-- BONUS_SCORE_RADIUS, which is all a resource needs, since chops count
-- features only. With need ("Food" or "Production"), only a bonus that
-- gives that yield, the largest gain of it first.
local function FindBonusPair(startRecord, yields, reservedStartPlots, ownerStarts, seed, failedPairs, isolation, need)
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
          local rank = NeededGain(need, gain, weight * (yields.Food.Resource[bonus.Index] or 0));
          if rank > 0 and (best == nil or rank > best.Rank or (rank == best.Rank and gain >= best.Gain)) then
            local key = GetTieBreakKey(seed, startRecord.PlotIndex, BONUS_KEY_OFFSET + bonus.Index, plotIndex);
            local better = best == nil
              or rank > best.Rank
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
                Rank = rank,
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

-- For the parts loaded after this one.
Shared.BONUS_EVENING = BONUS_EVENING;
Shared.BONUS_SCORE_RADIUS = BONUS_SCORE_RADIUS;
Shared.LoadBonusYields = LoadBonusYields;
Shared.PlotScoredYield = PlotScoredYield;
Shared.ScoreWeight = ScoreWeight;
Shared.CIV_SCORE_BONUSES = CIV_SCORE_BONUSES;
Shared.CivBonusCredit = CivBonusCredit;
Shared.StartScore = StartScore;
Shared.StartMix = StartMix;
Shared.NeededGain = NeededGain;
Shared.MedianOf = MedianOf;
Shared.FindBonusPair = FindBonusPair;
Shared.LandStartsByScore = LandStartsByScore;
Shared.PlaceBonusPair = PlaceBonusPair;
Shared.EvenBonusResources = EvenBonusResources;
