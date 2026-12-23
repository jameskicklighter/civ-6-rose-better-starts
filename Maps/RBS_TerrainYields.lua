-- ===========================================================================
-- Rose Better Starts
-- The terrain balance's yield step: lifts weak starts to the median and, on
-- Balanced, trims and caps strong ones.
-- ===========================================================================

RoseBetterStarts = RoseBetterStarts or {};
RoseBetterStarts.Shared = RoseBetterStarts.Shared or {};
local Shared = RoseBetterStarts.Shared;

-- From the parts loaded before this one.
local TERRAFORM_ISOLATION = Shared.TERRAFORM_ISOLATION;
local GetTieBreakKey = Shared.GetTieBreakKey;
local IsCloserThanOthers = Shared.IsCloserThanOthers;
local LoadBonusYields = Shared.LoadBonusYields;
local PlotScoredYield = Shared.PlotScoredYield;
local ScoreWeight = Shared.ScoreWeight;
local CivBonusCredit = Shared.CivBonusCredit;
local StartScore = Shared.StartScore;
local StartMix = Shared.StartMix;
local NeededGain = Shared.NeededGain;
local FindBonusPair = Shared.FindBonusPair;
local LandStartsByScore = Shared.LandStartsByScore;
local PlaceBonusPair = Shared.PlaceBonusPair;
local LoadTerraformData = Shared.LoadTerraformData;
local TypeName = Shared.TypeName;
local BiasProtection = Shared.BiasProtection;
local ChopCount = Shared.ChopCount;
local NextToOriginalFeature = Shared.NextToOriginalFeature;
local NextToFeature = Shared.NextToFeature;
local OpenTerraformPlot = Shared.OpenTerraformPlot;
local JungleTerrainFor = Shared.JungleTerrainFor;
local ChangeFeature = Shared.ChangeFeature;
local ChangeTerrain = Shared.ChangeTerrain;
local AddFeature = Shared.AddFeature;
local TerraformRefused = Shared.TerraformRefused;
local RecordTerraform = Shared.RecordTerraform;
local RecordTerraformFailure = Shared.RecordTerraformFailure;
local YieldTarget = Shared.YieldTarget;
local LoadResourceTerrains = Shared.LoadResourceTerrains;
local ResourceKept = Shared.ResourceKept;
local CivTerrain = Shared.CivTerrain;
local CapFlattenKept = Shared.CapFlattenKept;

local YIELD_CHANGE_DISTANCE = 2;
local TRIM_DISTANCE = 2;
-- The cap (CapMax): a tile worth CAP_STANDARD food and production (2 and 2)
-- is a standard tile, the base of a start. The cap leaves at least
-- CAP_STANDARD_FLOOR of them in each ring, and lets a start keep
-- CAP_RICH_KEPT richer tiles. Food alone can make a standard tile, so real
-- 2 food and 2 production tiles have floors of their own, in the first ring
-- and in both rings together, and no cut takes the first ring's production
-- below CAP_PRODUCTION_FLOOR (the stock top-up's threshold). The cap's
-- flattening (CapFlatten) leaves at least CAP_HILLS_KEPT hills one or two
-- tiles out.
local CAP_STANDARD = 4;
local CAP_STANDARD_FLOOR = { 2, 3 };
local CAP_RICH_KEPT = 2;
local CAP_EVEN_HALF = 2;
local CAP_EVEN_FLOOR_RING1 = 1;
local CAP_EVEN_FLOOR = 3;
local CAP_PRODUCTION_FLOOR = 5;
local CAP_HILLS_KEPT = 2;
local YIELD_FEATURE_KEY_OFFSET = 8000;
local TERRAIN_SWAP_KEY_OFFSET = 8500;
local HILLS_KEY_OFFSET = 8750;
local TRIM_RESOURCE_KEY_OFFSET = 9000;
local TRIM_FEATURE_KEY_OFFSET = 9500;
local CAP_RESOURCE_KEY_OFFSET = 11000;
local CAP_FEATURE_KEY_OFFSET = 11500;
local CAP_FLATTEN_KEY_OFFSET = 12000;

-- The lift's woods, rainforest or oasis: one to YIELD_CHANGE_DISTANCE out,
-- no feature, open (OpenTerraformPlot), a feature the plot can have. Woods,
-- or rainforest beside rainforest, only while the start's chop count stays
-- within its band and not beside an oasis; an oasis (not a chop) while the
-- start has fewer than OasisMax added ones, as Features.xml allows it: no
-- neighbour with a feature, no coast, no river. The largest score gain
-- first, then the seed-derived key, the plot index and the feature index.
-- With need ("Food" or "Production"), only a change that raises that yield,
-- the largest gain of it first.
local function FindYieldFeature(state, data, yields, startRecord, reservedStartPlots, ownerStarts, seed, need)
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
        local foodGain = weight * (yields.Food.Feature[featureIndex] or 0);
        if terrainIndex ~= nil then
          gain = gain + weight * ((yields.Terrain[terrainIndex] or 0) - (yields.Terrain[plotTerrain] or 0));
          foodGain = foodGain + weight * ((yields.Food.Terrain[terrainIndex] or 0) - (yields.Food.Terrain[plotTerrain] or 0));
        end
        local rank = NeededGain(need, gain, foodGain);
        local isChop = data.Chop[featureIndex] == true;
        local inBand = not isChop or chopCount + 1 <= startRecord.ChopHigh;
        if gain > 0 and rank > 0 and inBand
          and (best == nil or rank > best.Rank or (rank == best.Rank and gain >= best.Gain)) then
          local key = GetTieBreakKey(seed, startRecord.PlotIndex, YIELD_FEATURE_KEY_OFFSET + featureIndex, entry.PlotIndex);
          local better = best == nil
            or rank > best.Rank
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
              Rank = rank, Gain = gain, Key = key, Terrain = terrainIndex, TerrainFrom = plotTerrain
            };
          end
        end
      end
    end
  end
  return best;
end

-- A terrain swap (TERRAIN_SWAPS) one to
-- YIELD_CHANGE_DISTANCE out on an open plot (OpenTerraformPlot), never of a
-- terrain the civilization's bias or ability uses, and on a plot with a
-- feature only when the feature is valid on the new terrain
-- (Feature_ValidTerrains). The largest score gain first, then the
-- seed-derived key, then the plot index. With need ("Food" or
-- "Production"), only a swap that raises that yield, the largest gain of it
-- first. swaps is the terrain map to read (data.SwapTo, or data.HillsTo for
-- the hills) and keyOffset its tie-break keys; the terrain it gives becomes
-- the civilization's own form where it has one (CivTerrain). No hills on the
-- coast: the map script has already marked its coastal lowlands there,
-- which are flat.
local function FindTerrainSwap(state, data, yields, startRecord, protection, reservedStartPlots, ownerStarts, seed, need, swaps, keyOffset)
  local best = nil;
  local nearby = startRecord.Nearby;
  local civCredit = CivBonusCredit(startRecord);
  local civFood = startRecord.CivScoreBonus and startRecord.CivScoreBonus.Yield == "Food";
  for n = 1, #nearby do
    local entry = nearby[n];
    local distance = entry.Distance;
    local weight = ScoreWeight(distance);
    if distance >= 1 and distance <= YIELD_CHANGE_DISTANCE and weight > 0
      and not TerraformRefused(state, "terrain", entry.PlotIndex) then
      local plot = entry.Plot;
      local oldTerrain = plot:GetTerrainType();
      local newTerrain = swaps[oldTerrain];
      if newTerrain ~= nil then
        -- An open plot holds no resource (OpenTerraformPlot).
        newTerrain = CivTerrain(startRecord, plot, newTerrain, data, nil);
      end
      if newTerrain ~= nil and protection.Terrains[oldTerrain] ~= true
        and not (swaps == data.HillsTo and plot:IsCoastalLand()) then
        local featureIndex = plot:GetFeatureType();
        local featureKept = featureIndex == nil or featureIndex < 0
          or (data.ValidTerrains ~= nil and data.ValidTerrains[featureIndex] ~= nil
            and data.ValidTerrains[featureIndex][newTerrain] == true);
        local civGain = CivBonusCredit(startRecord, entry.PlotIndex, newTerrain) - civCredit;
        local gain = weight * ((yields.Terrain[newTerrain] or 0) - (yields.Terrain[oldTerrain] or 0)) + civGain;
        local foodGain = weight * ((yields.Food.Terrain[newTerrain] or 0) - (yields.Food.Terrain[oldTerrain] or 0));
        if civFood then
          foodGain = foodGain + civGain;
        end
        local rank = NeededGain(need, gain, foodGain);
        if featureKept and gain > 0 and rank > 0
          and (best == nil or rank > best.Rank or (rank == best.Rank and gain >= best.Gain))
          and OpenTerraformPlot(entry, startRecord, reservedStartPlots, ownerStarts) then
          local key = GetTieBreakKey(seed, startRecord.PlotIndex, keyOffset + newTerrain, entry.PlotIndex);
          local better = best == nil
            or rank > best.Rank
            or gain > best.Gain
            or key < best.Key
            or (key == best.Key and entry.PlotIndex < best.PlotIndex);
          if better then
            best = {
              Plot = plot, PlotIndex = entry.PlotIndex, Distance = distance, From = oldTerrain, To = newTerrain,
              Rank = rank, Gain = gain, Key = key
            };
          end
        end
      end
    end
  end
  return best;
end

-- The lift's next change and its kind: a bonus resource while bonusOpen,
-- else a feature (YieldFeatures), else, for production while hillsOpen, a
-- flat plot raised to hills, else a terrain swap (TerrainSwaps). Nil when
-- nothing is left. need as in FindBonusPair.
local function NextLift(state, data, yields, startRecord, protection, reservedStartPlots, ownerStarts, seed, failedPairs,
    bonusOpen, hillsOpen, need)
  local settings = state.Settings;
  local pick = nil;
  if bonusOpen then
    pick = FindBonusPair(startRecord, yields, reservedStartPlots, ownerStarts, seed, failedPairs, nil, need);
    if pick ~= nil then
      return "bonus", pick;
    end
  end
  if settings.YieldFeatures then
    pick = FindYieldFeature(state, data, yields, startRecord, reservedStartPlots, ownerStarts, seed, need);
    if pick ~= nil then
      return "yield_feature", pick;
    end
  end
  if need == "Production" and hillsOpen then
    pick = FindTerrainSwap(state, data, yields, startRecord, protection, reservedStartPlots, ownerStarts, seed, need,
      data.HillsTo, HILLS_KEY_OFFSET);
    if pick ~= nil then
      return "hills", pick;
    end
  end
  if settings.TerrainSwaps then
    pick = FindTerrainSwap(state, data, yields, startRecord, protection, reservedStartPlots, ownerStarts, seed, need,
      data.SwapTo, TERRAIN_SWAP_KEY_OFFSET);
    if pick ~= nil then
      return "terrain", pick;
    end
  end
  return nil, nil;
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

-- Standard tiles (CAP_STANDARD food and production or more) in each ring,
-- the tiles above that in both, the even tiles (CAP_EVEN_HALF food and as
-- much production or more) in each ring, and the first ring's production.
local function TileCounts(startRecord, yields)
  local standard = { 0, 0 };
  local rich = 0;
  local even = { 0, 0 };
  local production = 0;
  local nearby = startRecord.Nearby;
  for n = 1, #nearby do
    local entry = nearby[n];
    if entry.Distance >= 1 and entry.Distance <= 2 then
      local value = PlotScoredYield(entry.Plot, yields);
      if value >= CAP_STANDARD then
        standard[entry.Distance] = standard[entry.Distance] + 1;
      end
      if value > CAP_STANDARD then
        rich = rich + 1;
      end
      local food = PlotScoredYield(entry.Plot, yields.Food);
      if food >= CAP_EVEN_HALF and value - food >= CAP_EVEN_HALF then
        even[entry.Distance] = even[entry.Distance] + 1;
      end
      if entry.Distance == 1 then
        production = production + value - food;
      end
    end
  end
  return standard, rich, even, production;
end

-- The cap's next removal within two tiles: a bonus resource (not a bias
-- resource, nor the last food or production bonus there), or woods or
-- rainforest without a resource (not a bias feature, chops left at or above
-- half the band's low end), farther than TERRAFORM_ISOLATION from every
-- other start. First from a tile above CAP_STANDARD while the start has
-- more than CAP_RICH_KEPT of them, then from a tile below CAP_STANDARD,
-- then from a standard tile where its ring keeps CAP_STANDARD_FLOOR of
-- them; a rich tile the start may keep is left alone. An even tile stays
-- even while only CAP_EVEN_FLOOR of them are left (CAP_EVEN_FLOOR_RING1 in
-- the first ring), and the first ring keeps CAP_PRODUCTION_FLOOR
-- production. Within those the
-- largest score loss, then the seed-derived key, then the plot index.
local function FindCapCut(state, data, yields, startRecord, protection, reservedStartPlots, ownerStarts, seed)
  local food, production = BonusYieldCounts(startRecord, data);
  local standard, rich, even, ringProduction = TileCounts(startRecord, yields);
  local chopCount = nil;
  if data.Chop ~= nil and startRecord.ChopLow ~= nil then
    chopCount = ChopCount(startRecord, data.Chop);
  end
  local best = nil;
  local nearby = startRecord.Nearby;
  for n = 1, #nearby do
    local entry = nearby[n];
    local plot = entry.Plot;
    local distance = entry.Distance;
    if distance >= 1 and distance <= 2
      and reservedStartPlots[entry.PlotIndex] ~= true
      and not plot:IsNaturalWonder()
      and not plot:IsImpassable() then
      local kind = nil;
      local typeIndex = nil;
      local value = 0;
      local foodValue = 0;
      local keyOffset = 0;
      if plot:GetResourceCount() > 0 then
        typeIndex = plot:GetResourceType();
        if data.Bonus[typeIndex] == true
          and protection.Resources[typeIndex] ~= true
          and not ((data.Food[typeIndex] or 0) > 0 and food <= 1)
          and not ((data.Production[typeIndex] or 0) > 0 and production <= 1) then
          kind = "cap_resource";
          value = yields.Resource[typeIndex] or 0;
          foodValue = yields.Food.Resource[typeIndex] or 0;
          keyOffset = CAP_RESOURCE_KEY_OFFSET;
        end
      elseif chopCount ~= nil then
        typeIndex = plot:GetFeatureType();
        if typeIndex ~= nil and typeIndex >= 0
          and (typeIndex == data.Forest or typeIndex == data.Jungle)
          and protection.Features[typeIndex] ~= true
          and chopCount - ((data.Chop[typeIndex] == true) and 1 or 0) >= math.floor(startRecord.ChopLow / 2) then
          kind = "cap_feature";
          value = yields.Feature[typeIndex] or 0;
          foodValue = yields.Food.Feature[typeIndex] or 0;
          keyOffset = CAP_FEATURE_KEY_OFFSET;
        end
      end
      if kind ~= nil and value > 0
        and not TerraformRefused(state, kind, entry.PlotIndex)
        and IsCloserThanOthers(entry.PlotIndex, math.max(distance, TERRAFORM_ISOLATION), startRecord.PlotIndex, ownerStarts) then
        local tile = PlotScoredYield(plot, yields);
        local losesStandard = tile >= CAP_STANDARD and tile - value < CAP_STANDARD;
        local allowed = not losesStandard or standard[distance] > CAP_STANDARD_FLOOR[distance];
        local tileFood = PlotScoredYield(plot, yields.Food);
        local tileProduction = tile - tileFood;
        local productionLoss = value - foodValue;
        if tileFood >= CAP_EVEN_HALF and tileProduction >= CAP_EVEN_HALF
          and (tileFood - foodValue < CAP_EVEN_HALF or tileProduction - productionLoss < CAP_EVEN_HALF)
          and (even[1] + even[2] <= CAP_EVEN_FLOOR or (distance == 1 and even[1] <= CAP_EVEN_FLOOR_RING1)) then
          allowed = false;
        end
        if distance == 1 and productionLoss > 0 and ringProduction - productionLoss < CAP_PRODUCTION_FLOOR then
          allowed = false;
        end
        local rank = nil;
        if tile > CAP_STANDARD then
          rank = (rich > CAP_RICH_KEPT) and 1 or nil;
        elseif tile < CAP_STANDARD then
          rank = 2;
        else
          rank = 3;
        end
        if allowed and rank ~= nil then
          local loss = ScoreWeight(distance) * value;
          local key = GetTieBreakKey(seed, startRecord.PlotIndex, keyOffset + typeIndex, entry.PlotIndex);
          local better = best == nil
            or rank < best.Rank
            or (rank == best.Rank and loss > best.Loss)
            or (rank == best.Rank and loss == best.Loss and key < best.Key)
            or (rank == best.Rank and loss == best.Loss and key == best.Key and entry.PlotIndex < best.PlotIndex);
          if better then
            best = {
              Plot = plot, PlotIndex = entry.PlotIndex, Distance = distance, Kind = kind, Type = typeIndex,
              Rank = rank, Loss = loss, Key = key
            };
          end
        end
      end
    end
  end
  return best;
end

-- The cap's last rung (CapFlatten), when FindCapCut has nothing left: a
-- hill one or two tiles out flattened (HILL_FLATTENS; the flat terrain
-- becomes the civilization's own form where it has one, CivTerrain), never
-- for a civilization in CAP_FLATTEN_KEPT and only while the start keeps
-- more than CAP_HILLS_KEPT hills there. Not a terrain the civilization's
-- bias or ability protects; the feature must be valid on the flat terrain
-- (Feature_ValidTerrains; without that table, only a plot with no feature)
-- and the resource may sit there (ResourceKept); no start, natural wonder
-- or impassable plot, no coastal plot (its cliffs would stay on flat land),
-- no plot an earlier change of the balance touched (state.ChangedPlots),
-- every other start more than max(distance, TERRAFORM_ISOLATION) away, not
-- refused before. The cut must lower the score, and the cap's floors hold
-- as in FindCapCut: standard tiles per ring, the even tiles and the first
-- ring's production. The second ring
-- first (the capital's own hills stay longest), then the largest loss, the
-- seed-derived key, the plot index.
local function FindCapFlatten(state, data, yields, resourceTerrains, startRecord, protection, reservedStartPlots, ownerStarts, seed)
  if CapFlattenKept(startRecord) then
    return nil;
  end
  local nearby = startRecord.Nearby;
  local hills = 0;
  for n = 1, #nearby do
    local entry = nearby[n];
    if entry.Distance >= 1 and entry.Distance <= 2 and not entry.Plot:IsImpassable()
      and data.Hills[entry.Plot:GetTerrainType()] == true then
      hills = hills + 1;
    end
  end
  if hills <= CAP_HILLS_KEPT then
    return nil;
  end
  local standard, rich, even, ringProduction = TileCounts(startRecord, yields);
  local civCredit = CivBonusCredit(startRecord);
  local best = nil;
  for n = 1, #nearby do
    local entry = nearby[n];
    local plot = entry.Plot;
    local distance = entry.Distance;
    local oldTerrain = plot:GetTerrainType();
    local flat = data.FlatTo[oldTerrain];
    if distance >= 1 and distance <= 2 and flat ~= nil
      and protection.Terrains[oldTerrain] ~= true
      and reservedStartPlots[entry.PlotIndex] ~= true
      and not plot:IsWater()
      and not plot:IsNaturalWonder()
      and not plot:IsImpassable()
      and not plot:IsCoastalLand()
      and not (state.ChangedPlots ~= nil and state.ChangedPlots[entry.PlotIndex] == true)
      and not TerraformRefused(state, "cap_flatten", entry.PlotIndex)
      and IsCloserThanOthers(entry.PlotIndex, math.max(distance, TERRAFORM_ISOLATION), startRecord.PlotIndex, ownerStarts) then
      flat = CivTerrain(startRecord, plot, flat, data, resourceTerrains);
      local featureIndex = plot:GetFeatureType();
      local featureKept = featureIndex == nil or featureIndex < 0
        or (data.ValidTerrains ~= nil and data.ValidTerrains[featureIndex] ~= nil
          and data.ValidTerrains[featureIndex][flat] == true);
      local value = (yields.Terrain[oldTerrain] or 0) - (yields.Terrain[flat] or 0);
      local foodValue = (yields.Food.Terrain[oldTerrain] or 0) - (yields.Food.Terrain[flat] or 0);
      local loss = ScoreWeight(distance) * value + civCredit - CivBonusCredit(startRecord, entry.PlotIndex, flat);
      if featureKept and loss > 0 and ResourceKept(plot, flat, resourceTerrains) then
        local tile = PlotScoredYield(plot, yields);
        local allowed = not (tile >= CAP_STANDARD and tile - value < CAP_STANDARD)
          or standard[distance] > CAP_STANDARD_FLOOR[distance];
        local tileFood = PlotScoredYield(plot, yields.Food);
        local tileProduction = tile - tileFood;
        local productionLoss = value - foodValue;
        if tileFood >= CAP_EVEN_HALF and tileProduction >= CAP_EVEN_HALF
          and (tileFood - foodValue < CAP_EVEN_HALF or tileProduction - productionLoss < CAP_EVEN_HALF)
          and (even[1] + even[2] <= CAP_EVEN_FLOOR or (distance == 1 and even[1] <= CAP_EVEN_FLOOR_RING1)) then
          allowed = false;
        end
        if distance == 1 and productionLoss > 0 and ringProduction - productionLoss < CAP_PRODUCTION_FLOOR then
          allowed = false;
        end
        if allowed then
          local key = GetTieBreakKey(seed, startRecord.PlotIndex, CAP_FLATTEN_KEY_OFFSET + flat, entry.PlotIndex);
          local better = best == nil
            or distance > best.Distance
            or (distance == best.Distance and loss > best.Loss)
            or (distance == best.Distance and loss == best.Loss and key < best.Key)
            or (distance == best.Distance and loss == best.Loss and key == best.Key and entry.PlotIndex < best.PlotIndex);
          if better then
            best = {
              Plot = plot, PlotIndex = entry.PlotIndex, Distance = distance, Kind = "cap_flatten", From = oldTerrain,
              To = flat, Loss = loss, Key = key
            };
          end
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
-- YieldFeatures), a terrain swap (FindTerrainSwap, when TerrainSwaps). With
-- FillWeaker, the rungs are first tried for the lower of the start's food
-- and production alone (NextLift), read again before every change.
-- Then, when Trim, a start above target + TrimMargin is trimmed: a bonus
-- resource (FindTrimResource), else woods or rainforest (FindTrimFeature),
-- the largest loss first, until it is no longer above; with CapMax, a start
-- the trim left above target + CapMargin goes on with FindCapCut, and with
-- CapFlatten FindCapFlatten once no cut is left, down to the same target +
-- TrimMargin. A start at least YieldFarGap below the target before its lift
-- may make YieldFarExtra more changes. Bonus placements go to placements as
-- in the average mode; every other change to state.Changes.
local function EvenBonusToMedian(state, starts, reservedStartPlots, ownerStarts, seed, placements)
  local settings = state.Settings;
  local yields = LoadBonusYields();
  if yields == nil then
    print("RBS_BONUS_END target=-1 starts=0 raised=0 added=0 reason=NO_YIELD_TABLES mode=" .. tostring(settings.Target));
    return;
  end
  local data = LoadTerraformData();
  local resourceTerrains = LoadResourceTerrains();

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
    local hills = 0;
    local foodBefore, productionBefore = StartMix(startRecord, yields);
    local trimmed = 0;
    local capped = 0;
    local failedPairs = {};
    -- BonusMax, raised by BonusExtra once no feature or swap is left.
    local bonusLimit = settings.BonusMax;
    local extraLimit = settings.BonusMax + (settings.BonusExtra or 0);
    -- YieldMaxChanges, or YieldFarExtra more for a start far below target.
    local liftLimit = settings.YieldMaxChanges;
    if settings.YieldFarGap ~= nil and settings.YieldFarExtra ~= nil and target - score >= settings.YieldFarGap then
      liftLimit = liftLimit + settings.YieldFarExtra;
    end

    while added + features + terrains + hills < liftLimit and score < target do
      local bonusOpen = added < bonusLimit;
      local hillsOpen = hills < (settings.HillsMax or 0);
      local need = nil;
      if settings.FillWeaker then
        local food, production = StartMix(startRecord, yields);
        if production < food then
          need = "Production";
        elseif food < production then
          need = "Food";
        end
      end
      local kind, pick = nil, nil;
      if need ~= nil then
        kind, pick = NextLift(state, data, yields, startRecord, protection, reservedStartPlots, ownerStarts, seed,
          failedPairs, bonusOpen, hillsOpen, need);
      end
      if kind == nil then
        kind, pick = NextLift(state, data, yields, startRecord, protection, reservedStartPlots, ownerStarts, seed,
          failedPairs, bonusOpen, false, nil);
      end
      if kind == nil then
        if bonusLimit >= extraLimit or bonusOpen then
          break;
        end
        -- Nothing but bonuses can lift it: allow BonusExtra more.
        bonusLimit = extraLimit;
      elseif kind == "bonus" then
        if PlaceBonusPair(startRecord, pick, failedPairs, placements) then
          added = added + 1;
        end
      elseif kind == "yield_feature" then
        if AddFeature(state, pick.Plot, pick.Feature, pick.Terrain) then
          features = features + 1;
          if pick.Feature == data.Oasis then
            startRecord.OasesAdded = (startRecord.OasesAdded or 0) + 1;
          end
          RecordTerraform(state, startRecord, kind, pick, "-",
            TypeName(data.FeatureName, pick.Feature), pick.Gain, pick.Feature, data.TerrainName);
        else
          RecordTerraformFailure(state, startRecord, kind, pick,
            TypeName(data.FeatureName, pick.Feature), TypeName(data.FeatureName, pick.Plot:GetFeatureType()));
        end
      elseif ChangeTerrain(state, pick.Plot, pick.To) then
        if kind == "hills" then
          hills = hills + 1;
        else
          terrains = terrains + 1;
        end
        RecordTerraform(state, startRecord, kind, pick, TypeName(data.TerrainName, pick.From),
          TypeName(data.TerrainName, pick.To), pick.Gain, pick.To);
      else
        RecordTerraformFailure(state, startRecord, kind, pick,
          TypeName(data.TerrainName, pick.To), TypeName(data.TerrainName, pick.Plot:GetTerrainType()));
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

    local capLimit = 0;
    if settings.Trim and settings.CapMax ~= nil and score > target + settings.CapMargin then
      capLimit = settings.CapMax;
    end
    while capped < capLimit and score > target + settings.TrimMargin do
      local cut = FindCapCut(state, data, yields, startRecord, protection, reservedStartPlots, ownerStarts, seed);
      if cut == nil and settings.CapFlatten then
        cut = FindCapFlatten(state, data, yields, resourceTerrains, startRecord, protection, reservedStartPlots, ownerStarts,
          seed);
      end
      if cut == nil then
        break;
      end
      if cut.Kind == "cap_flatten" then
        if ChangeTerrain(state, cut.Plot, cut.To) then
          capped = capped + 1;
          RecordTerraform(state, startRecord, cut.Kind, cut, TypeName(data.TerrainName, cut.From),
            TypeName(data.TerrainName, cut.To), -cut.Loss, cut.To);
        else
          RecordTerraformFailure(state, startRecord, cut.Kind, cut, TypeName(data.TerrainName, cut.To),
            TypeName(data.TerrainName, cut.Plot:GetTerrainType()));
        end
      else
        local names = (cut.Kind == "cap_resource") and data.ResourceName or data.FeatureName;
        local left = -1;
        if cut.Kind == "cap_resource" then
          ResourceBuilder.SetResourceType(cut.Plot, -1);
          left = cut.Plot:GetResourceType();
        elseif not ChangeFeature(state, cut.Plot, -1) then
          left = cut.Plot:GetFeatureType();
        end
        if left == -1 then
          capped = capped + 1;
          RecordTerraform(state, startRecord, cut.Kind, cut, TypeName(names, cut.Type), "-", -cut.Loss, -1);
        else
          RecordTerraformFailure(state, startRecord, cut.Kind, cut, "-", TypeName(names, left));
        end
      end
      score = StartScore(startRecord, yields);
    end

    if added + features + terrains + hills > 0 then
      raised = raised + 1;
    end
    local standard, rich, even = TileCounts(startRecord, yields);
    local food, production = StartMix(startRecord, yields);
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
      .. " capped=" .. tostring(capped)
      .. " standard=" .. tostring(standard[1]) .. "," .. tostring(standard[2])
      .. " rich=" .. tostring(rich)
      .. " even=" .. tostring(even[1]) .. "," .. tostring(even[2])
      .. " hills=" .. tostring(hills)
      .. " mix_before=" .. tostring(foodBefore) .. "," .. tostring(productionBefore)
      .. " mix_after=" .. tostring(food) .. "," .. tostring(production)
      .. " limit=" .. tostring(liftLimit)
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

-- For the parts loaded after this one.
Shared.EvenBonusToMedian = EvenBonusToMedian;
