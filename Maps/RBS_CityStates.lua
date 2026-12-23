-- ===========================================================================
-- Rose Better Starts
-- City-state placement over the land zones.
-- ===========================================================================

RoseBetterStarts = RoseBetterStarts or {};
RoseBetterStarts.Bias = RoseBetterStarts.Bias or {};
local Bias = RoseBetterStarts.Bias;

-- From the parts loaded before this one.
local AddChecksum = Bias.AddChecksum;
local YesNo = Bias.YesNo;
local RingFertility = Bias.RingFertility;

-- ---------------------------------------------------------------------------
-- City-states (see the header of RBS_StartBias.lua). The stock __SetStartMinor returns a plot of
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
  local plot = Bias.BaseSetStartMinor(self, plots);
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
-- as the stock loop passed their plots to __SetStartMajor) and, with
-- MINOR_PROPORTIONAL, the larger pieces of land in no region (Open); the
-- land left over forms one more zone used only when no other can take a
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
-- City-states in proportion to each zone's usable land, with the land no
-- civilization's region holds as zones of its own. false gives every region
-- the same share and leaves the other land as the last resort.
local MINOR_PROPORTIONAL = true;
-- The least usable land (2 per tile, 1 for tundra, 0 for snow) that makes a
-- piece of unclaimed land a zone.
local MINOR_OPEN_LAND_MIN = 30;

local function MinorLandWeight(plot)
  local terrain = plot:GetTerrainType();
  if terrain == g_TERRAIN_TYPE_SNOW or terrain == g_TERRAIN_TYPE_SNOW_HILLS then
    return 0;
  elseif terrain == g_TERRAIN_TYPE_TUNDRA or terrain == g_TERRAIN_TYPE_TUNDRA_HILLS then
    return 1;
  end
  return 2;
end

local function ZoneList(zones, field)
  local parts = {};
  for z = 1, #zones do
    parts[z] = tostring(zones[z][field]);
  end
  return table.concat(parts, ",");
end

-- The connected pieces of passable land that isFree accepts, each a list of
-- plot indices, in the order of their lowest plot index.
local function OpenLandPieces(isFree)
  local seen = {};
  local pieces = {};
  for start = 0, Map.GetPlotCount() - 1 do
    if seen[start] == nil and isFree(Map.GetPlotByIndex(start), start) then
      local piece = { start };
      seen[start] = true;
      local head = 1;
      while head <= #piece do
        local plot = Map.GetPlotByIndex(piece[head]);
        head = head + 1;
        for direction = 0, 5 do
          local other = Map.GetAdjacentPlot(plot:GetX(), plot:GetY(), direction);
          if other ~= nil and seen[other:GetIndex()] == nil and isFree(other, other:GetIndex()) then
            seen[other:GetIndex()] = true;
            piece[#piece + 1] = other:GetIndex();
          end
        end
      end
      pieces[#pieces + 1] = piece;
    end
  end
  return pieces;
end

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
    zone.Land = zone.Land + MinorLandWeight(plot);
  end

  for r = 0, (self.iNumMajorCivs or 0) - 1 do
    local plots = regionPlots[r];
    if plots ~= nil then
      local zone = { Index = r, Records = {}, Count = 0, Live = 0, Land = 0, Weight = 1 };
      plan.Zones[#plan.Zones + 1] = zone;
      for n = 1, #plots do
        AddPlot(zone, plots[n]);
      end
    end
  end
  if #plan.Zones == 0 then
    return nil;
  end
  local openZones = 0;
  if MINOR_PROPORTIONAL then
    local total = 0;
    for z = 1, #plan.Zones do
      total = total + plan.Zones[z].Land;
    end
    local average = math.floor(total / #plan.Zones);
    for z = 1, #plan.Zones do
      local land = RoseBetterStarts.RegionsMode == "equal" and average or plan.Zones[z].Land;
      plan.Zones[z].Weight = math.max(land, 1);
    end
    local pieces = OpenLandPieces(function(plot, plotIndex)
      return zoneOf[plotIndex] == nil and plot:IsWater() ~= true and plot:IsImpassable() ~= true;
    end);
    for n = 1, #pieces do
      local piece = pieces[n];
      local land = 0;
      for k = 1, #piece do
        land = land + MinorLandWeight(Map.GetPlotByIndex(piece[k]));
      end
      if land >= MINOR_OPEN_LAND_MIN then
        local zone = { Index = (self.iNumMajorCivs or 0) + openZones, Records = {}, Count = 0, Live = 0, Land = 0, Weight = land, Open = true };
        openZones = openZones + 1;
        plan.Zones[#plan.Zones + 1] = zone;
        for k = 1, #piece do
          AddPlot(zone, piece[k]);
        end
      end
    end
  end
  local outside = { Index = MINOR_OUTSIDE_ZONE, Records = {}, Count = 0, Live = 0, Land = 0, Weight = 1 };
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
    .. (MINOR_PROPORTIONAL and (" open_zones=" .. tostring(openZones) .. " weights=" .. ZoneList(plan.Zones, "Weight")) or "")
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

-- Whether a zone is due its next city-state before another: the larger
-- weight divided by twice the city-states it counts plus one (by cross
-- multiplication, so in integers). With equal weights that is the zone with
-- fewer city-states.
local function MinorDueBefore(weight, count, otherWeight, otherCount)
  return weight * (2 * otherCount + 1) > otherWeight * (2 * count + 1);
end

-- The zone the next city-state goes to: among the zones with a plot at the
-- level or above, the one due first (MinorDueBefore), then the one with the
-- most such plots, then the first in order. Sets each zone's Live count.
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
      if chosen == nil
        or MinorDueBefore(zone.Weight, zone.Count, chosen.Weight, chosen.Count)
        or (live > chosen.Live and not MinorDueBefore(chosen.Weight, chosen.Count, zone.Weight, zone.Count)) then
        chosen = zone;
      end
    end
  end
  return chosen;
end

-- The plots at the level of every other zone that is due a city-state before
-- the chosen one is due another after this: the zones a pick could box in.
-- With equal weights, the zones holding no more city-states than it.
local function MinorZonesAtRisk(plan, chosen, level)
  local groups = {};
  for z = 1, #plan.Zones do
    local zone = plan.Zones[z];
    if zone ~= chosen and MinorDueBefore(zone.Weight, zone.Count, chosen.Weight, chosen.Count + 1) then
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
  local open = 0;
  for z = 1, #plan.Zones do
    if plan.Zones[z].Open == true then
      open = open + plan.Zones[z].Count;
    end
  end
  print(
    "RBS_MINOR_END minors=" .. tostring(self.iNumMinorCivs or 0)
    .. " placed=" .. tostring(plan.Picks)
    .. " counts=" .. ZoneList(plan.Zones, "Count")
    .. " outside=" .. tostring(plan.Outside.Count)
    .. " full=" .. tostring(plan.LevelCounts[MINOR_LEVEL_FULL])
    .. " spaced=" .. tostring(plan.LevelCounts[MINOR_LEVEL_SPACED])
    .. " short=" .. tostring(plan.LevelCounts[0])
    .. " checksum=" .. tostring(checksum)
    .. (MINOR_PROPORTIONAL and (" open=" .. tostring(open)) or "")
  );
end

-- For the parts loaded after this one.
Bias.RoseSetStartMinor = RoseSetStartMinor;
Bias.PrintMinorEnd = PrintMinorEnd;
