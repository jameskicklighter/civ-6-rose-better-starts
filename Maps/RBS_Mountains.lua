-- ===========================================================================
-- Rose Better Starts
-- Mountain shaping: fewer mountains on the coast and no solid mountain
-- clumps, over the whole map. Deterministic, map generation only; nothing
-- draws from the random stream.
-- ===========================================================================
--
-- Runs at the start of AssignStartingPlots.Create, once terrain, features
-- and resources are placed and before the land is divided between the
-- civilizations, so regions, start biases and city-states all read the final
-- terrain. Each mountain it changes becomes hills of the same terrain:
--   1. Coast: a mountain next to water (sea or lake).
--   2. Blobs: a mountain with BLOB_NEIGHBOURS or more mountain neighbours.
--   3. Lines: a mountain between two others on a straight line, so a range
--      keeps its shape but has passes.
--   4. Triangles: a mountain next to two others that touch each other.
-- Plots are visited in index order and a change counts at once for the
-- plots after it. A change only takes mountains away, so a plot that did not
-- qualify when it was visited cannot qualify later and one sweep per rule is
-- enough. A mountain with a feature (a volcano, a natural wonder) or a
-- resource never changes but still counts as a neighbour.
-- The areas and chokepoints are recalculated afterwards, since the new hills
-- can be walked on. Maps in MOUNTAIN_MAPS are left alone.

RoseBetterStarts = RoseBetterStarts or {};
RoseBetterStarts.MountainShaping = true;

local BLOB_NEIGHBOURS = 4;
-- Maps whose mountains are the point of the map.
local MOUNTAIN_MAPS = {
  ["Highlands_XP2.lua"] = true
};
local MOUNTAIN_TERRAINS = {
  { From = "TERRAIN_GRASS_MOUNTAIN",  To = "TERRAIN_GRASS_HILLS" },
  { From = "TERRAIN_PLAINS_MOUNTAIN", To = "TERRAIN_PLAINS_HILLS" },
  { From = "TERRAIN_DESERT_MOUNTAIN", To = "TERRAIN_DESERT_HILLS" },
  { From = "TERRAIN_TUNDRA_MOUNTAIN", To = "TERRAIN_TUNDRA_HILLS" },
  { From = "TERRAIN_SNOW_MOUNTAIN",   To = "TERRAIN_SNOW_HILLS" }
};
local CHECKSUM_MODULUS = 2147483647;

local function AddChecksum(checksum, value)
  return (checksum * 31 + value) % CHECKSUM_MODULUS;
end

-- Every mountain: its hills terrain, whether it may change, whether it
-- touches water, and its six neighbours in direction order (0 to 5, so n and
-- n + 3 are opposite and n and n + 1 touch each other; false off the map).
local function ReadMountains()
  local hillsOf = {};
  for n = 1, #MOUNTAIN_TERRAINS do
    local from = GameInfo.Terrains[MOUNTAIN_TERRAINS[n].From];
    local to = GameInfo.Terrains[MOUNTAIN_TERRAINS[n].To];
    if from ~= nil and to ~= nil then
      hillsOf[from.Index] = to.Index;
    end
  end

  local order = {};
  local mountains = {};
  for plotIndex = 0, Map.GetPlotCount() - 1 do
    local plot = Map.GetPlotByIndex(plotIndex);
    local hills = plot ~= nil and hillsOf[plot:GetTerrainType()] or nil;
    if hills ~= nil then
      local feature = plot:GetFeatureType();
      local record = {
        Plot = plot,
        Hills = hills,
        Free = (feature == nil or feature < 0)
          and plot:IsNaturalWonder() ~= true
          and plot:GetResourceCount() == 0,
        Water = false,
        Neighbours = {}
      };
      for direction = 0, 5 do
        local other = Map.GetAdjacentPlot(plot:GetX(), plot:GetY(), direction);
        record.Neighbours[direction] = other ~= nil and other:GetIndex() or false;
        if other ~= nil and other:IsWater() then
          record.Water = true;
        end
      end
      order[#order + 1] = plotIndex;
      mountains[plotIndex] = record;
    end
  end
  return order, mountains;
end

local function LargestCluster(order, mountains)
  local seen = {};
  local largest = 0;
  for n = 1, #order do
    if mountains[order[n]] ~= nil and seen[order[n]] == nil then
      local queue = { order[n] };
      seen[order[n]] = true;
      local head = 1;
      while head <= #queue do
        local neighbours = mountains[queue[head]].Neighbours;
        head = head + 1;
        for direction = 0, 5 do
          local other = neighbours[direction];
          if other ~= false and mountains[other] ~= nil and seen[other] == nil then
            seen[other] = true;
            queue[#queue + 1] = other;
          end
        end
      end
      largest = math.max(largest, #queue);
    end
  end
  return largest;
end

-- The rules, in the order they run. near[direction] is true where the
-- neighbour is still a mountain.
local RULES = {
  { Name = "coast", Applies = function(record)
      return record.Water;
    end },
  { Name = "blob", Applies = function(record, near)
      local count = 0;
      for direction = 0, 5 do
        if near[direction] then
          count = count + 1;
        end
      end
      return count >= BLOB_NEIGHBOURS;
    end },
  { Name = "line", Applies = function(record, near)
      return (near[0] and near[3]) or (near[1] and near[4]) or (near[2] and near[5]);
    end },
  { Name = "triangle", Applies = function(record, near)
      for direction = 0, 5 do
        if near[direction] and near[(direction + 1) % 6] then
          return true;
        end
      end
      return false;
    end }
};

local function Shape(state)
  local order, mountains = ReadMountains();
  state.Before = #order;
  state.LargestBefore = LargestCluster(order, mountains);

  local changes = {};
  for r = 1, #RULES do
    local rule = RULES[r];
    state.Counts[r] = 0;
    for n = 1, #order do
      local record = mountains[order[n]];
      if record ~= nil and record.Free then
        local near = {};
        for direction = 0, 5 do
          local other = record.Neighbours[direction];
          near[direction] = other ~= false and mountains[other] ~= nil;
        end
        if rule.Applies(record, near) then
          mountains[order[n]] = nil;
          changes[#changes + 1] = { PlotIndex = order[n], Record = record };
          state.Counts[r] = state.Counts[r] + 1;
        end
      end
    end
  end
  state.LargestAfter = LargestCluster(order, mountains);

  for n = 1, #changes do
    local change = changes[n];
    state.Touched = true;
    TerrainBuilder.SetTerrainType(change.Record.Plot, change.Record.Hills);
    if change.Record.Plot:GetTerrainType() == change.Record.Hills then
      state.Changed = state.Changed + 1;
      state.Checksum = AddChecksum(state.Checksum, change.PlotIndex + 1);
    else
      state.Failed = state.Failed + 1;
    end
  end
end

-- Called once per AssignStartingPlots.Create. An error is logged and map
-- generation goes on with the changes made so far, which the checksum in the
-- fingerprint still carries.
function RoseBetterStarts.ShapeMountains(baseMapFile)
  RoseBetterStarts.MountainsChanged = nil;
  RoseBetterStarts.MountainsChecksum = nil;
  if RoseBetterStarts.MountainShaping ~= true or MOUNTAIN_MAPS[baseMapFile] == true then
    return;
  end

  local state = { Before = 0, Changed = 0, Failed = 0, LargestBefore = 0, LargestAfter = 0, Counts = {}, Touched = false, Checksum = 17 };
  local ok, shapeError = pcall(Shape, state);
  if state.Touched then
    AreaBuilder.Recalculate();
    TerrainBuilder.AnalyzeChokepoints();
  end
  RoseBetterStarts.MountainsChanged = state.Changed;
  RoseBetterStarts.MountainsChecksum = state.Checksum;
  if not ok then
    print("RBS_MOUNTAINS_ERROR changed=" .. tostring(state.Changed) .. " error=" .. tostring(shapeError));
    return;
  end

  local counts = {};
  for r = 1, #RULES do
    counts[r] = " " .. RULES[r].Name .. "=" .. tostring(state.Counts[r]);
  end
  print(
    "RBS_MOUNTAINS before=" .. tostring(state.Before)
    .. " after=" .. tostring(state.Before - state.Changed)
    .. table.concat(counts)
    .. " failed=" .. tostring(state.Failed)
    .. " largest_before=" .. tostring(state.LargestBefore)
    .. " largest_after=" .. tostring(state.LargestAfter)
    .. " checksum=" .. tostring(state.Checksum)
  );
end
