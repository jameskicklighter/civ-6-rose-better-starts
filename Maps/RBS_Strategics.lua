-- ===========================================================================
-- Rose Better Starts
-- The strategic resources every land start gets: within MAX_DISTANCE, else
-- in the fallback rings.
-- ===========================================================================

RoseBetterStarts = RoseBetterStarts or {};
RoseBetterStarts.Shared = RoseBetterStarts.Shared or {};
local Shared = RoseBetterStarts.Shared;

-- From the parts loaded before this one.
local MAX_DISTANCE = Shared.MAX_DISTANCE;
local CHECKSUM_MODULUS = Shared.CHECKSUM_MODULUS;
local GetTieBreakKey = Shared.GetTieBreakKey;
local CollectNearbyPlots = Shared.CollectNearbyPlots;

-- When no copy or legal plot lies within MAX_DISTANCE, rings
-- MAX_DISTANCE + 1 to FALLBACK_DISTANCE are searched, nearest ring first,
-- for a plot closer to this start than to any other start.
local FALLBACK_DISTANCE = 10;
-- When those rings have nothing either, they are searched once more with
-- city-states blocking only the plots within this distance of them, the land
-- they can own early. Civilizations block as before.
local FALLBACK_MINOR_DISTANCE = 3;

local STRATEGIC_RESOURCES = {
  { Type = "RESOURCE_HORSES",  PreferredRings = { 2, 3, 4, 5, 1 } },
  { Type = "RESOURCE_IRON",    PreferredRings = { 2, 3, 4, 5, 1 } },
  { Type = "RESOURCE_NITER",   PreferredRings = { 4, 5, 3, 2, 1 } },
  { Type = "RESOURCE_COAL",    PreferredRings = { 4, 5, 3, 2, 1 } },
  -- Oil may fall back to a Coast tile (sea or lake) when no land tile qualifies.
  { Type = "RESOURCE_OIL",     PreferredRings = { 4, 5, 3, 2, 1 }, OffshoreFallback = true },
  { Type = "RESOURCE_ALUMINUM", PreferredRings = { 4, 5, 3, 2, 1 } },
  { Type = "RESOURCE_URANIUM", PreferredRings = { 4, 5, 3, 2, 1 } }
};

local function GetRingRank(resourceDefinition, distance)
  for rank = 1, #resourceDefinition.PreferredRings do
    if resourceDefinition.PreferredRings[rank] == distance then
      return rank;
    end
  end

  return MAX_DISTANCE + 1;
end

-- Nearest existing copy; ties keep the lowest plot index (nearby is sorted).
local function FindExistingResource(nearby, resourceIndex)
  local nearestPlot = nil;
  local nearestDistance = MAX_DISTANCE + 1;

  for nearbyNumber = 1, #nearby do
    local entry = nearby[nearbyNumber];
    local plot = entry.Plot;
    if entry.Distance < nearestDistance
      and plot:GetResourceCount() > 0
      and plot:GetResourceType() == resourceIndex then
      nearestPlot = plot;
      nearestDistance = entry.Distance;
    end
  end

  return nearestPlot, nearestDistance;
end

-- Best legal plot by preferred ring. Plots in the same ring are ordered by a
-- seed-derived key so placements scatter around the start instead of always
-- taking the lowest plot index; plot index settles any remaining tie.
-- Land search takes land plots only. The offshore search takes water plots
-- only and skips ring 1, the tiles next to the future capital. Lakes are
-- allowed: base generation places Oil on any legal Coast tile, lakes included,
-- and Offshore Oil Rigs can be built there.
local function FindPlacementPlot(startRecord, resourceDefinition, resourceIndex, resourceHash, reservedStartPlots, seed, offshore)
  local bestPlot = nil;
  local bestDistance = -1;
  local bestRank = MAX_DISTANCE + 1;
  local bestKey = CHECKSUM_MODULUS;
  local bestPlotIndex = -1;
  local nearby = startRecord.Nearby;
  local minimumDistance = offshore and 2 or 1;

  for nearbyNumber = 1, #nearby do
    local entry = nearby[nearbyNumber];
    local distance = entry.Distance;
    local plotIndex = entry.PlotIndex;
    if distance >= minimumDistance and reservedStartPlots[plotIndex] ~= true then
      local rank = GetRingRank(resourceDefinition, distance);
      if rank <= bestRank then
        local key = GetTieBreakKey(seed, startRecord.PlotIndex, resourceIndex, plotIndex);
        local better = rank < bestRank
          or key < bestKey
          or (key == bestKey and plotIndex < bestPlotIndex);
        local plot = entry.Plot;
        local water = plot:IsWater();
        if better
          and water == offshore
          and not plot:IsImpassable()
          and not plot:IsNaturalWonder()
          and plot:GetResourceCount() == 0
          and ResourceBuilder.CanHaveResource(plot, resourceHash) then
          bestPlot = plot;
          bestDistance = distance;
          bestRank = rank;
          bestKey = key;
          bestPlotIndex = plotIndex;
        end
      end
    end
  end

  return bestPlot, bestDistance;
end

-- Rings MAX_DISTANCE + 1 to FALLBACK_DISTANCE of a start, collected on first
-- use.
local function FarPlots(startRecord)
  if startRecord.Far == nil then
    startRecord.Far = CollectNearbyPlots(startRecord.Plot, MAX_DISTANCE + 1, FALLBACK_DISTANCE);
  end
  return startRecord.Far;
end

-- The ownership rule of the fallback rings: closer to this start than to
-- every other; with minorDistance, a city-state start only turns down the
-- plots within that distance of it.
local function IsFallbackOwner(plotIndex, distance, startIndex, ownerStarts, minorDistance)
  for n = 1, #ownerStarts do
    local other = ownerStarts[n];
    local reach = distance;
    if minorDistance ~= nil and ownerStarts.Minor[other] == true then
      reach = minorDistance;
    end
    if other ~= startIndex and Map.GetPlotDistance(plotIndex, other) <= reach then
      return false;
    end
  end
  return true;
end

-- Nearest existing copy in the fallback rings that is closer to this start
-- than to any other; ties keep the lowest plot index.
local function FindFarResource(startRecord, resourceIndex, ownerStarts, minorDistance)
  local far = FarPlots(startRecord);
  local nearestPlot = nil;
  local nearestDistance = FALLBACK_DISTANCE + 1;

  for n = 1, #far do
    local entry = far[n];
    local plot = entry.Plot;
    if entry.Distance < nearestDistance
      and plot:GetResourceCount() > 0
      and plot:GetResourceType() == resourceIndex
      and IsFallbackOwner(entry.PlotIndex, entry.Distance, startRecord.PlotIndex, ownerStarts, minorDistance) then
      nearestPlot = plot;
      nearestDistance = entry.Distance;
    end
  end

  return nearestPlot, nearestDistance;
end

-- Fallback placement: the same legality as FindPlacementPlot, in the
-- fallback rings, nearest ring first, then the seed-derived key, then plot
-- index; only plots closer to this start than to any other.
local function FindFallbackPlot(startRecord, resourceIndex, resourceHash, reservedStartPlots, seed, offshore, ownerStarts, minorDistance)
  local far = FarPlots(startRecord);
  local bestPlot = nil;
  local bestDistance = FALLBACK_DISTANCE + 1;
  local bestKey = CHECKSUM_MODULUS;
  local bestPlotIndex = -1;

  for n = 1, #far do
    local entry = far[n];
    local distance = entry.Distance;
    local plotIndex = entry.PlotIndex;
    if distance <= bestDistance and reservedStartPlots[plotIndex] ~= true then
      local key = GetTieBreakKey(seed, startRecord.PlotIndex, resourceIndex, plotIndex);
      local better = distance < bestDistance
        or key < bestKey
        or (key == bestKey and plotIndex < bestPlotIndex);
      local plot = entry.Plot;
      if better
        and plot:IsWater() == offshore
        and not plot:IsImpassable()
        and not plot:IsNaturalWonder()
        and plot:GetResourceCount() == 0
        and ResourceBuilder.CanHaveResource(plot, resourceHash)
        and IsFallbackOwner(plotIndex, distance, startRecord.PlotIndex, ownerStarts, minorDistance) then
        bestPlot = plot;
        bestDistance = distance;
        bestKey = key;
        bestPlotIndex = plotIndex;
      end
    end
  end

  return bestPlot, bestDistance;
end

-- For the log only: plots in the fallback rings that hold this resource or
-- could take it (land, and Coast for Oil) but that the ownership rule turned
-- down in both searches.
local function CountCloserToOther(startRecord, resourceDefinition, resourceIndex, resourceHash, reservedStartPlots, ownerStarts)
  local far = FarPlots(startRecord);
  local count = 0;
  for n = 1, #far do
    local entry = far[n];
    local plot = entry.Plot;
    local holds = plot:GetResourceCount() > 0 and plot:GetResourceType() == resourceIndex;
    local legal = reservedStartPlots[entry.PlotIndex] ~= true
      and (not plot:IsWater() or resourceDefinition.OffshoreFallback == true)
      and not plot:IsImpassable()
      and not plot:IsNaturalWonder()
      and plot:GetResourceCount() == 0
      and ResourceBuilder.CanHaveResource(plot, resourceHash);
    if (holds or legal)
      and not IsFallbackOwner(entry.PlotIndex, entry.Distance, startRecord.PlotIndex, ownerStarts, FALLBACK_MINOR_DISTANCE) then
      count = count + 1;
    end
  end
  return count;
end

-- Plot:GetResourceType returns a database index, while ResourceBuilder's
-- placement functions use the resource type hash.
local function EnsureResource(startRecord, resourceDefinition, resourceIndex, resourceHash, reservedStartPlots, seed, ownerStarts)
  local existingPlot, existingDistance = FindExistingResource(startRecord.Nearby, resourceIndex);
  if existingPlot ~= nil then
    print(
      "RBS_RESOURCE player=" .. tostring(startRecord.PlayerID)
      .. " start=" .. tostring(startRecord.PlotIndex)
      .. " resource=" .. resourceDefinition.Type
      .. " status=EXISTING"
      .. " plot=" .. tostring(existingPlot:GetIndex())
      .. " distance=" .. tostring(existingDistance)
    );
    return true;
  end

  local placementPlot, placementDistance = FindPlacementPlot(
    startRecord,
    resourceDefinition,
    resourceIndex,
    resourceHash,
    reservedStartPlots,
    seed,
    false
  );
  local placedStatus = "PLACED";
  local unsatisfiedReason = "NO_LEGAL_LAND_PLOT_WITHIN_5";

  if placementPlot == nil and resourceDefinition.OffshoreFallback then
    placementPlot, placementDistance = FindPlacementPlot(
      startRecord,
      resourceDefinition,
      resourceIndex,
      resourceHash,
      reservedStartPlots,
      seed,
      true
    );
    placedStatus = "PLACED_OFFSHORE";
    unsatisfiedReason = "NO_LEGAL_LAND_OR_OFFSHORE_PLOT_WITHIN_5";
  end

  -- The fallback rings, first by the full ownership rule, then past the
  -- city-states.
  local pastMinor = "";
  for search = 1, 2 do
    if placementPlot ~= nil then
      break;
    end
    local minorDistance = nil;
    if search == 2 then
      minorDistance = FALLBACK_MINOR_DISTANCE;
      pastMinor = " past_city_state=yes";
    end
    local farPlot, farDistance = FindFarResource(startRecord, resourceIndex, ownerStarts, minorDistance);
    if farPlot ~= nil then
      print(
        "RBS_RESOURCE player=" .. tostring(startRecord.PlayerID)
        .. " start=" .. tostring(startRecord.PlotIndex)
        .. " resource=" .. resourceDefinition.Type
        .. " status=EXISTING_FAR"
        .. " plot=" .. tostring(farPlot:GetIndex())
        .. " distance=" .. tostring(farDistance)
        .. pastMinor
      );
      return true;
    end
    placementPlot, placementDistance = FindFallbackPlot(
      startRecord, resourceIndex, resourceHash, reservedStartPlots, seed, false, ownerStarts, minorDistance);
    placedStatus = "PLACED_FAR";
    unsatisfiedReason = "NO_LEGAL_LAND_PLOT_WITHIN_" .. tostring(FALLBACK_DISTANCE);
    if placementPlot == nil and resourceDefinition.OffshoreFallback then
      placementPlot, placementDistance = FindFallbackPlot(
        startRecord, resourceIndex, resourceHash, reservedStartPlots, seed, true, ownerStarts, minorDistance);
      placedStatus = "PLACED_OFFSHORE_FAR";
      unsatisfiedReason = "NO_LEGAL_LAND_OR_OFFSHORE_PLOT_WITHIN_" .. tostring(FALLBACK_DISTANCE);
    end
  end

  if placementPlot == nil then
    print(
      "RBS_UNSATISFIED player=" .. tostring(startRecord.PlayerID)
      .. " start=" .. tostring(startRecord.PlotIndex)
      .. " resource=" .. resourceDefinition.Type
      .. " reason=" .. unsatisfiedReason
      .. " closer_to_other=" .. tostring(CountCloserToOther(startRecord, resourceDefinition, resourceIndex, resourceHash, reservedStartPlots, ownerStarts))
    );
    return false;
  end

  ResourceBuilder.SetResourceType(placementPlot, resourceHash, 1);
  local placedResourceIndex = placementPlot:GetResourceType();
  if placedResourceIndex ~= resourceIndex then
    print(
      "RBS_UNSATISFIED player=" .. tostring(startRecord.PlayerID)
      .. " start=" .. tostring(startRecord.PlotIndex)
      .. " resource=" .. resourceDefinition.Type
      .. " reason=SET_RESOURCE_FAILED"
      .. " expected_index=" .. tostring(resourceIndex)
      .. " actual_index=" .. tostring(placedResourceIndex)
    );
    return false;
  end

  print(
    "RBS_RESOURCE player=" .. tostring(startRecord.PlayerID)
    .. " start=" .. tostring(startRecord.PlotIndex)
    .. " resource=" .. resourceDefinition.Type
    .. " status=" .. placedStatus
    .. " plot=" .. tostring(placementPlot:GetIndex())
    .. " distance=" .. tostring(placementDistance)
    .. pastMinor
  );
  return true;
end

-- For the parts loaded after this one.
Shared.FALLBACK_DISTANCE = FALLBACK_DISTANCE;
Shared.FALLBACK_MINOR_DISTANCE = FALLBACK_MINOR_DISTANCE;
Shared.STRATEGIC_RESOURCES = STRATEGIC_RESOURCES;
Shared.FindExistingResource = FindExistingResource;
Shared.FindFarResource = FindFarResource;
Shared.EnsureResource = EnsureResource;
