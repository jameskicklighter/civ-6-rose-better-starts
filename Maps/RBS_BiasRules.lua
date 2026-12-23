-- ===========================================================================
-- Rose Better Starts
-- Each civilization's start bias rows as groups and tiers, and what a plot
-- must have to satisfy them and the stock start checks.
-- ===========================================================================

RoseBetterStarts = RoseBetterStarts or {};
RoseBetterStarts.Bias = RoseBetterStarts.Bias or {};
local Bias = RoseBetterStarts.Bias;

-- Tiers 1 and 2 are always required, all of them together; tier 3 only when
-- it is the civilization's strongest tier; tiers 4 and 5 never.
local ALWAYS_REQUIRED_MAX_TIER = 2;
local STRONGEST_REQUIRED_MAX_TIER = 3;
-- Among plots that meet the enforced tiers, a preference may choose any plot
-- whose fertility is within this share of the best such plot's fertility.
local PREFERENCE_BAND_PERCENT = 15;
local TERRAIN_RANGE = 3;
local RESOURCE_RANGE = 2;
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
-- A feature bias needs FEATURE_MINIMUM matching tiles within range; a
-- civilization listed here first asks for this many (its strict profile)
-- and falls back to the standard rule as above. Vietnam builds its
-- specialty districts only on rainforest, marsh and woods. The terrain
-- balance reads the same value as the floor its chop step fills up to.
local CIV_FEATURE_MINIMUM = {
  CIVILIZATION_VIETNAM = 10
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

local TIER_WEIGHT_BASE = 6;
local SCORE_SCALE = 1000;
local CHECKSUM_MODULUS = 2147483647;

local COAST_TERRAIN = "TERRAIN_COAST";
local RARE_FEATURES = {
  FEATURE_GEOTHERMAL_FISSURE = true,
  FEATURE_VOLCANO = true
};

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
Bias.SeaSizes = nil;
local EffectiveSeaMinimum = 0;

local function SeaSizeAt(plotIndex)
  if Bias.SeaSizes == nil then
    Bias.SeaSizes = {};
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
          Bias.SeaSizes[body[n]] = #body;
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
  return Bias.SeaSizes[plotIndex] or 0;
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
  -- passable terrain groups and the raised minimum on the common feature
  -- groups, tried before the standard profile; Base points back to the
  -- standard one for the fallback. Built last so the copy carries the tile
  -- bonus, the desert limit and the edge rows.
  local strictCivs = {};
  local strictSeen = {};
  for _, minimums in ipairs({ CIV_TERRAIN_ADJACENT_MINIMUM, CIV_FEATURE_MINIMUM }) do
    for civType, _ in pairs(minimums) do
      if strictSeen[civType] ~= true then
        strictSeen[civType] = true;
        strictCivs[#strictCivs + 1] = civType;
      end
    end
  end
  table.sort(strictCivs);
  for n = 1, #strictCivs do
    local civType = strictCivs[n];
    local profile = profiles[civType];
    local adjacentMinimum = CIV_TERRAIN_ADJACENT_MINIMUM[civType];
    local featureMinimum = CIV_FEATURE_MINIMUM[civType];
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
          if adjacentMinimum ~= nil and copy.Kind == "TERRAIN" and copy.Passable
            and copy.AdjacentMinimum < adjacentMinimum then
            copy.AdjacentMinimum = adjacentMinimum;
            raised = true;
          end
          if featureMinimum ~= nil and copy.Kind == "FEATURE" and not copy.Rare
            and copy.Minimum < featureMinimum then
            copy.Minimum = featureMinimum;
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
Bias.StockStartRows = { Min = 0, Max = 0 };

-- Whether a plot's row is open to a civilization with this edge percent.
local function EdgeRowsAllowed(y, percent)
  local _, gridHeight = Map.GetGridSize();
  return RowsAllowed(y, gridHeight, math.min(Bias.StockStartRows.Min, percent), math.min(Bias.StockStartRows.Max, percent));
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
Bias.NaturalWonderPlots = nil;

-- Whether this generation is a Balanced start (set when the regions are
-- planned; read by the placed line).
Bias.BalancedStart = false;

-- Whether a plot lies within the Balanced natural wonder distance (always
-- false on other starts). self may be nil (the log): BalancedStart decides.
local function NearNaturalWonder(self, plot)
  local balanced = Bias.BalancedStart;
  if self ~= nil then
    balanced = (self.uiStartConfig == 1);
  end
  if not balanced or BALANCED_NATURAL_WONDER_DISTANCE <= 0 then
    return false;
  end
  if Bias.NaturalWonderPlots == nil then
    Bias.NaturalWonderPlots = {};
    for plotIndex = 0, Map.GetPlotCount() - 1 do
      local other = Map.GetPlotByIndex(plotIndex);
      if other ~= nil and other:IsNaturalWonder() then
        Bias.NaturalWonderPlots[#Bias.NaturalWonderPlots + 1] = plotIndex;
      end
    end
  end
  local plotIndex = plot:GetIndex();
  for n = 1, #Bias.NaturalWonderPlots do
    if Map.GetPlotDistance(plotIndex, Bias.NaturalWonderPlots[n]) <= BALANCED_NATURAL_WONDER_DISTANCE then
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

-- For the parts loaded after this one.
Bias.ALWAYS_REQUIRED_MAX_TIER = ALWAYS_REQUIRED_MAX_TIER;
Bias.STRONGEST_REQUIRED_MAX_TIER = STRONGEST_REQUIRED_MAX_TIER;
Bias.PREFERENCE_BAND_PERCENT = PREFERENCE_BAND_PERCENT;
Bias.TERRAIN_RANGE = TERRAIN_RANGE;
Bias.CIV_FEATURE_MINIMUM = CIV_FEATURE_MINIMUM;
Bias.AddChecksum = AddChecksum;
Bias.YesNo = YesNo;
Bias.AdjacentSeaSize = AdjacentSeaSize;
Bias.CollectWithin = CollectWithin;
Bias.TierLabel = TierLabel;
Bias.LoadBiasProfiles = LoadBiasProfiles;
Bias.EvaluatePlot = EvaluatePlot;
Bias.TiersMet = TiersMet;
Bias.TierListLabel = TierListLabel;
Bias.InBand = InBand;
Bias.EdgeRowsAllowed = EdgeRowsAllowed;
Bias.ValidAdjacentDetail = ValidAdjacentDetail;
Bias.NearNaturalWonder = NearNaturalWonder;
Bias.CheckPlot = CheckPlot;
Bias.MajorBufferLimit = MajorBufferLimit;
Bias.FarFromPlaced = FarFromPlaced;
