-- ===========================================================================
-- Rose Better Starts
-- Deterministic, map-generation-only strategic resource normalization, then
-- a luxury floor and cap around each land start, then desert and river or
-- coastal mountains next to the starts cleared (civilizations whose bias
-- uses them excepted), then bonus resources that
-- raise weak land starts toward the median start, with chop features and,
-- as a last resort, terrain (the terrain balance; on Balanced also trimming
-- strong starts), then food and production each evened toward the median
-- start's by tiles turned from one into the other at the same score.
-- Switched off, the bonus evening aims at the average.
-- ===========================================================================

RoseBetterStarts = RoseBetterStarts or {};

-- Start-bias enforcement for major civilizations (installed by Install below).
include "RBS_StartBias";
-- Equal-area regions on the maps that use them (installed per Create).
include "RBS_EqualRegions";
-- Mountain shaping over the whole map, before the starts (called per Create).
include "RBS_Mountains";

RoseBetterStarts.Shared = RoseBetterStarts.Shared or {};
local Shared = RoseBetterStarts.Shared;

local VERSION = 15;
-- Diagnostic log lines (luxuries per start). Development copies keep them on;
-- a release ships with false. They only print: nothing they compute reaches
-- the map or the fingerprint, so peers with different settings still match.
local RBS_VERBOSE_LOGS = false;

-- The parts, in load order: each takes what it needs from the ones before it
-- through RoseBetterStarts.Shared.
include "RBS_Common";
include "RBS_Spectators";
include "RBS_Strategics";
include "RBS_StartScore";
include "RBS_Luxuries";
include "RBS_TerrainBalance";
include "RBS_TerrainYields";
include "RBS_YieldMix";

local MAX_DISTANCE = Shared.MAX_DISTANCE;
local FALLBACK_DISTANCE = Shared.FALLBACK_DISTANCE;
local FALLBACK_MINOR_DISTANCE = Shared.FALLBACK_MINOR_DISTANCE;
local BONUS_EVENING = Shared.BONUS_EVENING;
local LUXURY_BALANCE = Shared.LUXURY_BALANCE;
local TERRAIN_BALANCE = Shared.TERRAIN_BALANCE;
local TERRAIN_BALANCE_SETTINGS = Shared.TERRAIN_BALANCE_SETTINGS;
local STRATEGIC_RESOURCES = Shared.STRATEGIC_RESOURCES;
local GetConfigurationValue = Shared.GetConfigurationValue;
local AddChecksum = Shared.AddChecksum;
local GetMapSeed = Shared.GetMapSeed;
local CollectNearbyPlots = Shared.CollectNearbyPlots;
local IsSpectator = Shared.IsSpectator;
local AliveSpectators = Shared.AliveSpectators;
local InstallSpectatorFilter = Shared.InstallSpectatorFilter;
local AssignSpectatorStarts = Shared.AssignSpectatorStarts;
local FindExistingResource = Shared.FindExistingResource;
local FindFarResource = Shared.FindFarResource;
local EnsureResource = Shared.EnsureResource;
local EvenBonusResources = Shared.EvenBonusResources;
local BalanceLuxuries = Shared.BalanceLuxuries;
local OriginalFeature = Shared.OriginalFeature;
local ClearDesert = Shared.ClearDesert;
local FlattenMountains = Shared.FlattenMountains;
local BalanceChops = Shared.BalanceChops;
local LogChops = Shared.LogChops;
local EvenBonusToMedian = Shared.EvenBonusToMedian;
local EvenYieldMix = Shared.EvenYieldMix;
local LogLuxuries = Shared.LogLuxuries;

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
          if startsByIndex == nil then
            ownerStarts.Minor[startIndex] = true;
          end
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
  -- Every start's plot index; Minor marks the city-states'.
  local ownerStarts = { Minor = {} };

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

local function PrintFingerprint(starts, skippedOceanStarts, unsatisfiedCount, ownerStarts, luxuryChanges, bonusPlacements, terraformChanges)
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
            if resourcePlot == nil then
              resourcePlot, resourceDistance = FindFarResource(startRecord, resourceRow.Index, ownerStarts, FALLBACK_MINOR_DISTANCE);
            end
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
  local mountainsField = "";
  if RoseBetterStarts.MountainsChecksum ~= nil then
    checksum = AddChecksum(checksum, RoseBetterStarts.MountainsChecksum);
    mountainsField = " mountains=" .. tostring(RoseBetterStarts.MountainsChanged or 0);
  end
  local legendaryField = "";
  if RoseBetterStarts.LegendaryChecksum ~= nil then
    checksum = AddChecksum(checksum, RoseBetterStarts.LegendaryChecksum);
    legendaryField = " legendary=" .. tostring(RoseBetterStarts.LegendaryAdded or 0);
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
  -- Change order, which the terrain balance fixes.
  local terraformField = "";
  if terraformChanges ~= nil then
    for changeNumber = 1, #terraformChanges do
      local change = terraformChanges[changeNumber];
      checksum = AddChecksum(checksum, change.Kind);
      checksum = AddChecksum(checksum, change.PlotIndex + 1);
      checksum = AddChecksum(checksum, change.NewIndex + 1);
    end
    terraformField = " terraform=" .. tostring(#terraformChanges);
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
    .. mountainsField
    .. luxuryField
    .. bonusField
    .. legendaryField
    .. terraformField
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

  -- The terrain balance's clearing and chop steps, where this Start
  -- Position setting's entry is enabled; its yield step replaces the bonus
  -- evening's average below.
  local terraform = nil;
  local settings = nil;
  if RoseBetterStarts.StartConfig ~= nil then
    settings = TERRAIN_BALANCE_SETTINGS[RoseBetterStarts.StartConfig];
  end
  if TERRAIN_BALANCE and settings ~= nil and settings.Enabled == true then
    terraform = { Changes = {}, OriginalFeature = {}, Failed = {}, Settings = settings };
    local okDesert, desertError = pcall(ClearDesert, terraform, starts, reservedStartPlots, ownerStarts, seed);
    if not okDesert then
      print("RBS_DESERT_ERROR changes=" .. tostring(#terraform.Changes) .. " error=" .. tostring(desertError));
    end
    local okMountain, mountainError = pcall(FlattenMountains, terraform, starts, reservedStartPlots, ownerStarts);
    if not okMountain then
      print("RBS_MOUNTAIN_ERROR changes=" .. tostring(#terraform.Changes) .. " error=" .. tostring(mountainError));
    end
    local okChop, chopError = pcall(BalanceChops, terraform, starts, reservedStartPlots, ownerStarts, seed);
    if not okChop then
      print("RBS_CHOP_ERROR changes=" .. tostring(#terraform.Changes) .. " error=" .. tostring(chopError));
    end
  elseif RBS_VERBOSE_LOGS then
    local okChopLog, chopLogError = pcall(LogChops, starts);
    if not okChopLog then
      print("RBS_CHOP_ERROR changes=0 error=" .. tostring(chopLogError));
    end
  end

  local bonusPlacements = nil;
  if BONUS_EVENING then
    bonusPlacements = {};
    local okBonus, bonusError;
    if terraform ~= nil then
      okBonus, bonusError = pcall(EvenBonusToMedian, terraform, starts, reservedStartPlots, ownerStarts, seed, bonusPlacements);
    else
      okBonus, bonusError = pcall(EvenBonusResources, starts, reservedStartPlots, ownerStarts, seed, bonusPlacements);
    end
    if not okBonus then
      print("RBS_BONUS_ERROR added=" .. tostring(#bonusPlacements) .. " error=" .. tostring(bonusError));
    end
  end

  -- The terrain balance's food and production step, once the yield step
  -- has finished every start.
  if terraform ~= nil then
    local okMix, mixError = pcall(EvenYieldMix, terraform, starts, reservedStartPlots, ownerStarts, seed);
    if not okMix then
      print("RBS_MIX_ERROR changes=" .. tostring(#terraform.Changes) .. " error=" .. tostring(mixError));
    end
  end

  if RBS_VERBOSE_LOGS then
    local okLog, logError = pcall(LogLuxuries, starts);
    if not okLog then
      print("RBS_LUXURY_ERROR error=" .. tostring(logError));
    end
  end

  PrintFingerprint(starts, skippedOceanStarts, unsatisfiedCount, ownerStarts, luxuryChanges, bonusPlacements,
    terraform ~= nil and terraform.Changes or nil);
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
    RoseBetterStarts.LegendaryChecksum = nil;
    RoseBetterStarts.LegendaryAdded = nil;
    RoseBetterStarts.LegendaryLuxuryAllowance = nil;
    -- The Start Position setting, read as the stock script reads it
    -- (args.START_CONFIG, Standard when absent); its entry in
    -- TERRAIN_BALANCE_SETTINGS decides whether the terrain balance runs.
    RoseBetterStarts.StartConfig = 2;
    if args ~= nil and args.START_CONFIG ~= nil then
      RoseBetterStarts.StartConfig = args.START_CONFIG;
    end
    -- Before anything reads the land.
    RoseBetterStarts.ShapeMountains(RoseBetterStarts.BaseMapFile);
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
