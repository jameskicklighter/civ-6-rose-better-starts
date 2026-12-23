-- ===========================================================================
-- Rose Better Starts
-- The terrain balance's last step: food and production each brought toward
-- the median start's, by tiles turned from one yield into the other at the
-- same score.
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
local StartMix = Shared.StartMix;
local MedianOf = Shared.MedianOf;
local LoadTerraformData = Shared.LoadTerraformData;
local TypeName = Shared.TypeName;
local BiasProtection = Shared.BiasProtection;
local NextToOriginalFeature = Shared.NextToOriginalFeature;
local TerraformRefused = Shared.TerraformRefused;
local RecordTerraform = Shared.RecordTerraform;
local RecordTerraformFailure = Shared.RecordTerraformFailure;
local LoadResourceTerrains = Shared.LoadResourceTerrains;
local ResourceKept = Shared.ResourceKept;
local CivTerrain = Shared.CivTerrain;

local MIX_CHANGE_DISTANCE = 2;
local MIX_KEY_OFFSET = 13000;
-- The conversions, each one tile: a terrain (its feature kept), a feature
-- (its terrain kept), or a floodplains tile with its terrain. Which way
-- each moves food and production, and that it keeps their sum, is read
-- from the yield tables per plot; a conversion that would change the sum
-- is never made. Hills stay hills; desert, tundra, snow, water, mountains
-- and marsh creation are not in the list, but a terrain conversion's new
-- terrain becomes the civilization's own form where it has one
-- (CivTerrain: Russia's tundra hills for plains hills). The index is the
-- tie-break key's offset from MIX_KEY_OFFSET.
local MIX_CONVERSIONS = {
  { Kind = "mix_terrain", From = "TERRAIN_GRASS",        To = "TERRAIN_PLAINS" },
  { Kind = "mix_terrain", From = "TERRAIN_GRASS_HILLS",  To = "TERRAIN_PLAINS_HILLS" },
  { Kind = "mix_flood",   From = "TERRAIN_GRASS",        To = "TERRAIN_PLAINS",
    FromFeature = "FEATURE_FLOODPLAINS_GRASSLAND", ToFeature = "FEATURE_FLOODPLAINS_PLAINS" },
  { Kind = "mix_feature", FromFeature = "FEATURE_JUNGLE", ToFeature = "FEATURE_FOREST" },
  { Kind = "mix_feature", FromFeature = "FEATURE_MARSH",  ToFeature = "FEATURE_FOREST" },
  { Kind = "mix_terrain", From = "TERRAIN_PLAINS",       To = "TERRAIN_GRASS" },
  { Kind = "mix_terrain", From = "TERRAIN_PLAINS_HILLS", To = "TERRAIN_GRASS_HILLS" },
  { Kind = "mix_flood",   From = "TERRAIN_PLAINS",       To = "TERRAIN_GRASS",
    FromFeature = "FEATURE_FLOODPLAINS_PLAINS", ToFeature = "FEATURE_FLOODPLAINS_GRASSLAND" },
  { Kind = "mix_feature", FromFeature = "FEATURE_FOREST", ToFeature = "FEATURE_JUNGLE" }
};

-- The conversions with database indices, in list order; one whose types
-- the database lacks is left out (its number stays its key).
local function LoadConversions()
  local loaded = {};
  for number = 1, #MIX_CONVERSIONS do
    local row = MIX_CONVERSIONS[number];
    local entry = { Number = number, Kind = row.Kind };
    local complete = true;
    if row.From ~= nil then
      local from = GameInfo.Terrains[row.From];
      local to = GameInfo.Terrains[row.To];
      complete = from ~= nil and to ~= nil;
      if complete then
        entry.From = from.Index;
        entry.To = to.Index;
      end
    end
    if complete and row.FromFeature ~= nil then
      local from = GameInfo.Features[row.FromFeature];
      local to = GameInfo.Features[row.ToFeature];
      complete = from ~= nil and to ~= nil;
      if complete then
        entry.FromFeature = from.Index;
        entry.ToFeature = to.Index;
      end
    end
    if complete then
      loaded[#loaded + 1] = entry;
    end
  end
  return loaded;
end

-- A plot's terrain and feature yield from one yield table set (yields, or
-- yields.Food).
local function TileYield(table_, terrainIndex, featureIndex)
  local total = table_.Terrain[terrainIndex] or 0;
  if featureIndex >= 0 then
    total = total + (table_.Feature[featureIndex] or 0);
  end
  return total;
end

-- The terrain and feature a conversion leaves on the plot, or nil when it
-- does not apply there. A feature kept on a new terrain, or a new feature,
-- must be valid on the terrain (Feature_ValidTerrains; without the table,
-- only a plot with no feature changes terrain and no feature changes), and
-- rainforest is never put on grassland (it sits on plains, as the game's
-- feature generator leaves it). The engine's own CanHaveFeature answers
-- for a plot without a feature, so ConvertPlot asks it once the old
-- feature is cleared. A new feature needs the same chop status as the old
-- one, so the chop count stays; rainforest also needs a neighbour that had
-- rainforest, as the other rainforest the balance adds.
local function ConversionResult(state, data, conversion, plot, terrainIndex, featureIndex)
  if conversion.Kind == "mix_terrain" then
    if terrainIndex ~= conversion.From then
      return nil, nil;
    end
    if featureIndex >= 0 then
      if data.ValidTerrains == nil or data.ValidTerrains[featureIndex] == nil
        or data.ValidTerrains[featureIndex][conversion.To] ~= true
        or (featureIndex == data.Jungle and data.JungleTerrain[conversion.To] ~= nil) then
        return nil, nil;
      end
    end
    return conversion.To, featureIndex;
  elseif conversion.Kind == "mix_flood" then
    if terrainIndex ~= conversion.From or featureIndex ~= conversion.FromFeature
      or data.ValidTerrains == nil or data.ValidTerrains[conversion.ToFeature] == nil
      or data.ValidTerrains[conversion.ToFeature][conversion.To] ~= true then
      return nil, nil;
    end
    return conversion.To, conversion.ToFeature;
  end
  if featureIndex ~= conversion.FromFeature then
    return nil, nil;
  end
  local newFeature = conversion.ToFeature;
  local chopOld = data.Chop ~= nil and data.Chop[featureIndex] == true;
  local chopNew = data.Chop ~= nil and data.Chop[newFeature] == true;
  if chopOld ~= chopNew then
    return nil, nil;
  end
  if newFeature == data.Jungle
    and (data.JungleTerrain[terrainIndex] ~= nil or not NextToOriginalFeature(state, plot, data.Jungle)) then
    return nil, nil;
  end
  if data.ValidTerrains == nil or data.ValidTerrains[newFeature] == nil
    or data.ValidTerrains[newFeature][terrainIndex] ~= true then
    return nil, nil;
  end
  return terrainIndex, newFeature;
end

-- The conversion that brings the start's larger gap down most: one to
-- MIX_CHANGE_DISTANCE out, food and production together unchanged by the
-- yield tables (with the ability's yield, CivBonusCredit, on a terrain that
-- is the civilization's own form), taking from the yield whose gap
-- (foodGap or productionGap, each the start's yield minus the median's)
-- lies higher, and only while that gap is above zero: a start at or below
-- the median on both keeps its mix, as the lift has already raised its
-- total. Accepted only when the larger of the two gaps' sizes after it is
-- smaller than now. The plot: land, passable, no natural wonder, no start,
-- every other start more than max(distance, TERRAFORM_ISOLATION) away, not
-- refused before on a layer it changes, no terrain the civilization's
-- ability scores (a new terrain that is its own form excepted); a terrain
-- or feature the civilization's bias protects changes only into another it
-- protects; a resource stays valid on the new terrain
-- (Resource_ValidTerrains), and a plot whose feature changes has none. A
-- tile with at least 2 food and 2 production, as the score reads it
-- (resource included), keeps both at 2 or more, and a first ring with a
-- tile of 3 food or more, or one of 2 production or more, keeps one: the
-- capital's best early tiles. Ties: the smaller gap, the
-- first ring, the tile left with more of its smaller yield, the
-- seed-derived key, the plot index, the conversion.
local function FindMixConversion(state, data, yields, conversions, resourceTerrains, startRecord, protection,
    reservedStartPlots, ownerStarts, seed, foodGap, productionGap)
  if foodGap == productionGap or math.max(foodGap, productionGap) <= 0 then
    return nil;
  end
  local raiseFood = productionGap > foodGap;
  local current = math.max(math.abs(foodGap), math.abs(productionGap));
  local civBonus = startRecord.CivScoreBonus;
  local civFood = civBonus and civBonus.Yield == "Food";
  local civCredit = CivBonusCredit(startRecord);
  local best = nil;
  local nearby = startRecord.Nearby;
  -- The first ring's tiles with 3 food or more and with 2 production or
  -- more, water included.
  local ringFood = 0;
  local ringProduction = 0;
  for n = 1, #nearby do
    local entry = nearby[n];
    if entry.Distance == 1 then
      local food = PlotScoredYield(entry.Plot, yields.Food);
      if food >= 3 then
        ringFood = ringFood + 1;
      end
      if PlotScoredYield(entry.Plot, yields) - food >= 2 then
        ringProduction = ringProduction + 1;
      end
    end
  end
  for n = 1, #nearby do
    local entry = nearby[n];
    local distance = entry.Distance;
    local plot = entry.Plot;
    if distance >= 1 and distance <= MIX_CHANGE_DISTANCE
      and reservedStartPlots[entry.PlotIndex] ~= true
      and not plot:IsWater()
      and not plot:IsImpassable()
      and not plot:IsNaturalWonder()
      and IsCloserThanOthers(entry.PlotIndex, math.max(distance, TERRAFORM_ISOLATION), startRecord.PlotIndex, ownerStarts) then
      local weight = ScoreWeight(distance);
      local oldTerrain = plot:GetTerrainType();
      local oldFeature = plot:GetFeatureType();
      local tileFood = PlotScoredYield(plot, yields.Food);
      local tileProduction = PlotScoredYield(plot, yields) - tileFood;
      local tileFull = tileFood >= 2 and tileProduction >= 2;
      for c = 1, #conversions do
        local conversion = conversions[c];
        local newTerrain, newFeature = ConversionResult(state, data, conversion, plot, oldTerrain, oldFeature);
        local open = newTerrain ~= nil;
        local ownForm = false;
        if open and conversion.Kind == "mix_terrain" then
          local form = CivTerrain(startRecord, plot, newTerrain, data, resourceTerrains);
          ownForm = form ~= newTerrain;
          newTerrain = form;
        end
        if open then
          local terrainChanges = newTerrain ~= oldTerrain;
          local featureChanges = newFeature ~= oldFeature;
          open = not (terrainChanges and TerraformRefused(state, "mix_terrain", entry.PlotIndex))
            and not (featureChanges and TerraformRefused(state, "mix_feature", entry.PlotIndex))
            and not (terrainChanges and protection.Terrains[oldTerrain] == true and protection.Terrains[newTerrain] ~= true)
            and not (featureChanges and protection.Features[oldFeature] == true and protection.Features[newFeature] ~= true)
            and not (civBonus and ((civBonus.ByIndex[oldTerrain] or 0) ~= 0
              or (not ownForm and (civBonus.ByIndex[newTerrain] or 0) ~= 0)));
          if open then
            if featureChanges then
              open = plot:GetResourceCount() == 0;
            else
              open = ResourceKept(plot, newTerrain, resourceTerrains);
            end
          end
        end
        if open then
          -- The tile's own change, and the ability's on a new own-form
          -- terrain: per tile (civTile) and as the score weighs it (civGain).
          local tileTotal = TileYield(yields, newTerrain, newFeature) - TileYield(yields, oldTerrain, oldFeature);
          local tileFoodChange = TileYield(yields.Food, newTerrain, newFeature) - TileYield(yields.Food, oldTerrain, oldFeature);
          local civTile = 0;
          local civGain = 0;
          if ownForm then
            civTile = civBonus and (civBonus.ByIndex[newTerrain] or 0) or 0;
            civGain = CivBonusCredit(startRecord, entry.PlotIndex, newTerrain) - civCredit;
          end
          local newFood = tileFood + tileFoodChange;
          local newProduction = tileProduction + tileTotal - tileFoodChange;
          if civFood then
            newFood = newFood + civTile;
          else
            newProduction = newProduction + civTile;
          end
          local total = weight * tileTotal + civGain;
          local shift = weight * tileFoodChange + (civFood and civGain or 0);
          local tileLow = math.min(newFood, newProduction);
          local ringKept = true;
          if distance == 1 then
            local foodLeft = ringFood;
            local productionLeft = ringProduction;
            if tileFood >= 3 and newFood < 3 then
              foodLeft = foodLeft - 1;
            end
            if tileProduction >= 2 and newProduction < 2 then
              productionLeft = productionLeft - 1;
            end
            ringKept = not (ringFood > 0 and foodLeft == 0) and not (ringProduction > 0 and productionLeft == 0);
          end
          if total == 0 and shift ~= 0 and (shift > 0) == raiseFood and not (tileFull and tileLow < 2)
            and ringKept then
            local after = math.max(math.abs(foodGap + shift), math.abs(productionGap - shift));
            if after < current and (best == nil or after <= best.After) then
              local key = GetTieBreakKey(seed, startRecord.PlotIndex, MIX_KEY_OFFSET + conversion.Number, entry.PlotIndex);
              local better = best == nil
                or after < best.After
                or distance < best.Distance
                or (distance == best.Distance and tileLow > best.TileLow)
                or (distance == best.Distance and tileLow == best.TileLow and key < best.Key)
                or (distance == best.Distance and tileLow == best.TileLow and key == best.Key
                  and entry.PlotIndex < best.PlotIndex)
                or (distance == best.Distance and tileLow == best.TileLow and key == best.Key
                  and entry.PlotIndex == best.PlotIndex and conversion.Number < best.Number);
              if better then
                best = {
                  Plot = plot, PlotIndex = entry.PlotIndex, Distance = distance, Kind = conversion.Kind,
                  Number = conversion.Number, From = oldTerrain, To = newTerrain, FromFeature = oldFeature,
                  ToFeature = newFeature, After = after, TileLow = tileLow, Key = key
                };
              end
            end
          end
        end
      end
    end
  end
  return best;
end

-- Sets the terrain where it changes; where the feature changes, clears the
-- old one and sets the new one only if the engine's CanHaveFeature allows
-- it on the cleared plot. Reads both back; true when both took. Otherwise
-- the old terrain and feature are set again, so a refused change leaves the
-- plot as it was where the game allows. Also returns what the plot held
-- after the attempt, for the log.
local function ConvertPlot(state, plot, terrainIndex, featureIndex)
  local plotIndex = plot:GetIndex();
  local oldTerrain = plot:GetTerrainType();
  local oldFeature = plot:GetFeatureType();
  if state.OriginalFeature[plotIndex] == nil then
    state.OriginalFeature[plotIndex] = oldFeature;
  end
  if terrainIndex ~= oldTerrain then
    TerrainBuilder.SetTerrainType(plot, terrainIndex);
  end
  if featureIndex ~= oldFeature then
    TerrainBuilder.SetFeatureType(plot, -1);
    if TerrainBuilder.CanHaveFeature(plot, featureIndex) then
      TerrainBuilder.SetFeatureType(plot, featureIndex);
    end
  end
  local gotTerrain = plot:GetTerrainType();
  local gotFeature = plot:GetFeatureType();
  if gotTerrain == terrainIndex and gotFeature == featureIndex then
    return true, gotTerrain, gotFeature;
  end
  if plot:GetTerrainType() ~= oldTerrain then
    TerrainBuilder.SetTerrainType(plot, oldTerrain);
  end
  if plot:GetFeatureType() ~= oldFeature then
    TerrainBuilder.SetFeatureType(plot, oldFeature);
  end
  return false, gotTerrain, gotFeature;
end

-- The larger of the two gaps' sizes.
local function MixSpread(foodGap, productionGap)
  return math.max(math.abs(foodGap), math.abs(productionGap));
end

-- Step 3 (MixMargin), after the yield step has finished every start. The
-- medians are read once over every land start's StartMix before any
-- change, so the start order cannot change the targets; land starts in
-- plot-index order. A start whose spread before the step (MixSpread) is
-- above MixFarGap may make MixFarMaxChanges changes instead of
-- MixMaxChanges. Every change lies farther than TERRAFORM_ISOLATION from
-- every other start and keeps food plus production, so no start's change
-- reaches another start's score or chops. Changes go to state.Changes.
local function EvenYieldMix(state, starts, reservedStartPlots, ownerStarts, seed)
  local settings = state.Settings;
  local margin = settings.MixMargin;
  if margin == nil then
    return;
  end
  local maxChanges = settings.MixMaxChanges or 0;
  local yields = LoadBonusYields();
  if yields == nil then
    print("RBS_MIX_END median=-1,-1 margin=" .. tostring(margin)
      .. " starts=0 changed=0 changes=0 worst_before=-1 worst_after=-1 reason=NO_YIELD_TABLES");
    return;
  end
  local data = LoadTerraformData();
  local resourceTerrains = LoadResourceTerrains();
  local conversions = LoadConversions();

  local land = {};
  local foods = {};
  local productions = {};
  for startNumber = 1, #starts do
    local startRecord = starts[startNumber];
    if not startRecord.Plot:IsWater() then
      local food, production = StartMix(startRecord, yields);
      land[#land + 1] = { Record = startRecord, Food = food, Production = production };
      foods[#foods + 1] = food;
      productions[#productions + 1] = production;
    end
  end
  if #land == 0 then
    print("RBS_MIX_END median=-1,-1 margin=" .. tostring(margin)
      .. " starts=0 changed=0 changes=0 worst_before=-1 worst_after=-1");
    return;
  end
  local medianFood = MedianOf(foods);
  local medianProduction = MedianOf(productions);
  local medianField = tostring(medianFood) .. "," .. tostring(medianProduction);

  local changedStarts = 0;
  local changesTotal = 0;
  local worstBefore = 0;
  local worstAfter = 0;
  for landNumber = 1, #land do
    local startRecord = land[landNumber].Record;
    local protection = BiasProtection(startRecord);
    local food = land[landNumber].Food;
    local production = land[landNumber].Production;
    local changes = 0;
    local startLimit = maxChanges;
    if settings.MixFarGap ~= nil and settings.MixFarMaxChanges ~= nil
      and MixSpread(food - medianFood, production - medianProduction) > settings.MixFarGap then
      startLimit = settings.MixFarMaxChanges;
    end
    while changes < startLimit and MixSpread(food - medianFood, production - medianProduction) > margin do
      local pick = FindMixConversion(state, data, yields, conversions, resourceTerrains, startRecord, protection,
        reservedStartPlots, ownerStarts, seed, food - medianFood, production - medianProduction);
      if pick == nil then
        break;
      end
      local ok, gotTerrain, gotFeature = ConvertPlot(state, pick.Plot, pick.To, pick.ToFeature);
      if ok then
        changes = changes + 1;
        if pick.Kind == "mix_terrain" then
          RecordTerraform(state, startRecord, pick.Kind, pick, TypeName(data.TerrainName, pick.From),
            TypeName(data.TerrainName, pick.To), 0, pick.To);
        else
          if pick.Kind == "mix_flood" then
            pick.Terrain = pick.To;
            pick.TerrainFrom = pick.From;
          end
          RecordTerraform(state, startRecord, pick.Kind, pick, TypeName(data.FeatureName, pick.FromFeature),
            TypeName(data.FeatureName, pick.ToFeature), 0, pick.ToFeature, data.TerrainName);
        end
      else
        RecordTerraformFailure(state, startRecord, pick.Kind, pick,
          TypeName(data.TerrainName, pick.To) .. "/" .. TypeName(data.FeatureName, pick.ToFeature),
          TypeName(data.TerrainName, gotTerrain) .. "/" .. TypeName(data.FeatureName, gotFeature));
        if pick.Kind == "mix_flood" then
          -- Either layer may have refused; neither is tried again.
          state.Failed["f:" .. tostring(pick.PlotIndex)] = true;
        end
      end
      -- Read back from the map, so a refused change counts as it stands.
      food, production = StartMix(startRecord, yields);
    end

    local spreadBefore = MixSpread(land[landNumber].Food - medianFood, land[landNumber].Production - medianProduction);
    local spreadAfter = MixSpread(food - medianFood, production - medianProduction);
    worstBefore = math.max(worstBefore, spreadBefore);
    worstAfter = math.max(worstAfter, spreadAfter);
    if changes > 0 then
      changedStarts = changedStarts + 1;
    end
    changesTotal = changesTotal + changes;
    -- in_band, or why not: the change limit was spent (limit), neither
    -- yield is above the median to give (no_surplus), or no conversion was
    -- left that brings the larger gap down, after some (improved) or none
    -- (no_option).
    local status = "in_band";
    if spreadAfter > margin then
      if changes >= startLimit then
        status = "limit";
      elseif math.max(food - medianFood, production - medianProduction) <= 0 then
        status = "no_surplus";
      elseif changes > 0 then
        status = "improved";
      else
        status = "no_option";
      end
    end
    print(
      "RBS_MIX player=" .. tostring(startRecord.PlayerID)
      .. " start=" .. tostring(startRecord.PlotIndex)
      .. " median=" .. medianField
      .. " margin=" .. tostring(margin)
      .. " before=" .. tostring(land[landNumber].Food) .. "," .. tostring(land[landNumber].Production)
      .. " after=" .. tostring(food) .. "," .. tostring(production)
      .. " changes=" .. tostring(changes)
      .. " limit=" .. tostring(startLimit)
      .. " status=" .. status
    );
  end

  print(
    "RBS_MIX_END median=" .. medianField
    .. " margin=" .. tostring(margin)
    .. " starts=" .. tostring(#land)
    .. " changed=" .. tostring(changedStarts)
    .. " changes=" .. tostring(changesTotal)
    .. " worst_before=" .. tostring(worstBefore)
    .. " worst_after=" .. tostring(worstAfter)
  );
end

-- For the parts loaded after this one.
Shared.EvenYieldMix = EvenYieldMix;
