-- ===========================================================================
-- Rose Better Starts
-- The terrain balance: its settings and tools, the desert and mountain
-- clearing next to the starts, and the chops.
-- ===========================================================================

RoseBetterStarts = RoseBetterStarts or {};
RoseBetterStarts.Shared = RoseBetterStarts.Shared or {};
local Shared = RoseBetterStarts.Shared;

-- From the parts loaded before this one.
local MAX_DISTANCE = Shared.MAX_DISTANCE;
local BONUS_SCORE_RADIUS = Shared.BONUS_SCORE_RADIUS;
local GetTieBreakKey = Shared.GetTieBreakKey;
local IsCloserThanOthers = Shared.IsCloserThanOthers;
local LoadBonusYields = Shared.LoadBonusYields;
local CIV_SCORE_BONUSES = Shared.CIV_SCORE_BONUSES;
local StartScore = Shared.StartScore;
local MedianOf = Shared.MedianOf;
local LandStartsByScore = Shared.LandStartsByScore;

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
--    any mountain keeps all its mountains in this step (RBS_Mountains.lua
--    has shaped the whole map before the starts).
-- In these steps and the ones below, wherever the balance would make a
-- terrain for which the civilization has its own form (CIV_TERRAIN_FORMS:
-- Russia, tundra hills for plains hills, which its ability scores as
-- plains hills), it makes that form instead when the plot touches tundra
-- and its feature and resource are valid on it (CivTerrain), else the
-- plains hills.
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
--    ChopMaxChanges per start; marsh is never added. A civilization with a
--    feature minimum (the start-bias module's CIV_FEATURE_MINIMUM, Vietnam)
--    is filled up to it the same way, with as many changes as that takes,
--    and its band's top is at least that minimum.
-- 2. Yields, in place of the bonus evening's average target: the target is
--    the median score (Target), read on the map as it stands then (on
--    Legendary after its extras). A start below it gets, while below, a
--    bonus resource (at most BonusMax), else woods, rainforest or (on flat
--    desert, at most OasisMax) an oasis within YIELD_CHANGE_DISTANCE, woods
--    and rainforest only while its chops stay at or below the band's top
--    (YieldFeatures), else a terrain swap within
--    YIELD_CHANGE_DISTANCE (TerrainSwaps; TERRAIN_SWAPS: hills stay hills,
--    flat stays flat, and mountains, water, river courses and coastlines
--    never change), at most YieldMaxChanges in all, or YieldFarExtra more
--    for a start at least YieldFarGap below the target before its lift.
--    When none of those is left, up to BonusExtra more bonus resources.
--    With FillWeaker, before each of these changes the score is split into
--    food and production, and whatever raises the lower of the two is tried
--    first, in the same order: a bonus resource, a feature, then (for
--    production only, at most HillsMax) flat grassland or plains raised to
--    hills (HILL_RISES; never on the coast, whose flat plots may be marked
--    as coastal lowlands), then a terrain swap. Only when nothing raises it,
--    or both are equal, does the order above apply to any gain.
--    With Trim, a start more than TrimMargin above it loses up to TrimMax
--    bonus resources TRIM_DISTANCE out (never the last food or production
--    bonus within two tiles), else woods or rainforest there while its
--    chops stay inside the band. A start still more than CapMargin above then
--    goes to the cap, up to CapMax more removals down to TrimMargin, in the
--    first ring too and with chops down to half the band's low end: what
--    makes it rich goes first, its standard tiles (CAP_STANDARD) last and
--    never below the floors, which keep 2 food and 2 production tiles.
--    With CapFlatten, once nothing is left to remove, a hill one or two
--    tiles out becomes flat (HILL_FLATTENS), the second ring first, within
--    the same CapMax and floors, while more than two hills stay there, and
--    never for a civilization in CAP_FLATTEN_KEPT (Inca), a coastal hill
--    or a tile an earlier change touched. Other terrain stays.
-- 3. Food and production (MixMargin; nil is off), after step 2 has finished
--    every start (RBS_YieldMix.lua): the median land start's food and its
--    production are read once, and a start whose food or production lies
--    more than MixMargin from them gets, up to MixMaxChanges
--    (MixFarMaxChanges when one of them lies more than MixFarGap away
--    before the step), tiles turned from its larger yield into the other at
--    the same score: grassland and plains (hills kept, woods kept),
--    floodplains grassland and floodplains plains, rainforest and woods,
--    marsh to woods. Each change must bring
--    the larger gap down and take from a yield above the median's; a tile
--    with 2 food and 2 production keeps both, and the first ring keeps a
--    tile of 3 food and one of 2 production if it had them; the chop
--    count, the relief and the score stay.
-- Start biases come first: nothing removes a feature, swaps a terrain or
-- removes a resource of the civilization's own StartBias rows (the tiers
-- the start-bias module enforces), nor a terrain its ability scores
-- (CIV_SCORE_BONUSES), and the cap flattens no hill of those. Every
-- feature, terrain or trim change lies farther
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
    YieldFarGap = 8, YieldFarExtra = 2,
    FillWeaker = true, HillsMax = 2,
    MixMargin = 5, MixMaxChanges = 8,
    MixFarGap = 15, MixFarMaxChanges = 12,
    Trim = true, TrimMargin = 6, TrimMax = 3, CapMargin = 6, CapMax = 8, CapFlatten = true
  },
  [2] = {
    Enabled = true, Target = "median",
    DesertClear = 5, MountainHills = true,
    Chop = true, ChopRemove = false, ChopTolerance = 3, ChopMaxChanges = 4,
    BonusMax = 3, BonusExtra = 1, YieldFeatures = true, OasisMax = 1, TerrainSwaps = true, YieldMaxChanges = 6,
    YieldFarGap = 8, YieldFarExtra = 2,
    FillWeaker = true, HillsMax = 2,
    MixMargin = 10, MixMaxChanges = 8,
    MixFarGap = 15, MixFarMaxChanges = 12,
    Trim = false, TrimMargin = 6, TrimMax = 3
  },
  [3] = {
    Enabled = true, Target = "median",
    DesertClear = 5, MountainHills = true,
    Chop = true, ChopRemove = false, ChopTolerance = 2, ChopMaxChanges = 4,
    BonusMax = 3, BonusExtra = 1, YieldFeatures = true, OasisMax = 1, TerrainSwaps = true, YieldMaxChanges = 6,
    YieldFarGap = 8, YieldFarExtra = 2,
    FillWeaker = true, HillsMax = 2,
    Trim = false, TrimMargin = 6, TrimMax = 3
  }
};
local CHOP_RADIUS = 3;
local CHOP_MIN_DISTANCE = 2;
local TERRAFORM_ISOLATION = 3;
local CHOP_ADD_KEY_OFFSET = 7000;
local CHOP_REMOVE_KEY_OFFSET = 7500;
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
-- The terrain swaps: each a better terrain of the same relief.
local TERRAIN_SWAPS = {
  { From = "TERRAIN_DESERT",       To = "TERRAIN_PLAINS" },
  { From = "TERRAIN_DESERT_HILLS", To = "TERRAIN_PLAINS_HILLS" },
  { From = "TERRAIN_TUNDRA",       To = "TERRAIN_PLAINS" },
  { From = "TERRAIN_TUNDRA_HILLS", To = "TERRAIN_PLAINS_HILLS" },
  { From = "TERRAIN_SNOW",         To = "TERRAIN_TUNDRA" },
  { From = "TERRAIN_SNOW_HILLS",   To = "TERRAIN_TUNDRA_HILLS" }
};
-- The relief changes (HillsMax): hills give one more production.
local HILL_RISES = {
  { From = "TERRAIN_GRASS",  To = "TERRAIN_GRASS_HILLS" },
  { From = "TERRAIN_PLAINS", To = "TERRAIN_PLAINS_HILLS" }
};
-- The cap's last rung (CapFlatten): hills flattened, one production less.
local HILL_FLATTENS = {
  { From = "TERRAIN_GRASS_HILLS",  To = "TERRAIN_GRASS" },
  { From = "TERRAIN_PLAINS_HILLS", To = "TERRAIN_PLAINS" },
  { From = "TERRAIN_TUNDRA_HILLS", To = "TERRAIN_TUNDRA" },
  { From = "TERRAIN_DESERT_HILLS", To = "TERRAIN_DESERT" }
};
-- Civilizations whose hills the cap never flattens: Inca's terrace farms
-- need hills (Ethiopia, Greece, Korea and Maya keep theirs through their
-- bias rows).
local CAP_FLATTEN_KEPT = { CIVILIZATION_INCA = true };
-- The terrain a civilization gets wherever the balance would make another
-- next to its start (CivTerrain). Russia gets tundra hills for plains
-- hills: its ability gives tundra one more production (CIV_SCORE_BONUSES),
-- so they have the same food and production as plains hills, and the
-- faith besides; hills are mostly mined. Flat plains stay plains: tundra
-- takes no farm, so flat tundra would lose the farm plains can have.
-- Canada has no entry: its tundra food needs a farm and counts on three
-- tiles only.
local CIV_TERRAIN_FORMS = {
  CIVILIZATION_RUSSIA = { TERRAIN_PLAINS_HILLS = "TERRAIN_TUNDRA_HILLS" }
};
-- A form of that kind is made only next to terrain of its own climate, so no
-- tile of it stands alone; one made earlier counts for the next.
local CIV_FORM_NEIGHBOURS = {
  TERRAIN_TUNDRA_HILLS = { "TERRAIN_TUNDRA", "TERRAIN_TUNDRA_HILLS", "TERRAIN_TUNDRA_MOUNTAIN" }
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
  chop_add = 1, chop_remove = 2, yield_feature = 3, terrain = 4, trim_resource = 5, trim_feature = 6, cap_resource = 9, cap_feature = 10,
  desert_clear = 7, mountain_hill = 8, hills = 11, mix_terrain = 12, mix_feature = 13, mix_flood = 14, cap_flatten = 15
};

-- ---------------------------------------------------------------------------
-- Terrain balance (the settings enabled in TERRAIN_BALANCE_SETTINGS).
-- ---------------------------------------------------------------------------

-- The tables the terrain balance reads, loaded once per step. Chop is nil
-- when Feature_Removes is missing (then nothing counts as a chop feature),
-- ValidTerrains nil when Feature_ValidTerrains is missing (then no plot with
-- a feature has its terrain swapped). Food and Production are the bonus
-- yields per resource index, for the trim's food and production guard.
-- FlatTo is each hills terrain's flat one (HILL_FLATTENS), Hills every
-- hills terrain.
local function LoadTerraformData()
  local data = {
    Chop = nil, ChopRank = {}, Forest = nil, Jungle = nil, Oasis = nil, JungleTerrain = {}, ValidTerrains = nil, SwapTo = {}, HillsTo = {},
    FlatTo = {}, Hills = {},
    TerrainName = {}, FeatureName = {}, ResourceName = {}, Bonus = {}, Food = {}, Production = {}
  };
  for row in GameInfo.Terrains() do
    data.TerrainName[row.Index] = row.TerrainType;
    if string.sub(row.TerrainType, -6) == "_HILLS" then
      data.Hills[row.Index] = true;
    end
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
  for riseNumber = 1, #HILL_RISES do
    local from = GameInfo.Terrains[HILL_RISES[riseNumber].From];
    local to = GameInfo.Terrains[HILL_RISES[riseNumber].To];
    if from ~= nil and to ~= nil then
      data.HillsTo[from.Index] = to.Index;
    end
  end
  for flattenNumber = 1, #HILL_FLATTENS do
    local from = GameInfo.Terrains[HILL_FLATTENS[flattenNumber].From];
    local to = GameInfo.Terrains[HILL_FLATTENS[flattenNumber].To];
    if from ~= nil and to ~= nil then
      data.FlatTo[from.Index] = to.Index;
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
  chop_add = "f", chop_remove = "f", yield_feature = "f", trim_feature = "f", cap_feature = "f",
  terrain = "t", hills = "t", desert_clear = "t", mountain_hill = "t", trim_resource = "r", cap_resource = "r",
  mix_terrain = "t", mix_feature = "f", mix_flood = "t", cap_flatten = "t"
};

local function TerraformRefused(state, kind, plotIndex)
  return state.Failed[TERRAFORM_LAYERS[kind] .. ":" .. tostring(plotIndex)] == true;
end

-- Logs a change and appends it to state.Changes as { Kind, PlotIndex,
-- NewIndex } (the kind's code and the new type index, -1 for a removal).
-- Rainforest that turned grassland into plains also appends that terrain
-- change (the terrain kind's code) and logs terrain=from>to. The plot goes
-- into state.ChangedPlots, which the cap's flattening reads.
local function RecordTerraform(state, startRecord, kind, pick, fromName, toName, gain, newIndex, terrainNames)
  if state.ChangedPlots == nil then
    state.ChangedPlots = {};
  end
  state.ChangedPlots[pick.PlotIndex] = true;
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

-- The start's civilization type name, or nil.
local function StartCivType(startRecord)
  if PlayerConfigurations == nil or PlayerConfigurations[startRecord.PlayerID] == nil then
    return nil;
  end
  return PlayerConfigurations[startRecord.PlayerID]:GetCivilizationTypeName();
end

-- The start's CIV_TERRAIN_FORMS by terrain index (each form's terrain index
-- and the set of terrains it must touch, nil for any), or false; cached on
-- the start record.
local function CivTerrainForms(startRecord)
  if startRecord.TerrainForms ~= nil then
    return startRecord.TerrainForms;
  end
  local forms = false;
  local civType = StartCivType(startRecord);
  local names = (civType ~= nil) and CIV_TERRAIN_FORMS[civType] or nil;
  if names ~= nil then
    forms = {};
    for fromType, toType in pairs(names) do
      local from = GameInfo.Terrains[fromType];
      local to = GameInfo.Terrains[toType];
      if from ~= nil and to ~= nil then
        local nextTo = nil;
        if CIV_FORM_NEIGHBOURS[toType] ~= nil then
          nextTo = {};
          for n = 1, #CIV_FORM_NEIGHBOURS[toType] do
            local row = GameInfo.Terrains[CIV_FORM_NEIGHBOURS[toType][n]];
            if row ~= nil then
              nextTo[row.Index] = true;
            end
          end
        end
        forms[from.Index] = { Terrain = to.Index, NextTo = nextTo };
      end
    end
  end
  startRecord.TerrainForms = forms;
  return forms;
end

-- Whether a plot has a neighbour with one of the terrains (nil: any).
local function TouchesTerrain(plot, terrains)
  if terrains == nil then
    return true;
  end
  for direction = 0, 5 do
    local other = Map.GetAdjacentPlot(plot:GetX(), plot:GetY(), direction);
    if other ~= nil and terrains[other:GetTerrainType()] == true then
      return true;
    end
  end
  return false;
end

-- The terrain to set on a plot where the balance would set terrainIndex:
-- the civilization's own form of it (CIV_TERRAIN_FORMS) when the plot
-- touches terrain of that climate (CIV_FORM_NEIGHBOURS), the plot's
-- feature is valid there (Feature_ValidTerrains; without that table, only a
-- plot with no feature) and its resource may sit there (ResourceKept), else
-- terrainIndex itself.
local function CivTerrain(startRecord, plot, terrainIndex, data, resourceTerrains)
  local forms = CivTerrainForms(startRecord);
  local entry = forms and forms[terrainIndex] or nil;
  if entry == nil or not TouchesTerrain(plot, entry.NextTo) then
    return terrainIndex;
  end
  local form = entry.Terrain;
  local featureIndex = plot:GetFeatureType();
  if featureIndex ~= nil and featureIndex >= 0
    and (data.ValidTerrains == nil or data.ValidTerrains[featureIndex] == nil
      or data.ValidTerrains[featureIndex][form] ~= true) then
    return terrainIndex;
  end
  if not ResourceKept(plot, form, resourceTerrains) then
    return terrainIndex;
  end
  return form;
end

-- Whether the cap keeps every hill of the start (CAP_FLATTEN_KEPT).
local function CapFlattenKept(startRecord)
  local civType = StartCivType(startRecord);
  return civType ~= nil and CAP_FLATTEN_KEPT[civType] == true;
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
            newTerrain = CivTerrain(startRecord, plot, newTerrain, data, resourceTerrains);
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
          newTerrain = CivTerrain(startRecord, plot, newTerrain, data, resourceTerrains);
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

-- The chop count a civilization's start is filled up to whatever the band:
-- its feature minimum from the start-bias module, else 0.
local function CivChopFloor(startRecord)
  local minimums = RoseBetterStarts.Bias ~= nil and RoseBetterStarts.Bias.CIV_FEATURE_MINIMUM or nil;
  if minimums == nil or PlayerConfigurations == nil or PlayerConfigurations[startRecord.PlayerID] == nil then
    return 0;
  end
  return minimums[PlayerConfigurations[startRecord.PlayerID]:GetCivilizationTypeName()] or 0;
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
    local count = counts[landNumber];
    local civFloor = CivChopFloor(startRecord);
    local startLow = math.max(low, civFloor);
    local startHigh = math.max(high, civFloor);
    local maxChanges = settings.ChopMaxChanges;
    if civFloor > 0 then
      maxChanges = math.max(maxChanges, startLow - count);
    end
    startRecord.ChopLow = low;
    startRecord.ChopHigh = startHigh;
    local protection = BiasProtection(startRecord);
    local added = 0;
    local removed = 0;

    while count < startLow and added + removed < maxChanges do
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

    while settings.ChopRemove and weak[startRecord] ~= true and count > startHigh and added + removed < maxChanges do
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
    if count > startHigh and not settings.ChopRemove then
      status = "above";
    elseif count > startHigh and weak[startRecord] == true then
      status = "weak";
    elseif count < startLow or count > startHigh then
      status = (added + removed >= maxChanges) and "cap" or "no_plot";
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
      .. ((civFloor > 0) and (" floor=" .. tostring(civFloor)) or "")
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

-- For the parts loaded after this one.
Shared.TERRAIN_BALANCE = TERRAIN_BALANCE;
Shared.TERRAIN_BALANCE_SETTINGS = TERRAIN_BALANCE_SETTINGS;
Shared.TERRAFORM_ISOLATION = TERRAFORM_ISOLATION;
Shared.LoadTerraformData = LoadTerraformData;
Shared.TypeName = TypeName;
Shared.BiasProtection = BiasProtection;
Shared.ChopCount = ChopCount;
Shared.OriginalFeature = OriginalFeature;
Shared.NextToOriginalFeature = NextToOriginalFeature;
Shared.NextToFeature = NextToFeature;
Shared.OpenTerraformPlot = OpenTerraformPlot;
Shared.JungleTerrainFor = JungleTerrainFor;
Shared.ChangeFeature = ChangeFeature;
Shared.ChangeTerrain = ChangeTerrain;
Shared.AddFeature = AddFeature;
Shared.TerraformRefused = TerraformRefused;
Shared.RecordTerraform = RecordTerraform;
Shared.RecordTerraformFailure = RecordTerraformFailure;
Shared.LoadResourceTerrains = LoadResourceTerrains;
Shared.ResourceKept = ResourceKept;
Shared.CivTerrain = CivTerrain;
Shared.CapFlattenKept = CapFlattenKept;
Shared.ClearDesert = ClearDesert;
Shared.FlattenMountains = FlattenMountains;
Shared.YieldTarget = YieldTarget;
Shared.BalanceChops = BalanceChops;
Shared.LogChops = LogChops;
