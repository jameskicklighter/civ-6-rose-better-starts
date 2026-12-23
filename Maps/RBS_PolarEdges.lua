-- ===========================================================================
-- Rose Better Starts
-- Even polar edges on Pangaea: no land in the map's top and bottom rows,
-- and ice on all of their water. Included by RBS_Pangaea.lua after the
-- stock script and RBS_LargerPangaea.lua, so it works on the land of either.
-- ===========================================================================
--
-- The stock ice script leaves edge water next to land mostly bare, which
-- shows as a strip of coast between the continent and the edge. Here the
-- land in both rows becomes water before any terrain exists, and what the
-- stock ice left bare in them gets ice right after it, before reefs,
-- resources and starts are placed. The added ice is the kind that melts as
-- the sea rises, spread over the climate phases in the stock shares. Rows
-- further in are left to the stock scripts. Nothing here draws from the
-- random stream, but the stock steps after the land make a few more or
-- fewer draws, so a seed gives another map than without this file, the same
-- one for every player.

RoseBetterStarts = RoseBetterStarts or {};

-- A step that shares no factor with the percentages below, so neighbouring
-- tiles fall in different climate phases.
local PHASE_STEP = 37;

local BaseGeneratePlotTypes = GeneratePlotTypes;
local BaseAddIceToMap = FeatureGenerator ~= nil and FeatureGenerator.AddIceToMap or nil;

function GeneratePlotTypes(world_age)
  local plotTypes = BaseGeneratePlotTypes(world_age);
  local width, height = Map.GetGridSize();
  local cleared = 0;
  for _, y in ipairs({ 0, height - 1 }) do
    for x = 0, width - 1 do
      local index = y * width + x;
      if plotTypes[index] ~= g_PLOT_TYPE_OCEAN then
        plotTypes[index] = g_PLOT_TYPE_OCEAN;
        cleared = cleared + 1;
      end
    end
  end
  print("RBS_POLAR_LAND cleared=" .. tostring(cleared));
  return plotTypes;
end

-- The sea level events in database order, as the stock ice script reads
-- them: each with the percentage of the ice gone once it has happened.
local function MeltPhases()
  local phases = {};
  if GameInfo.RandomEvents ~= nil then
    for row in GameInfo.RandomEvents() do
      if row.EffectOperatorType == "SEA_LEVEL" then
        phases[#phases + 1] = { Event = row.Index, IceLoss = row.IceLoss };
      end
    end
  end
  return phases;
end

local function FillEdgeIce()
  local phases = MeltPhases();
  local meltPercent = #phases > 0 and phases[#phases].IceLoss or 0;
  if meltPercent <= 0 or TerrainBuilder.AddIce == nil then
    print("RBS_POLAR_ICE added=0 reason=NO_CLIMATE");
    return;
  end
  local width, height = Map.GetGridSize();
  local added = 0;
  local bare = 0;
  local checksum = 0;
  for _, y in ipairs({ 0, height - 1 }) do
    for x = 0, width - 1 do
      local index = y * width + x;
      local plot = Map.GetPlotByIndex(index);
      if plot ~= nil and plot:IsWater() and plot:GetFeatureType() ~= g_FEATURE_ICE then
        if TerrainBuilder.CanHaveFeature(plot, g_FEATURE_ICE) then
          local share = (added * PHASE_STEP) % meltPercent;
          local number = 1;
          while phases[number].IceLoss <= share do
            number = number + 1;
          end
          TerrainBuilder.SetFeatureType(plot, g_FEATURE_ICE);
          TerrainBuilder.AddIce(plot:GetIndex(), phases[number].Event);
          added = added + 1;
          checksum = (checksum * 31 + index * 8 + number) % 1000003;
        else
          bare = bare + 1;
        end
      end
    end
  end
  print("RBS_POLAR_ICE added=" .. tostring(added) .. " bare=" .. tostring(bare)
    .. " checksum=" .. tostring(checksum));
end

if BaseAddIceToMap ~= nil then
  function FeatureGenerator:AddIceToMap()
    BaseAddIceToMap(self);
    FillEdgeIce();
  end
end
