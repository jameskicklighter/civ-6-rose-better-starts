-- ===========================================================================
-- Rose Better Starts
-- Helpers every part of the start normalizer uses: the configuration, the
-- checksum, the seed-derived tie-break key and the plots around a start.
-- ===========================================================================

RoseBetterStarts = RoseBetterStarts or {};
RoseBetterStarts.Shared = RoseBetterStarts.Shared or {};
local Shared = RoseBetterStarts.Shared;

local MAX_DISTANCE = 5;
local CHECKSUM_MODULUS = 2147483647;
local MIX_MULTIPLIER = 48271;

local function GetConfigurationValue(configuration, key)
  if configuration == nil or configuration.GetValue == nil then
    return "unknown";
  end

  local value = configuration.GetValue(key);
  if value == nil then
    return "unknown";
  end

  return tostring(value);
end

local function AddChecksum(checksum, value)
  return (checksum * 31 + value) % CHECKSUM_MODULUS;
end

-- Park-Miller style mixing kept below 2^47 so double arithmetic stays exact.
local function Mix(state, value)
  return (state * MIX_MULTIPLIER + value) % CHECKSUM_MODULUS;
end

-- The map seed is part of the shared game configuration, so every multiplayer
-- participant derives the same value. It only breaks ties between equally
-- preferred plots; it never consumes the map generator's random stream.
local function GetMapSeed()
  local value = nil;
  if MapConfiguration ~= nil and MapConfiguration.GetValue ~= nil then
    value = tonumber(MapConfiguration.GetValue("RANDOM_SEED"));
  end
  if value == nil then
    return 0;
  end
  return math.floor(value) % CHECKSUM_MODULUS;
end

-- (a * b) mod CHECKSUM_MODULUS for a, b below 2^31, split so every
-- intermediate stays below 2^53 and remains exact in double arithmetic.
local function MulMod(a, b)
  local high = math.floor(a / 65536);
  local low = a % 65536;
  return ((high * b) % CHECKSUM_MODULUS * 65536 + low * b) % CHECKSUM_MODULUS;
end

-- Squaring rounds make the key non-linear in the plot index, so a different
-- seed reshuffles the candidate order instead of rotating one fixed order.
local function GetTieBreakKey(seed, startIndex, resourceIndex, plotIndex)
  local key = Mix(seed, startIndex + 1);
  key = Mix(key, resourceIndex + 1);
  key = Mix(key, plotIndex + 1);
  key = Mix(MulMod(key, key), plotIndex + 1);
  return Mix(MulMod(key, key), 0);
end

-- The start-bias parts break their own ties the same way.
RoseBetterStarts.GetMapSeed = GetMapSeed;
RoseBetterStarts.GetTieBreakKey = GetTieBreakKey;

-- Plots within MAX_DISTANCE of a start (or from minimum to maximum
-- distance), in ascending plot-index order. The
-- square offset window contains every plot within that hex distance. The
-- lookup range is twice the radius so the engine's own range check can never
-- trim the window (its metric is not documented); GetPlotDistance does the
-- real filtering, and the seen set guards wrapped duplicates.
local function CollectNearbyPlots(startPlot, minimum, maximum)
  minimum = minimum or 0;
  maximum = maximum or MAX_DISTANCE;
  local startIndex = startPlot:GetIndex();
  local startX = startPlot:GetX();
  local startY = startPlot:GetY();
  local nearby = {};
  local seen = {};

  for dy = -maximum, maximum do
    for dx = -maximum, maximum do
      local plot = Map.GetPlotXY(startX, startY, dx, dy, maximum * 2);
      if plot ~= nil then
        local plotIndex = plot:GetIndex();
        if seen[plotIndex] ~= true then
          seen[plotIndex] = true;
          local distance = Map.GetPlotDistance(startIndex, plotIndex);
          if distance >= minimum and distance <= maximum then
            nearby[#nearby + 1] = { Plot = plot, PlotIndex = plotIndex, Distance = distance };
          end
        end
      end
    end
  end

  table.sort(nearby, function(left, right)
    return left.PlotIndex < right.PlotIndex;
  end);
  return nearby;
end

-- A plot at this distance from the start that is farther from every other
-- start (civilizations and city-states, spectators excluded), so the
-- fallback never serves a neighbour first.
local function IsCloserThanOthers(plotIndex, distance, startIndex, ownerStarts)
  for n = 1, #ownerStarts do
    local other = ownerStarts[n];
    if other ~= startIndex and Map.GetPlotDistance(plotIndex, other) <= distance then
      return false;
    end
  end
  return true;
end

-- For the parts loaded after this one.
Shared.MAX_DISTANCE = MAX_DISTANCE;
Shared.CHECKSUM_MODULUS = CHECKSUM_MODULUS;
Shared.GetConfigurationValue = GetConfigurationValue;
Shared.AddChecksum = AddChecksum;
Shared.GetMapSeed = GetMapSeed;
Shared.GetTieBreakKey = GetTieBreakKey;
Shared.CollectNearbyPlots = CollectNearbyPlots;
Shared.IsCloserThanOthers = IsCloserThanOthers;
