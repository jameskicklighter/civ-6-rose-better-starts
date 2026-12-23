-- ===========================================================================
-- Rose Better Starts
-- The pick inside each region, against the starts placed so far, and the
-- re-matching of civilizations to the picked plots.
-- ===========================================================================

RoseBetterStarts = RoseBetterStarts or {};
RoseBetterStarts.Bias = RoseBetterStarts.Bias or {};
local Bias = RoseBetterStarts.Bias;

-- From the parts loaded before this one.
local ENFORCE_START_BIASES = Bias.ENFORCE_START_BIASES;
local FINAL_TOP_UP = Bias.FINAL_TOP_UP;
local PREFERENCE_BAND_PERCENT = Bias.PREFERENCE_BAND_PERCENT;
local TERRAIN_RANGE = Bias.TERRAIN_RANGE;
local EMPTY_PROFILE = Bias.EMPTY_PROFILE;
local YesNo = Bias.YesNo;
local AdjacentSeaSize = Bias.AdjacentSeaSize;
local CollectWithin = Bias.CollectWithin;
local EvaluatePlot = Bias.EvaluatePlot;
local TiersMet = Bias.TiersMet;
local ValidAdjacentDetail = Bias.ValidAdjacentDetail;
local NearNaturalWonder = Bias.NearNaturalWonder;
local MajorBufferLimit = Bias.MajorBufferLimit;
local FarFromPlaced = Bias.FarFromPlaced;
local RingFertility = Bias.RingFertility;
local CentreDistanceOf = Bias.CentreDistanceOf;
local AllowedFor = Bias.AllowedFor;
local TileBonusFor = Bias.TileBonusFor;
local BestCandidateForCiv = Bias.BestCandidateForCiv;
local PlanMajorRegions = Bias.PlanMajorRegions;
local SetEntryRegion = Bias.SetEntryRegion;

-- Look-ahead at pick time: the share of a region's remaining plots a
-- candidate would block, in thousandths, summed over the unplaced regions
-- that are down to CROWDING_SCARCE_LIVE such plots or fewer (a region with
-- more to spare costs nothing, so fertility keeps deciding within the band).
local CROWDING_SCALE = 1000;
local CROWDING_SCARCE_LIVE = 8;

-- After a start is placed, the candidates of every unplaced region within
-- the stock buffer of it are marked blocked, so the look-ahead knows which
-- satisfying plots each region still has.
local function MarkBlocked(plan, plotIndex, limit)
  for r = 0, plan.RegionCount - 1 do
    local entry = plan.ByRegion[r];
    if entry ~= nil and entry.Plot == nil and entry.BasePlot == nil then
      local candidates = entry.Candidates;
      for n = 1, #candidates do
        local candidate = candidates[n];
        if candidate.Blocked ~= true and Map.GetPlotDistance(plotIndex, candidate.PlotIndex) <= limit then
          candidate.Blocked = true;
        end
      end
    end
  end
end

-- The crowding measure for one pick: for a candidate, how many unplaced
-- regions it would leave without any live plot (boxes), and the share of
-- the live plots of the scarce regions it would block, in thousandths,
-- summed (damage). A region's live plots are its satisfying plots outside
-- the buffer of the starts placed so far; a region with none left (its
-- civilization will be UNMET) is protected through its remaining valid
-- plots instead, so it still gets a start of its own rather than the stock
-- fallback. Regions with nothing left are skipped. A hex distance is at
-- least the row difference, which filters most pairs before the engine
-- call.
local function Unblocked(list, profile)
  local live = {};
  for n = 1, #list do
    if list[n].Blocked ~= true and (profile == nil or AllowedFor(profile, list[n])) then
      live[#live + 1] = list[n];
    end
  end
  return live;
end

local function CrowdingFor(plan, regionIndex, limit)
  local groups = {};
  for r = 0, plan.RegionCount - 1 do
    local entry = plan.ByRegion[r];
    if entry ~= nil and r ~= regionIndex and entry.Plot == nil and entry.BasePlot == nil then
      local live = Unblocked(entry.Satisfying or {});
      if #live == 0 and entry.SatisfyingBase ~= nil then
        live = Unblocked(entry.SatisfyingBase);
      end
      if #live == 0 then
        live = Unblocked(entry.Candidates or {}, entry.Profile or EMPTY_PROFILE);
      end
      if #live > 0 then
        groups[#groups + 1] = live;
      end
    end
  end
  if #groups == 0 then
    return nil;
  end

  return function(candidate)
    local boxes = 0;
    local damage = 0;
    local y = candidate.Y;
    local plotIndex = candidate.PlotIndex;
    for g = 1, #groups do
      local live = groups[g];
      local blocked = 0;
      for n = 1, #live do
        local other = live[n];
        if math.abs(other.Y - y) <= limit and Map.GetPlotDistance(plotIndex, other.PlotIndex) <= limit then
          blocked = blocked + 1;
        end
      end
      if blocked == #live then
        boxes = boxes + 1;
      end
      if #live <= CROWDING_SCARCE_LIVE then
        damage = damage + math.floor(blocked * CROWDING_SCALE / #live);
      end
    end
    return boxes, damage;
  end;
end

-- One region's pick: the entry's best candidate outside the buffer of the
-- starts placed so far, with the look-ahead over the regions still to be
-- placed. A civilization with a strict rule no plot here meets after spacing
-- is judged by the standard rule. Returns the pick (nil when no candidate
-- keeps the distance) and whether the standard rule replaced the strict one.
local function PickInRegion(plan, entry, regionIndex, candidates, placedPlots, limit)
  local crowding = nil;
  if #candidates > 0 and plan.RegionCount ~= nil then
    crowding = CrowdingFor(plan, regionIndex, limit);
  end
  local best = BestCandidateForCiv(entry.Profile, candidates, placedPlots, limit, entry.Enforced, crowding, plan.Wide);
  if entry.EnforceMode == "strict" and (best == nil or not best.Satisfied) and entry.Profile.Base ~= nil then
    return BestCandidateForCiv(entry.Profile.Base, candidates, placedPlots, limit, entry.Enforced, crowding, plan.Wide), true;
  end
  return best, false;
end

-- Final re-matching over the picked plots. A civilization whose enforced
-- tiers are unmet at its own plot looks for a picked plot that meets them,
-- through augmenting paths: a civilization on the path moves only to a plot
-- that also meets its own enforced tiers, or it has none to meet. Seeded
-- with the civilizations already satisfied, so nothing moves unless one
-- gains. The civilizations left unmatched keep their own plot when nobody
-- took it, else take the plots left over, in plan order, best fertility
-- first. Returns listIndex -> plot and sets entry.Satisfied, entry.Rematched
-- and entry.FinalPlot; prints one RBS_BIAS_REMATCH line per move. A trial plan
-- (SimulatePicks) passes a cache, kept over the trials, and prints nothing.
local function RematchStarts(plan, cache)
  local order = plan.Order or {};
  local entries = {};
  local plots = {};
  local holder = {};
  for n = 1, #order do
    local entry = plan.ByListIndex[order[n]];
    if entry ~= nil then
      local plot = entry.Plot or entry.BasePlot;
      entries[#entries + 1] = entry;
      entry.OwnPlot = plot;
      if plot ~= nil then
        plots[#plots + 1] = plot;
        holder[plot:GetIndex()] = entry;
      end
    end
  end

  -- A plot that only a desert or edge civilization may hold (picked above
  -- the stock desert cap or outside the stock rows) is never handed to a
  -- civilization the exception does not cover.
  local function PlotAllowed(entry, plot)
    local held = holder[plot:GetIndex()];
    if held == nil or (held.DesertOnly ~= true and held.EdgeOnly ~= true) then
      return true;
    end
    return AllowedFor(entry.Profile or EMPTY_PROFILE, {
      DesertOnly = held.DesertOnly, DesertCount = held.DesertCount or 0, EdgeOnly = held.EdgeOnly, Y = held.PlotY
    });
  end

  local nearbyOf = (cache ~= nil) and cache.Nearby or {};
  local metCache = (cache ~= nil) and cache.Met or {};
  local function MetAt(entry, plot)
    if plot == nil or not PlotAllowed(entry, plot) then
      return false;
    end
    local key = tostring(entry.ListIndex) .. ":" .. tostring(entry.EnforceMode) .. ":" .. tostring(plot:GetIndex());
    if metCache[key] == nil then
      local plotIndex = plot:GetIndex();
      if nearbyOf[plotIndex] == nil then
        nearbyOf[plotIndex] = CollectWithin(plot, TERRAIN_RANGE);
      end
      local flags = EvaluatePlot(entry.Profile or EMPTY_PROFILE, plot, nearbyOf[plotIndex]);
      local met = TiersMet(flags, entry.Enforced or {});
      metCache[key] = met;
    end
    return metCache[key];
  end

  -- Plots in the order a seeker tries them: those held by a civilization
  -- with nothing to meet first, then by one whose own plot fails it, then
  -- by a satisfied one; the most fertile first within each group, then
  -- plot index. A plot's fertility is the plain ring value its pick
  -- recorded, without the picker's own tile bonus, which another
  -- civilization would not get there.
  local function RingOf(plot)
    local entry = holder[plot:GetIndex()];
    if entry ~= nil and entry.Fertility ~= nil then
      return entry.Fertility - (entry.Bonus or 0);
    end
    return 0;
  end
  local function HolderRank(plot)
    local entry = holder[plot:GetIndex()];
    if entry == nil or #entry.Enforced == 0 then
      return 0;
    elseif not MetAt(entry, plot) then
      return 1;
    end
    return 2;
  end
  table.sort(plots, function(a, b)
    local ra = HolderRank(a);
    local rb = HolderRank(b);
    if ra ~= rb then
      return ra < rb;
    end
    local fa = RingOf(a);
    local fb = RingOf(b);
    if fa ~= fb then
      return fa > fb;
    end
    return a:GetIndex() < b:GetIndex();
  end);

  local owner = {};
  local matched = {};
  for n = 1, #entries do
    local entry = entries[n];
    if #entry.Enforced > 0 and entry.OwnPlot ~= nil and MetAt(entry, entry.OwnPlot) then
      owner[entry.OwnPlot:GetIndex()] = entry;
      matched[entry.ListIndex] = entry.OwnPlot;
    end
  end
  local function Augment(entry, seen)
    for n = 1, #plots do
      local plot = plots[n];
      local plotIndex = plot:GetIndex();
      if seen[plotIndex] ~= true and MetAt(entry, plot) then
        seen[plotIndex] = true;
        if owner[plotIndex] == nil or Augment(owner[plotIndex], seen) then
          owner[plotIndex] = entry;
          matched[entry.ListIndex] = plot;
          return true;
        end
      end
    end
    return false;
  end
  -- A civilization holding a plot above the stock desert cap or outside the
  -- stock rows keeps it: freed, that plot could only go to a civilization
  -- the stock rule refuses it to.
  for n = 1, #entries do
    local entry = entries[n];
    if #entry.Enforced > 0 and entry.OwnPlot ~= nil and matched[entry.ListIndex] == nil
      and entry.DesertOnly ~= true and entry.EdgeOnly ~= true then
      Augment(entry, {});
    end
  end

  -- Final plots: matched civilizations take their matched plot; the others
  -- keep their own when free, else take the leftovers, best fertility
  -- first (plot index on a tie).
  local finalPlot = {};
  local taken = {};
  for n = 1, #entries do
    local entry = entries[n];
    local plot = matched[entry.ListIndex];
    if plot ~= nil then
      finalPlot[entry.ListIndex] = plot;
      taken[plot:GetIndex()] = true;
    end
  end
  for n = 1, #entries do
    local entry = entries[n];
    if finalPlot[entry.ListIndex] == nil and entry.OwnPlot ~= nil and taken[entry.OwnPlot:GetIndex()] ~= true then
      finalPlot[entry.ListIndex] = entry.OwnPlot;
      taken[entry.OwnPlot:GetIndex()] = true;
    end
  end
  local leftovers = {};
  for n = 1, #plots do
    if taken[plots[n]:GetIndex()] ~= true then
      leftovers[#leftovers + 1] = plots[n];
    end
  end
  table.sort(leftovers, function(a, b)
    local fa = RingOf(a);
    local fb = RingOf(b);
    if fa ~= fb then
      return fa > fb;
    end
    return a:GetIndex() < b:GetIndex();
  end);
  local leftoverTaken = {};
  for n = 1, #entries do
    local entry = entries[n];
    if finalPlot[entry.ListIndex] == nil and entry.OwnPlot ~= nil then
      -- The best leftover this civilization may hold; the first free one
      -- when none is allowed, so nobody is left without a plot.
      local chosen = nil;
      for k = 1, #leftovers do
        if leftoverTaken[k] ~= true and PlotAllowed(entry, leftovers[k]) then
          chosen = k;
          break;
        end
      end
      if chosen == nil then
        for k = 1, #leftovers do
          if leftoverTaken[k] ~= true then
            chosen = k;
            if cache == nil then
              print("RBS_BIAS_LEFTOVER_DISALLOWED player=" .. tostring(entry.PlayerID)
                .. " plot=" .. tostring(leftovers[k]:GetIndex()));
            end
            break;
          end
        end
      end
      if chosen ~= nil then
        leftoverTaken[chosen] = true;
        finalPlot[entry.ListIndex] = leftovers[chosen];
      end
    end
  end

  for n = 1, #entries do
    local entry = entries[n];
    local plot = finalPlot[entry.ListIndex];
    entry.FinalPlot = plot;
    entry.Rematched = false;
    if #entry.Enforced > 0 then
      entry.Satisfied = MetAt(entry, plot);
    end
    if plot ~= nil and entry.OwnPlot ~= nil and plot:GetIndex() ~= entry.OwnPlot:GetIndex() then
      entry.Rematched = true;
      if cache == nil then
        print(
          "RBS_BIAS_REMATCH player=" .. tostring(entry.PlayerID)
          .. " civ=" .. tostring(entry.CivType)
          .. " from=" .. tostring(entry.OwnPlot:GetIndex())
          .. " to=" .. tostring(plot:GetIndex())
          .. " satisfied=" .. YesNo(entry.Satisfied)
          .. " fertility=" .. tostring(RingOf(plot))
        );
      end
    end
  end

  return finalPlot;
end

-- The plot the stock pick returns for a region where no candidate keeps the
-- distance from the starts placed so far. The stock function reads the
-- placed starts from the object and changes resources only for a plot that
-- passes every check, so it is asked with the trial's starts and with those
-- two changes switched off. Kept per region and placed starts.
local function FallbackPlot(self, plan, regionIndex, placed, cache)
  local key = tostring(regionIndex);
  for n = 1, #placed do
    key = key .. ":" .. tostring(placed[n]:GetIndex());
  end
  if cache.Fallback[key] == nil then
    local majorStartPlots = self.majorStartPlots;
    local removeBonus = rawget(self, "__TryToRemoveBonusResource");
    local addBonus = rawget(self, "__AddBonusFoodProduction");
    self.majorStartPlots = placed;
    self.__TryToRemoveBonusResource = function() end;
    self.__AddBonusFoodProduction = function() end;
    local plot = Bias.BaseSetStartMajor(self, plan.Regions[regionIndex].Plots, regionIndex);
    self.majorStartPlots = majorStartPlots;
    self.__TryToRemoveBonusResource = removeBonus;
    self.__AddBonusFoodProduction = addBonus;
    cache.Fallback[key] = plot or false;
  end
  return cache.Fallback[key] or nil;
end

-- Plays the picks through on a plan without placing anything, in the stock
-- loop's order (the highest region first), the stock fallback and the final
-- re-matching included. civOf: region -> civilization. Returns how many
-- enforced biases end unmet, of human players (HumanMissed) and in all
-- (Missed), by how many tiles the pairs of starts within the stock buffer
-- fall short of it, summed (Close), the smallest distance between two starts
-- (Nearest, at most one past the buffer), how many regions fall to the stock
-- fallback (Stuck), how many strict rules hold (Strict), the fertility the
-- wide picks give up, in percent, summed (Cost), and the regions of the
-- civilizations left unmet or stuck (Failed).
local function SimulatePicks(self, plan, civOf, wide, limit, cache)
  local trial = { ByRegion = {}, ByListIndex = {}, Order = plan.Order, RegionCount = plan.RegionCount, Wide = wide };
  for r = 0, plan.RegionCount - 1 do
    local civ = civOf[r];
    if civ ~= nil then
      local key = tostring(civ.ListIndex) .. ":" .. tostring(r);
      if cache.Entries[key] == nil then
        cache.Entries[key] = SetEntryRegion({}, civ, r, plan.Regions[r].Candidates);
      end
      local source = cache.Entries[key];
      local entry = {
        ListIndex = civ.ListIndex, PlayerID = civ.PlayerID, CivType = civ.CivType,
        Profile = source.Profile, Enforced = source.Enforced, EnforceMode = source.EnforceMode,
        Candidates = source.Candidates, Satisfying = source.Satisfying, SatisfyingBase = source.SatisfyingBase
      };
      trial.ByRegion[r] = entry;
      trial.ByListIndex[civ.ListIndex] = entry;
    end
  end

  local result = { HumanMissed = 0, Missed = 0, Close = 0, Nearest = limit + 1, Stuck = 0, Strict = 0, Cost = 0, Failed = {} };
  local placed = {};
  for r = plan.RegionCount - 1, 0, -1 do
    local entry = trial.ByRegion[r];
    if entry ~= nil then
      local best, relaxed = PickInRegion(trial, entry, r, entry.Candidates, placed, limit);
      if relaxed then
        entry.Profile = entry.Profile.Base;
        entry.EnforceMode = "all";
      end
      local plot = nil;
      if best ~= nil then
        plot = best.Candidate.Plot;
        entry.Plot = plot;
        entry.Fertility = best.Fertility;
        entry.Bonus = best.Bonus;
        entry.DesertCount = best.Candidate.DesertCount;
        entry.DesertOnly = (best.Candidate.DesertOnly == true);
        entry.EdgeOnly = (best.Candidate.EdgeOnly == true);
        entry.PlotY = best.Candidate.Y;
        if best.Widened then
          result.Cost = result.Cost + math.floor((best.BestFertility - best.Fertility) * 100 / best.BestFertility);
        end
      else
        entry.Stuck = true;
        result.Stuck = result.Stuck + 1;
        plot = FallbackPlot(self, plan, r, placed, cache);
        entry.BasePlot = plot;
        if plot ~= nil then
          local plotIndex = plot:GetIndex();
          if cache.Ring[plotIndex] == nil then
            cache.Ring[plotIndex] = RingFertility(self, plot);
          end
          entry.Fertility = cache.Ring[plotIndex];
        else
          trial.ByRegion[r] = nil;
        end
      end
      if plot ~= nil then
        for n = 1, #placed do
          local distance = Map.GetPlotDistance(plot:GetIndex(), placed[n]:GetIndex());
          if distance <= limit then
            result.Close = result.Close + limit + 1 - distance;
            result.Nearest = math.min(result.Nearest, distance);
          end
        end
        placed[#placed + 1] = plot;
        MarkBlocked(trial, plot:GetIndex(), limit);
      end
    end
  end

  RematchStarts(trial, cache);
  for r = 0, plan.RegionCount - 1 do
    local civ = civOf[r];
    if civ ~= nil then
      local entry = trial.ByListIndex[civ.ListIndex];
      local missed = #entry.Enforced > 0 and entry.Satisfied ~= true;
      if missed then
        result.Missed = result.Missed + 1;
        if civ.Human then
          result.HumanMissed = result.HumanMissed + 1;
        end
      elseif entry.EnforceMode == "strict" then
        result.Strict = result.Strict + 1;
      end
      if missed or entry.Stuck then
        result.Failed[#result.Failed + 1] = r;
      end
    end
    local candidates = plan.Regions[r].Candidates;
    for n = 1, #candidates do
      candidates[n].Blocked = false;
    end
  end
  return result;
end

-- Whether a trial may replace the current plan: nothing it is judged by gets
-- worse, the closest pair of starts within the buffer included, and at least
-- one count gets better.
local SETTLE_COUNTS = { "HumanMissed", "Missed", "Close", "Stuck" };
local function Improves(trial, current)
  if trial.Nearest < current.Nearest then
    return false;
  end
  local better = false;
  for n = 1, #SETTLE_COUNTS do
    local name = SETTLE_COUNTS[n];
    if trial[name] > current[name] then
      return false;
    elseif trial[name] < current[name] then
      better = true;
    end
  end
  return better;
end

-- Whether a trial ranks above another: by the counts in order, then more
-- strict rules held, then less fertility given up to wide picks. The earlier
-- trial wins a tie.
local function BetterTrial(left, right)
  for n = 1, #SETTLE_COUNTS do
    local name = SETTLE_COUNTS[n];
    if left[name] ~= right[name] then
      return left[name] < right[name];
    end
  end
  if left.Strict ~= right.Strict then
    return left.Strict > right.Strict;
  end
  return left.Cost < right.Cost;
end

-- Before the first pick: plays the plan through, and when a civilization
-- would end without its enforced bias or a region would fall to the stock
-- fallback, tries the same plan with wide picks, then a trade of regions
-- between one such civilization and each other one, without and with wide
-- picks. The best trial that improves on the plan (Improves) replaces it,
-- and the search goes on from there, up to SETTLE_ROUNDS times. A plan that
-- plays through cleanly is left as it is.
local SETTLE_ROUNDS = 4;
local function SettlePlan(self, plan, limit)
  local civOf = {};
  for r = 0, plan.RegionCount - 1 do
    if plan.ByRegion[r] ~= nil then
      civOf[r] = plan.ByRegion[r].Civ;
    end
  end
  local cache = { Entries = {}, Fallback = {}, Ring = {}, Nearby = {}, Met = {} };
  local wide = false;
  local current = SimulatePicks(self, plan, civOf, wide, limit, cache);
  local first = current;
  local trials = 1;
  local rounds = 0;
  while #current.Failed > 0 and rounds < SETTLE_ROUNDS do
    local best = nil;
    local function Try(a, b, tryWide)
      local tryCivs = civOf;
      if a ~= nil then
        tryCivs = {};
        for r = 0, plan.RegionCount - 1 do
          tryCivs[r] = civOf[r];
        end
        tryCivs[a], tryCivs[b] = civOf[b], civOf[a];
      end
      local trial = SimulatePicks(self, plan, tryCivs, tryWide, limit, cache);
      trials = trials + 1;
      if Improves(trial, current) and (best == nil or BetterTrial(trial, best.Trial)) then
        best = { Trial = trial, Civs = tryCivs, Wide = tryWide };
      end
    end
    if not wide then
      Try(nil, nil, true);
    end
    for pass = 1, 2 do
      if pass == 2 or not wide then
        local done = {};
        for n = 1, #current.Failed do
          local a = current.Failed[n];
          for b = 0, plan.RegionCount - 1 do
            if b ~= a and done[b] ~= true and civOf[b] ~= nil then
              Try(a, b, pass == 2);
            end
          end
          done[a] = true;
        end
      end
    end
    if best == nil then
      break;
    end
    current = best.Trial;
    civOf = best.Civs;
    wide = best.Wide;
    rounds = rounds + 1;
  end

  plan.Wide = wide;
  for r = 0, plan.RegionCount - 1 do
    local civ = civOf[r];
    if civ ~= nil and plan.ByListIndex[civ.ListIndex].Region ~= r then
      local entry = plan.ByListIndex[civ.ListIndex];
      local from = entry.Region;
      SetEntryRegion(entry, civ, r, plan.Regions[r].Candidates);
      plan.ByRegion[r] = entry;
      print(
        "RBS_BIAS_SWAP player=" .. tostring(entry.PlayerID)
        .. " civ=" .. tostring(entry.CivType)
        .. " from=" .. tostring(from)
        .. " to=" .. tostring(r)
        .. " enforced=" .. tostring(entry.EnforceMode)
        .. " level=" .. tostring(entry.Level)
      );
    end
  end
  print(
    "RBS_BIAS_SETTLE missed=" .. tostring(first.Missed) .. ">" .. tostring(current.Missed)
    .. " human_missed=" .. tostring(first.HumanMissed) .. ">" .. tostring(current.HumanMissed)
    .. " close=" .. tostring(first.Close) .. ">" .. tostring(current.Close)
    .. " stuck=" .. tostring(first.Stuck) .. ">" .. tostring(current.Stuck)
    .. " wide=" .. YesNo(wide)
    .. " rounds=" .. tostring(rounds)
    .. " trials=" .. tostring(trials)
  );
end

-- The first stock validity check a plot fails, in the stock order, or
-- "none". Used to describe the stock fallback plot, which fails at least
-- one of them; "none" would mean the candidate filter and the stock checks
-- disagree.
local function FirstFailedCheck(self, plot, limit)
  if plot:IsImpassable() == true then
    return "impassable";
  end
  if plot:IsWater() == true then
    return "water";
  end
  if not FarFromPlaced(plot:GetIndex(), self.majorStartPlots, limit) then
    return "major_buffer";
  end
  if (math.ceil(self.iDefaultNumberMajor * 1.25) + self.iDefaultNumberMinor > self.iNumMinorCivs + self.iNumMajorCivs) then
    if self:__LuxuryBuffer(plot) == false then
      return "luxury";
    end
  end
  if self:__GetWaterCheck(plot) == false then
    return "water_access";
  end
  if self:__GetValidAdjacent(plot, 0) == false then
    return "adjacent";
  end
  if self:__NaturalWonderBuffer(plot, false) == false then
    return "natural_wonder";
  end
  if plot:GetResourceCount() > 0 and not self:__BonusResource(plot) then
    return "resource";
  end
  if plot:GetFeatureType() == g_FEATURE_OASIS then
    return "oasis";
  end
  return "none";
end

-- The candidates of a region as the stock loop sees that region now: only
-- plots in the list the stock loop passes for it (the plan read every
-- region before the stock loop marked any region used; the lists are not
-- expected to change, this guards the assumption).
local function CandidatesForPick(self, entry, plots, regionIndex)
  local picked = {};
  if plots == nil then
    return picked;
  end
  local allowed = {};
  for n = 1, #plots do
    allowed[plots[n]] = true;
  end
  for n = 1, #entry.Candidates do
    local candidate = entry.Candidates[n];
    if allowed[candidate.PlotIndex] == true then
      picked[#picked + 1] = candidate;
    end
  end
  return picked;
end

local function PrintPlaced(entry, plot)
  local plotIndex = -1;
  if plot ~= nil then
    plotIndex = plot:GetIndex();
  end
  local spacing = "stock";
  if entry.Forced then
    spacing = "forced";
  end
  print(
    "RBS_BIAS_PLACED player=" .. tostring(entry.PlayerID)
    .. " civ=" .. tostring(entry.CivType)
    .. " region=" .. tostring(entry.Region)
    .. " plot=" .. tostring(plotIndex)
    .. " satisfied=" .. YesNo(entry.Satisfied)
    .. " score=" .. tostring(entry.Score)
    .. " fertility=" .. tostring(entry.Fertility)
    .. " bonus=" .. tostring(entry.Bonus or 0)
    .. " plot_fertility=" .. tostring(entry.PlotFertility or 0)
    .. " weighted=" .. tostring(entry.Weighted or 0)
    .. " best_fertility=" .. tostring(entry.BestFertility)
    .. " band=" .. tostring(PREFERENCE_BAND_PERCENT)
    .. " required_count=" .. tostring(entry.RequiredCount)
    .. " satisfying=" .. tostring(entry.SatisfyingCount or 0)
    .. " boxes=" .. tostring(entry.Boxes or 0)
    .. " damage=" .. tostring(entry.Damage or 0)
    .. " candidates=" .. tostring(entry.PickCandidates or 0)
    .. " failed_check=" .. tostring(entry.FailedCheck or "-")
    .. " mode=" .. tostring(entry.Mode)
    .. " spacing=" .. spacing
    .. " desert=" .. tostring(entry.DesertCount or -1)
    .. " level=" .. tostring(entry.Level or "-")
    .. " edge=" .. YesNo(entry.EdgeOnly == true)
    .. " centre_distance=" .. tostring(CentreDistanceOf(entry.Region, plotIndex))
    .. " sea=" .. tostring(plotIndex ~= nil and AdjacentSeaSize(Map.GetPlotByIndex(plotIndex)) or 0)
    .. " wonder=" .. ((not Bias.BalancedStart) and "-" or YesNo(plotIndex ~= nil and NearNaturalWonder(nil, Map.GetPlotByIndex(plotIndex))))
    .. " wide=" .. YesNo(entry.Widened == true)
  );
end

-- Replaces AssignStartingPlots.__SetStartMajor. The stock loop asks for one
-- plot per region, in its own order; the first call plans which civilization
-- gets which region, and every call picks that civilization's best valid
-- plot among those that keep the stock distance from the starts already
-- placed (the plots the stock loop has collected so far, the same list the
-- stock pick checks). When no valid plot keeps that distance, the stock pick
-- decides, as it would without the mod. The stock side effects of a pick
-- (removing a bonus resource under the start, topping up food and
-- production) wait for the final plot (FinalTopUp, after the spreading);
-- with FINAL_TOP_UP off they are applied here, as the stock function
-- applies them before returning. The stock pick applies its own either way.
--
-- Modes: BIAS, the enforced tiers are met at the chosen plot; UNMET, they
-- could be met in some region, but every such plot was taken by an earlier
-- civilization or sits too close to a start already placed, and no trade of
-- regions helped (SettlePlan); PREFERENCE, no
-- enforceable tier, placed by fertility and preference; BASE, the stock pick.
local function RoseSetStartMajor(self, plots, regionIndex)
  -- Each region's plots, as the stock loop passes them: the zones the
  -- city-state placement balances over, with or without biases.
  if plots ~= nil and regionIndex ~= nil then
    self.RoseMajorRegionPlots = self.RoseMajorRegionPlots or {};
    if self.RoseMajorRegionPlots[regionIndex] == nil then
      self.RoseMajorRegionPlots[regionIndex] = plots;
    end
  end

  if not ENFORCE_START_BIASES or self.noStartBiases then
    return Bias.BaseSetStartMajor(self, plots, regionIndex);
  end

  if self.RoseStartPlan == nil then
    self.RoseStartPlan = PlanMajorRegions(self, regionIndex, plots);
    SettlePlan(self, self.RoseStartPlan, MajorBufferLimit());
  end

  local plan = self.RoseStartPlan;
  local entry = plan.ByRegion[regionIndex];
  if entry == nil then
    -- A region the plan did not see (more regions than civilizations).
    entry = {
      ListIndex = -1, PlayerID = -1, CivType = "NONE", Profile = EMPTY_PROFILE, Enforced = {},
      EnforceMode = "no", Region = regionIndex, Candidates = {}, Plot = nil, BasePlot = nil,
      Satisfied = false, Score = 0, Fertility = 0, BestFertility = 0, RequiredCount = 0,
      Mode = "BASE", Forced = false
    };
    plan.ByRegion[regionIndex] = entry;
    plan.Unplanned = plan.Unplanned or {};
    plan.Unplanned[#plan.Unplanned + 1] = entry;
  end

  local limit = MajorBufferLimit();
  local candidates = CandidatesForPick(self, entry, plots, regionIndex);
  entry.PickCandidates = #candidates;
  local best, relaxed = PickInRegion(plan, entry, regionIndex, candidates, self.majorStartPlots, limit);
  if relaxed then
    -- The civilization is judged by the standard rule from now on (the stock
    -- pick included, when nothing clears the buffer).
    entry.Profile = entry.Profile.Base;
    entry.EnforceMode = "all";
    entry.Level = "standard";
  end
  if best ~= nil then
    local plot = best.Candidate.Plot;
    if not FINAL_TOP_UP then
      self:__TryToRemoveBonusResource(plot);
      self:__AddBonusFoodProduction(plot);
    end
    entry.Plot = plot;
    entry.Satisfied = best.Satisfied;
    entry.Score = best.Score;
    entry.Fertility = best.Fertility;
    entry.Bonus = best.Bonus;
    entry.DesertCount = best.Candidate.DesertCount;
    entry.DesertOnly = (best.Candidate.DesertOnly == true);
    entry.EdgeOnly = (best.Candidate.EdgeOnly == true);
    entry.PlotY = best.Candidate.Y;
    entry.PlotFertility = best.Candidate.PlotFertility;
    entry.Weighted = best.Candidate.Weighted;
    entry.BestFertility = best.BestFertility;
    entry.SatisfyingCount = best.SatisfyingCount;
    entry.RequiredCount = best.RequiredCount;
    entry.Boxes = best.Boxes;
    entry.Damage = best.Damage;
    entry.Widened = best.Widened;
    if #entry.Enforced > 0 then
      if best.Satisfied then
        entry.Mode = "BIAS";
      else
        entry.Mode = "UNMET";
      end
    else
      entry.Mode = "PREFERENCE";
    end
    PrintPlaced(entry, plot);
    if plan.RegionCount ~= nil then
      MarkBlocked(plan, plot:GetIndex(), limit);
    end
    return plot;
  end

  -- Stock pick for this region. The stock function returns its fallback
  -- plot when no plot clears every check, so the stock distance to other
  -- starts is then not guaranteed ("forced"), as without the mod.
  local plot = Bias.BaseSetStartMajor(self, plots, regionIndex);
  entry.BasePlot = plot;
  entry.Mode = "BASE";
  if plot ~= nil then
    local nearby = CollectWithin(plot, TERRAIN_RANGE);
    local flags, score, counts = EvaluatePlot(entry.Profile or EMPTY_PROFILE, plot, nearby);
    local satisfied, met = TiersMet(flags, entry.Enforced);
    entry.Satisfied = satisfied;
    entry.Score = score;
    entry.RequiredCount = 0;
    if entry.Enforced[1] ~= nil then
      entry.RequiredCount = counts[entry.Enforced[1]] or 0;
    end
    entry.Bonus = TileBonusFor(entry.Profile or EMPTY_PROFILE, { Terrain = plot:GetTerrainType(), Nearby = nearby });
    entry.Fertility = RingFertility(self, plot) + entry.Bonus;
    entry.PlotFertility = self:__BaseFertility(plot:GetIndex());
    entry.Weighted = self:__WeightedFertility(plot:GetIndex(), regionIndex, true);
    entry.BestFertility = entry.Fertility;
    entry.Forced = not FarFromPlaced(plot:GetIndex(), self.majorStartPlots, limit);
    entry.FailedCheck = FirstFailedCheck(self, plot, limit);
    local _, _, _, desertCount = ValidAdjacentDetail(self, plot);
    entry.DesertCount = desertCount;
    entry.PlotY = plot:GetY();
  end
  PrintPlaced(entry, plot);
  if plot ~= nil and plan.RegionCount ~= nil then
    MarkBlocked(plan, plot:GetIndex(), limit);
  end
  return plot;
end

-- For the parts loaded after this one.
Bias.RoseSetStartMajor = RoseSetStartMajor;
Bias.RematchStarts = RematchStarts;
