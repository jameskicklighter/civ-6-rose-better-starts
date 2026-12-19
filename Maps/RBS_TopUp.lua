-- ===========================================================================
-- Rose Better Starts
-- The food and production top-up of every final start.
-- ===========================================================================

RoseBetterStarts = RoseBetterStarts or {};
RoseBetterStarts.Bias = RoseBetterStarts.Bias or {};
local Bias = RoseBetterStarts.Bias;

-- From the parts loaded before this one.
local AddChecksum = Bias.AddChecksum;
local YesNo = Bias.YesNo;
local CollectWithin = Bias.CollectWithin;
local GetSeed = Bias.GetSeed;

-- The final top-up adds nothing at a start whose food and production within
-- two tiles already score above the median start's (StartScore in
-- RBS_StartScore.lua). false tops up every start that lacks them.
local TOP_UP_SKIP_ABOVE_MEDIAN = true;
-- Such a start that lacks only one of the two, and has less of it than of
-- the other over its whole score (StartMix in RBS_StartScore.lua), trades
-- instead (TradeTopUp): one bonus of the other yield within two tiles for
-- one of the missing yield at the same distance, so its score stays the
-- same. false skips it.
local TOP_UP_TRADE_ABOVE_MEDIAN = true;
-- Added to a resource index in the top-up's tie-break key, so its keys never
-- repeat those of the normalizer's placements (resource indices and 1000 +
-- index).
local TOP_UP_KEY_OFFSET = 2000;
-- The same for the trade: the bonus taken off, and the bonus put on.
local TOP_UP_TRADE_REMOVE_KEY_OFFSET = 2200;
local TOP_UP_TRADE_ADD_KEY_OFFSET = 2400;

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

-- ---------------------------------------------------------------------------
-- Final top-up (see the header of RBS_StartBias.lua). Changes resources only, on and next to the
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
  local function Amount(resourceType, yieldType)
    if gains == nil then
      return 1;
    end
    return (gains[resourceType] or {})[yieldType] or 0;
  end

  local food = {};
  local production = {};
  local bonusType = {};
  for n = 1, #rows do
    local row = rows[n];
    local rowTags = tags[row.ResourceType] or {};
    local bonus = {
      Index = row.Index, Type = row.ResourceType, Hash = row.Hash,
      Food = Amount(row.ResourceType, "YIELD_FOOD"), Production = Amount(row.ResourceType, "YIELD_PRODUCTION")
    };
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
-- the placed pair and the ring (1 or 2), or nil. keyOffset (default
-- TOP_UP_KEY_OFFSET) goes into the tie-break key.
local function PlaceTopUpAmong(start, plots, bonuses, reserved, seed, keyOffset)
  keyOffset = keyOffset or TOP_UP_KEY_OFFSET;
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
            key = RoseBetterStarts.GetTieBreakKey(seed, start:GetIndex(), keyOffset + bonus.Index, plotIndex);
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

-- The plots exactly distance tiles from a start (1: the neighbours the stock
-- top-up reads; 2: the ring beyond), in a fixed order.
local function TopUpRing(start, distance)
  if distance == 1 then
    return TopUpNeighbours(start);
  end
  local ring = {};
  local nearby = CollectWithin(start, distance);
  for n = 1, #nearby do
    if nearby[n].Distance == distance then
      ring[#ring + 1] = Map.GetPlotByIndex(nearby[n].PlotIndex);
    end
  end
  return ring;
end

-- The resources a civilization's StartBiasResources rows name, any tier, as
-- a set by index: the trade never takes one off.
local function BiasResourceSet(civType)
  local set = {};
  if civType == nil or GameInfo.StartBiasResources == nil then
    return set;
  end
  for row in GameInfo.StartBiasResources() do
    if row.CivilizationType == civType and row.ResourceType ~= nil then
      local resource = GameInfo.Resources[row.ResourceType];
      if resource ~= nil then
        set[resource.Index] = true;
      end
    end
  end
  return set;
end

-- The trade of a start above the median that lacks one yield (take: the
-- missing one, "Food" or "Production"; give: the other). Ring 1 first, then
-- ring 2, and within a ring both bonuses at that distance with the same
-- food plus production, the new one with more of the take yield, so the
-- score is unchanged. Taken off: a bonus of
-- the give list only (not also of the take list), not one of the
-- civilization's bias resources, not on a start or a natural wonder, and
-- only when the start's neighbours still pass the stock test for the give
-- yield without it; the smallest seed-derived key, then the lower plot
-- index. Put on: as PlaceTopUpAmong, the freed plot included, the take
-- bonuses of that amount. When nothing can be put on, the bonus taken off
-- goes back and the next one is tried. Returns the bonus taken off and its
-- plot index, the placed option, and the ring; or nil.
local function TradeTopUp(start, take, give, takeList, giveList, reserved, seed, civType, civYields)
  local inTake = {};
  for b = 1, #takeList do
    inTake[takeList[b].Index] = true;
  end
  local giveBonus = {};
  for b = 1, #giveList do
    local bonus = giveList[b];
    if inTake[bonus.Index] ~= true and (bonus[give] or 0) > 0 then
      giveBonus[bonus.Index] = bonus;
    end
  end
  local biasSet = BiasResourceSet(civType);
  for distance = 1, 2 do
    local ring = TopUpRing(start, distance);
    local removals = {};
    for n = 1, #ring do
      local plot = ring[n];
      local plotIndex = plot:GetIndex();
      if plot:GetResourceCount() > 0 and reserved[plotIndex] ~= true and not plot:IsNaturalWonder() then
        local bonus = giveBonus[plot:GetResourceType()];
        if bonus ~= nil and biasSet[bonus.Index] ~= true then
          local key = 0;
          if RoseBetterStarts.GetTieBreakKey ~= nil then
            key = RoseBetterStarts.GetTieBreakKey(seed, start:GetIndex(), TOP_UP_TRADE_REMOVE_KEY_OFFSET + bonus.Index, plotIndex);
          end
          removals[#removals + 1] = { Plot = plot, PlotIndex = plotIndex, Bonus = bonus, Count = plot:GetResourceCount(), Key = key };
        end
      end
    end
    table.sort(removals, function(left, right)
      if left.Key ~= right.Key then
        return left.Key < right.Key;
      end
      return left.PlotIndex < right.PlotIndex;
    end);
    for r = 1, #removals do
      local removal = removals[r];
      ResourceBuilder.SetResourceType(removal.Plot, -1);
      if removal.Plot:GetResourceCount() == 0 then
        local food, maxFood, production, maxProduction = TopUpYields(start, civYields);
        local needFood, needProduction = TopUpNeeds(food, maxFood, production, maxProduction);
        local giveNeeded = (give == "Food" and needFood) or (give == "Production" and needProduction);
        if not giveNeeded then
          local given = removal.Bonus;
          local takeBonuses = {};
          for b = 1, #takeList do
            local bonus = takeList[b];
            if bonus.Food + bonus.Production == given.Food + given.Production and bonus[take] > given[take] then
              takeBonuses[#takeBonuses + 1] = bonus;
            end
          end
          if #takeBonuses > 0 then
            local option = PlaceTopUpAmong(start, ring, takeBonuses, reserved, seed, TOP_UP_TRADE_ADD_KEY_OFFSET);
            if option ~= nil then
              return removal.Bonus, removal.PlotIndex, option, distance;
            end
          end
        end
        ResourceBuilder.SetResourceType(removal.Plot, removal.Bonus.Hash, removal.Count);
        if removal.Plot:GetResourceCount() == 0 or removal.Plot:GetResourceType() ~= removal.Bonus.Index then
          print("RBS_TOPUP_ERROR error=trade_restore plot=" .. tostring(removal.PlotIndex)
            .. " resource=" .. tostring(removal.Bonus.Type));
        end
      end
    end
  end
  return nil, nil, nil, nil;
end

-- The top-up of every final major start. A stock pick that passed every
-- stock check (in stockToppedUp) already had the stock removal and the stock
-- production top-up, but never food (the stock food lookup finds nothing),
-- so it gets the food check alone. Food and production are decided from the
-- same reading of the neighbours, before either is added, as the stock
-- function decides them; the production bonus goes to another neighbour,
-- since the food bonus's plot then holds a resource. Prints one RBS_TOPUP
-- line per start ("-": nothing to do, "above_median": needed but the start is
-- already strong, "swap:GIVEN@plot>PLACED@plot": needed, the start is
-- strong, and TradeTopUp traded a bonus of the other yield for it, "none":
-- needed but no plot within two tiles can hold one; ":ring2" marks a bonus
-- placed two tiles out) and returns a checksum of what was removed and added.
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

  -- Read before anything is added, so the order of the starts does not matter.
  local aboveMedian = {};
  local mixes = {};
  if TOP_UP_SKIP_ABOVE_MEDIAN and RoseBetterStarts.StartsAboveMedian ~= nil then
    local entries = {};
    local listed = {};
    for listIndex = 1, self.iNumMajorCivs do
      local plot = self.playerStarts[listIndex][1];
      if plot ~= nil and listed[plot:GetIndex()] ~= true then
        listed[plot:GetIndex()] = true;
        entries[#entries + 1] = { PlayerID = self.majorList[listIndex], Plot = plot };
      end
    end
    local okScores, result, resultMixes = pcall(RoseBetterStarts.StartsAboveMedian, entries);
    if okScores then
      aboveMedian = result;
      mixes = resultMixes or {};
    else
      print("RBS_TOPUP_ERROR error=" .. tostring(result));
    end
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
      local civYields = TopUpCivYields(civType);
      local food, maxFood, production, maxProduction = TopUpYields(plot, civYields);
      local needFood, needProduction = TopUpNeeds(food, maxFood, production, maxProduction);
      local labels = { "-", "-" };
      local needs = { needFood, needProduction };
      local wanted = { needFood, needProduction and not foodOnly };
      local lists = { foodBonuses, productionBonuses };
      local kinds = { "Food", "Production" };
      checksum = AddChecksum(checksum, plot:GetIndex() + 1);
      checksum = AddChecksum(checksum, removedIndex + 1);
      for k = 1, 2 do
        local other = 3 - k;
        if wanted[k] and aboveMedian[plot:GetIndex()] == true then
          labels[k] = "above_median";
          local mix = mixes[plot:GetIndex()];
          if TOP_UP_TRADE_ABOVE_MEDIAN and not needs[other] and mix ~= nil and mix[kinds[k]] < mix[kinds[other]] then
            local given, givenPlot, option, ring = TradeTopUp(plot, kinds[k], kinds[other], lists[k], lists[other],
              reserved, seed, civType, civYields);
            if option ~= nil then
              labels[k] = "swap:" .. tostring(given.Type) .. "@" .. tostring(givenPlot)
                .. ">" .. tostring(option.Bonus.Type) .. "@" .. tostring(option.PlotIndex);
              if ring == 2 then
                labels[k] = labels[k] .. ":ring2";
              end
              checksum = AddChecksum(checksum, givenPlot + 1);
              checksum = AddChecksum(checksum, given.Index + 1);
              checksum = AddChecksum(checksum, option.PlotIndex + 1);
              checksum = AddChecksum(checksum, option.Bonus.Index + 1);
            end
          end
        elseif wanted[k] then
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

-- For the parts loaded after this one.
Bias.NeedsTopUp = NeedsTopUp;
Bias.LoadTopUpBonuses = LoadTopUpBonuses;
Bias.FinalTopUp = FinalTopUp;
