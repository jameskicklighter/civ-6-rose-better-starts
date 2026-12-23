-- ===========================================================================
-- Rose Better Starts
-- The Legendary start additions.
-- ===========================================================================

RoseBetterStarts = RoseBetterStarts or {};
RoseBetterStarts.Bias = RoseBetterStarts.Bias or {};
local Bias = RoseBetterStarts.Bias;

-- From the parts loaded before this one.
local AddChecksum = Bias.AddChecksum;
local YesNo = Bias.YesNo;
local CollectWithin = Bias.CollectWithin;
local GetSeed = Bias.GetSeed;
local LoadTopUpBonuses = Bias.LoadTopUpBonuses;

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
    return Bias.BaseAddResourcesLegendary(self);
  end
  local ok, problem = pcall(LegendaryAdditions, self);
  if not ok then
    print("RBS_LEGENDARY_ERROR error=" .. tostring(problem));
    RoseBetterStarts.LegendaryChecksum = -1;
    RoseBetterStarts.LegendaryAdded = -1;
    RoseBetterStarts.LegendaryLuxuryAllowance = {};
  end
end

-- For the parts loaded after this one.
Bias.RoseAddResourcesLegendary = RoseAddResourcesLegendary;
