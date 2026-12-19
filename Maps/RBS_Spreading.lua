-- ===========================================================================
-- Rose Better Starts
-- The spreading: capitals move inside their own regions, away from each
-- other.
-- ===========================================================================

RoseBetterStarts = RoseBetterStarts or {};
RoseBetterStarts.Bias = RoseBetterStarts.Bias or {};
local Bias = RoseBetterStarts.Bias;

-- From the parts loaded before this one.
local FINAL_TOP_UP = Bias.FINAL_TOP_UP;
local TERRAIN_RANGE = Bias.TERRAIN_RANGE;
local EMPTY_PROFILE = Bias.EMPTY_PROFILE;
local YesNo = Bias.YesNo;
local CollectWithin = Bias.CollectWithin;
local EvaluatePlot = Bias.EvaluatePlot;
local TiersMet = Bias.TiersMet;
local MajorBufferLimit = Bias.MajorBufferLimit;
local AllowedFor = Bias.AllowedFor;
local TileBonusFor = Bias.TileBonusFor;
local NeedsTopUp = Bias.NeedsTopUp;

-- Spreading: the most a moved civilization's ring fertility (with its tile
-- bonus, in the engine's units) may drop below the plot it held before the
-- pass, and the step limit: at most SPREAD_MAX_ROUNDS times as many moves as
-- there are civilizations that may move. The drop allows a less fertile plot
-- because the normalizer evens the yields around every final start after
-- this pass; it does not even the land beyond them, so the drop stays capped,
-- and a move that only lowers crowding (SPREAD_CROWDING) may drop at most
-- SPREAD_CROWDING_FERTILITY_DROP: relieving a little crowding is not worth
-- poorer land for the civilization's later cities.
local SPREAD_FERTILITY_DROP = 30;
local SPREAD_CROWDING_FERTILITY_DROP = 15;
local SPREAD_MAX_ROUNDS = 8;
-- Spreading: the target spacing, as a percentage of the ideal spacing (the
-- distance between neighbouring centres when every major's share of the
-- passable land is a perfect hexagon). Distances at or above the target count
-- as the target, so only civilizations closer than it to a neighbour gain
-- from that list (crowding moves are separate, see SPREAD_CROWDING).
local SPREAD_TARGET_PERCENT = 75;
-- Spreading: when the capped list stays the same, a move may lower crowding
-- (see the header of RBS_StartBias.lua); false leaves only the capped list. The room is
-- SPREAD_ROOM_PERCENT of the ideal spacing, rounded to the nearest tile, and
-- such a move is made only while the largest crowding is at least
-- SPREAD_CROWDING_MIN_PERCENT of the room.
local SPREAD_CROWDING = true;
local SPREAD_ROOM_PERCENT = 100;
local SPREAD_CROWDING_MIN_PERCENT = 25;

-- ---------------------------------------------------------------------------
-- Spreading (see the header of RBS_StartBias.lua). Nothing here draws from the random stream or
-- changes a tile; every loop runs over arrays in a fixed order.
-- ---------------------------------------------------------------------------
local SPREAD_FAR = 10000;  -- above any plot distance

-- True when the sorted list left is larger than right (same length),
-- compared from the first element.
local function SpreadGreater(left, right)
  for n = 1, #left do
    if left[n] ~= right[n] then
      return left[n] > right[n];
    end
  end
  return false;
end

-- A sorted list with every value above target lowered to it (still sorted).
local function SpreadCapped(list, target)
  local out = {};
  for n = 1, #list do
    out[n] = math.min(list[n], target);
  end
  return out;
end

-- The spreading target (see SPREAD_TARGET_PERCENT): with a passable land
-- plots per major, a hexagon of radius r holds 3r^2 + 3r + 1 plots and its
-- neighbours' centres lie 2r + 1 away, so the ideal spacing is
-- sqrt((4a - 1) / 3). Never below the stock buffer plus one, the closest two
-- majors may be. Integer arithmetic on the result, so every machine agrees.
local function SpreadTarget(majorCount, limit)
  local land = 0;
  for plotIndex = 0, Map.GetPlotCount() - 1 do
    local plot = Map.GetPlotByIndex(plotIndex);
    if plot ~= nil and plot:IsWater() ~= true and plot:IsImpassable() ~= true then
      land = land + 1;
    end
  end
  local target = limit + 1;
  if majorCount > 0 then
    -- The largest whole spacing s with s^2 <= (4a - 1) / 3 * percent^2 / 100^2,
    -- in integers: 3 * 10000 * s^2 <= (4 * land / majors - 1) * percent^2,
    -- with land / majors kept as a fraction.
    local percentSquared = SPREAD_TARGET_PERCENT * SPREAD_TARGET_PERCENT;
    local rhs = (4 * land - majorCount) * percentSquared;
    local s = 0;
    while 30000 * majorCount * (s + 1) * (s + 1) <= rhs do
      s = s + 1;
    end
    if s > target then
      target = s;
    end
  end
  return target, land;
end

-- The crowding room (see SPREAD_ROOM_PERCENT): the ideal spacing for land
-- passable plots per major, scaled and rounded to the nearest whole tile,
-- the largest s with (s - 1/2)^2 <= (4a - 1) / 3 * percent^2 / 100^2, in
-- integers: 30000 * majors * (2s - 1)^2 <= 4 * (4 * land - majors) *
-- percent^2. Never below the target. 0 with SPREAD_CROWDING off.
local function SpreadRoom(majorCount, land, target)
  if not SPREAD_CROWDING or majorCount <= 0 then
    return 0;
  end
  local rhs = 4 * (4 * land - majorCount) * SPREAD_ROOM_PERCENT * SPREAD_ROOM_PERCENT;
  local s = 0;
  while 30000 * majorCount * (2 * s + 1) * (2 * s + 1) <= rhs do
    s = s + 1;
  end
  if s < target then
    s = target;
  end
  return s;
end

-- True when the crowding list left (sorted from the largest) is smaller than
-- right (same length), compared from the first element.
local function CrowdingLess(left, right)
  for n = 1, #left do
    if left[n] ~= right[n] then
      return left[n] < right[n];
    end
  end
  return false;
end

local function SortDescending(a, b)
  return a > b;
end

-- The spreading pass over the final plots. finalPlot (listIndex -> plot) is
-- updated in place, and so are the stock lists of placed starts
-- (majorStartPlots, majorCopy) that the city-state buffers, the leftover
-- hand-out and the Balanced resources read. A civilization moves only within
-- the candidates of the region whose pick its final plot is; a start on a
-- stock fallback plot, one no plan entry holds (the safety-net leftover:
-- a civilization re-matched onto another entry's pick can move) and one whose
-- plot is not among its region's candidates stay fixed. Prints one
-- RBS_SPREAD line per move and the RBS_SPREAD_END summary; returns the
-- number of moves and the smallest nearest-neighbour distance after the pass.
local function SpreadStarts(self, plan, finalPlot, fallbackPlots)
  local limit = MajorBufferLimit();

  -- Slots: every placed start, in the stock list's order.
  local slots = {};
  local slotOf = {};
  local majorCopy = self.majorCopy or {};
  for n = 1, #majorCopy do
    local plot = majorCopy[n];
    slots[n] = { Plot = plot, PlotIndex = plot:GetIndex(), Taken = false };
    if slotOf[plot:GetIndex()] == nil then
      slotOf[plot:GetIndex()] = n;
    end
  end
  local count = #slots;

  -- The entry whose own pick (not the stock pick) is each plot: its region's
  -- candidates are where the holder of that plot may move.
  local order = plan.Order or {};
  local picker = {};
  for n = 1, #order do
    local entry = plan.ByListIndex[order[n]];
    if entry ~= nil and entry.Plot ~= nil then
      picker[entry.Plot:GetIndex()] = entry;
    end
  end

  -- A civilization's view of a candidate's fertility: the ring value plus its
  -- tile bonus, as on its RBS_BIAS_PLACED line.
  local function FertilityOf(profile, candidate)
    if candidate.Nearby == nil then
      candidate.Nearby = CollectWithin(candidate.Plot, TERRAIN_RANGE);
    end
    return candidate.Fertility + TileBonusFor(profile, candidate);
  end
  -- Enforced tiers met and preference score at a plot, from its tiles as they
  -- are now (as the re-matching reads them).
  local nearbyNow = {};
  local function Evaluate(mover, plot)
    local plotIndex = plot:GetIndex();
    if nearbyNow[plotIndex] == nil then
      nearbyNow[plotIndex] = CollectWithin(plot, TERRAIN_RANGE);
    end
    local flags, score = EvaluatePlot(mover.Profile, plot, nearbyNow[plotIndex]);
    local all, met = TiersMet(flags, mover.Enforced);
    return all, met, score;
  end

  local movers = {};
  for n = 1, #order do
    local entry = plan.ByListIndex[order[n]];
    local plot = nil;
    if entry ~= nil then
      plot = finalPlot[entry.ListIndex];
    end
    local s = nil;
    if plot ~= nil then
      s = slotOf[plot:GetIndex()];
    end
    if s ~= nil and not slots[s].Taken then
      slots[s].Taken = true;
      local owner = picker[plot:GetIndex()];
      if fallbackPlots[plot:GetIndex()] ~= true and owner ~= nil then
        local candidates = owner.Candidates or {};
        local current = nil;
        for c = 1, #candidates do
          if candidates[c].PlotIndex == plot:GetIndex() then
            current = candidates[c];
            break;
          end
        end
        if current ~= nil then
          local mover = {
            Entry = entry,
            Slot = s,
            Candidates = candidates,
            Profile = entry.Profile or EMPTY_PROFILE,
            Enforced = entry.Enforced or {},
            OrigPlotIndex = plot:GetIndex()
          };
          local _, met, score = Evaluate(mover, plot);
          mover.OrigMet = met;
          mover.OrigScore = score;
          mover.OrigNearWonder = (current.NearWonder == true);
          mover.Fertility = FertilityOf(mover.Profile, current);
          mover.FloorFertility = mover.Fertility - SPREAD_FERTILITY_DROP;
          mover.CrowdingFloorFertility = mover.Fertility - SPREAD_CROWDING_FERTILITY_DROP;
          movers[#movers + 1] = mover;
        end
      end
    end
  end

  -- Pairwise distances between the slots, and each slot's nearest neighbour
  -- (skip: a slot left out, the one about to move).
  local dist = {};
  for a = 1, count do
    dist[a] = {};
  end
  for a = 1, count do
    for b = a + 1, count do
      local d = Map.GetPlotDistance(slots[a].PlotIndex, slots[b].PlotIndex);
      dist[a][b] = d;
      dist[b][a] = d;
    end
  end
  local function NearestOf(a, skip)
    local nearest = SPREAD_FAR;
    for b = 1, count do
      if b ~= a and b ~= skip and dist[a][b] < nearest then
        nearest = dist[a][b];
      end
    end
    return nearest;
  end
  local function NearestList()
    local list = {};
    for a = 1, count do
      list[a] = NearestOf(a, nil);
    end
    table.sort(list);
    return list;
  end

  local target, land = SpreadTarget(count, limit);
  local room = SpreadRoom(count, land, target);
  -- A slot's crowding (see the header of RBS_StartBias.lua; skip as above), and every slot's,
  -- sorted from the largest.
  local function CrowdingOf(a, skip)
    local crowding = 0;
    for b = 1, count do
      if b ~= a and b ~= skip and dist[a][b] < room then
        crowding = crowding + room - dist[a][b];
      end
    end
    return crowding;
  end
  local function CrowdingList()
    local list = {};
    for a = 1, count do
      list[a] = CrowdingOf(a, nil);
    end
    table.sort(list, SortDescending);
    return list;
  end
  local before = NearestList();
  local current = before;
  local currentCapped = SpreadCapped(current, target);
  local crowdingBefore = CrowdingList();
  local currentCrowding = crowdingBefore;
  local moves = 0;
  local rounds = 0;
  -- Options ordered by the capped list, then the crowding, then the shortest
  -- move from the plot held before the pass, then fertility, then the lower
  -- plot index.
  local function SpreadOptionGreater(left, right)
    if SpreadGreater(left.Capped, right.Capped) then
      return true;
    elseif SpreadGreater(right.Capped, left.Capped) then
      return false;
    elseif CrowdingLess(left.Crowding, right.Crowding) then
      return true;
    elseif CrowdingLess(right.Crowding, left.Crowding) then
      return false;
    elseif left.Shift ~= right.Shift then
      return left.Shift < right.Shift;
    elseif left.Fertility ~= right.Fertility then
      return left.Fertility > right.Fertility;
    end
    return left.Candidate.PlotIndex < right.Candidate.PlotIndex;
  end

  -- A mover's best usable option against the current starts, with whether
  -- its enforced tiers are all met there; nil when no move grows the list
  -- or, keeping it, lowers the crowding.
  local function BestSpreadOption(mover)
    local a = mover.Slot;
    -- Every other slot's nearest neighbour and crowding without this one, so
    -- a candidate's lists cost one distance per slot.
    local without = {};
    local crowdingWithout = {};
    local crowdingNow = {};
    for b = 1, count do
      crowdingNow[b] = CrowdingOf(b, nil);
      if b ~= a then
        without[b] = NearestOf(b, a);
        crowdingWithout[b] = CrowdingOf(b, a);
      end
    end
    -- Crowding-only moves: only while the largest crowding is high enough,
    -- and only those lowering a start that has it.
    local largest = currentCrowding[1] or 0;
    local crowdingOpen = largest > 0 and largest * 100 >= room * SPREAD_CROWDING_MIN_PERCENT;
    local options = {};
    local candidates = mover.Candidates;
    for c = 1, #candidates do
      local candidate = candidates[c];
      if candidate.PlotIndex ~= slots[a].PlotIndex and AllowedFor(mover.Profile, candidate)
        and (candidate.NearWonder ~= true or mover.OrigNearWonder) then
        local fertility = FertilityOf(mover.Profile, candidate);
        if fertility >= mover.FloorFertility then
          local list = {};
          local crowding = {};
          local own = SPREAD_FAR;
          local ownCrowding = 0;
          local relieves = false;
          local spaced = true;
          for b = 1, count do
            if b ~= a then
              local d = Map.GetPlotDistance(candidate.PlotIndex, slots[b].PlotIndex);
              if d <= limit then
                spaced = false;
                break;
              end
              if d < own then
                own = d;
              end
              local nearest = without[b];
              if d < nearest then
                nearest = d;
              end
              list[#list + 1] = nearest;
              local pressure = 0;
              if d < room then
                pressure = room - d;
              end
              ownCrowding = ownCrowding + pressure;
              crowding[#crowding + 1] = crowdingWithout[b] + pressure;
              if crowdingNow[b] == largest and crowdingWithout[b] + pressure < largest then
                relieves = true;
              end
            end
          end
          if spaced then
            list[#list + 1] = own;
            table.sort(list);
            if crowdingNow[a] == largest and ownCrowding < largest then
              relieves = true;
            end
            crowding[#crowding + 1] = ownCrowding;
            table.sort(crowding, SortDescending);
            local capped = SpreadCapped(list, target);
            if SpreadGreater(capped, currentCapped)
              or (crowdingOpen and relieves and fertility >= mover.CrowdingFloorFertility
                and not SpreadGreater(currentCapped, capped)
                and CrowdingLess(crowding, currentCrowding)) then
              options[#options + 1] = {
                Candidate = candidate,
                List = list,
                Capped = capped,
                Crowding = crowding,
                OwnCrowding = ownCrowding,
                Fertility = fertility,
                Own = own,
                Shift = Map.GetPlotDistance(candidate.PlotIndex, mover.OrigPlotIndex)
              };
            end
          end
        end
      end
    end
    table.sort(options, SpreadOptionGreater);

    for k = 1, #options do
      local option = options[k];
      local plot = option.Candidate.Plot;
      -- With the final top-up, a bonus resource on the plot is removed
      -- there later. Without it, the plot held before the pass already
      -- had the stock pick's side effects, and any other plot must need
      -- none, since nothing tops up a moved start.
      local usable = false;
      if FINAL_TOP_UP then
        usable = plot:GetResourceCount() == 0 or self:__BonusResource(plot) == true;
      else
        usable = option.Candidate.PlotIndex == mover.OrigPlotIndex
          or (plot:GetResourceCount() == 0 and not NeedsTopUp(plot));
      end
      if usable then
        local all, met, score = Evaluate(mover, plot);
        if met >= mover.OrigMet and score >= mover.OrigScore then
          return option, all;
        end
      end
    end
    return nil, nil;
  end

  -- Each step makes the single best move over every mover (the order
  -- above; the earlier mover in plan order on a full tie), so of two
  -- crowded neighbours the one with the shorter fix moves.
  if count >= 2 and #movers > 0 then
    for step = 1, SPREAD_MAX_ROUNDS * #movers do
      rounds = step;
      local mover = nil;
      local option = nil;
      local all = nil;
      for m = 1, #movers do
        local candidateOption, candidateAll = BestSpreadOption(movers[m]);
        if candidateOption ~= nil and (option == nil or SpreadOptionGreater(candidateOption, option)) then
          mover = movers[m];
          option = candidateOption;
          all = candidateAll;
        end
      end
      if option == nil then
        break;
      end
      local a = mover.Slot;
      local plot = option.Candidate.Plot;
      local entry = mover.Entry;
      local fromPlot = slots[a].Plot;
      local fromIndex = slots[a].PlotIndex;
      local nearestBefore = NearestOf(a, nil);
      local crowdingOwnBefore = CrowdingOf(a, nil);
      local fertilityBefore = mover.Fertility;
      slots[a].Plot = plot;
      slots[a].PlotIndex = plot:GetIndex();
      for b = 1, count do
        if b ~= a then
          local d = Map.GetPlotDistance(slots[a].PlotIndex, slots[b].PlotIndex);
          dist[a][b] = d;
          dist[b][a] = d;
        end
      end
      current = NearestList();
      currentCapped = SpreadCapped(current, target);
      currentCrowding = CrowdingList();
      mover.Fertility = option.Fertility;
      finalPlot[entry.ListIndex] = plot;
      entry.FinalPlot = plot;
      entry.Spread = true;
      if #mover.Enforced > 0 then
        entry.Satisfied = all;
      end
      -- The stock lists of placed starts, same position.
      local lists = { self.majorStartPlots or {}, majorCopy };
      for l = 1, #lists do
        local list = lists[l];
        for n = 1, #list do
          if list[n]:GetIndex() == fromIndex then
            list[n] = plot;
            break;
          end
        end
      end
      moves = moves + 1;
      print(
        "RBS_SPREAD player=" .. tostring(entry.PlayerID)
        .. " civ=" .. tostring(entry.CivType)
        .. " from=" .. tostring(fromPlot:GetIndex())
        .. " to=" .. tostring(plot:GetIndex())
        .. " nearest_before=" .. tostring(nearestBefore)
        .. " nearest_after=" .. tostring(NearestOf(a, nil))
        .. " fertility_before=" .. tostring(fertilityBefore)
        .. " fertility_after=" .. tostring(option.Fertility)
        .. " satisfied=" .. YesNo(entry.Satisfied)
        .. " round=" .. tostring(step)
        .. " crowding_before=" .. tostring(crowdingOwnBefore)
        .. " crowding_after=" .. tostring(CrowdingOf(a, nil))
      );
    end
  end

  local minBefore = before[1] or SPREAD_FAR;
  local minAfter = current[1] or SPREAD_FAR;
  local parts = {};
  for n = 1, #current do
    parts[n] = tostring(current[n]);
  end
  local crowdingParts = {};
  for n = 1, #currentCrowding do
    crowdingParts[n] = tostring(currentCrowding[n]);
  end
  print(
    "RBS_SPREAD_END moves=" .. tostring(moves)
    .. " rounds=" .. tostring(rounds)
    .. " min_before=" .. tostring(minBefore)
    .. " min_after=" .. tostring(minAfter)
    .. " nearest=" .. table.concat(parts, ",")
    .. " movers=" .. tostring(#movers)
    .. " target=" .. tostring(target)
    .. " land=" .. tostring(land)
    .. " room=" .. tostring(room)
    .. " crowding_max_before=" .. tostring(crowdingBefore[1] or 0)
    .. " crowding_max_after=" .. tostring(currentCrowding[1] or 0)
    .. " crowding=" .. table.concat(crowdingParts, ",")
  );
  return moves, minAfter;
end

-- For the parts loaded after this one.
Bias.SpreadStarts = SpreadStarts;
