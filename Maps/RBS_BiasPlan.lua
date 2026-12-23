-- ===========================================================================
-- Rose Better Starts
-- The plan made before the first pick: every region's candidate plots and
-- the civilization each region goes to.
-- ===========================================================================

RoseBetterStarts = RoseBetterStarts or {};
RoseBetterStarts.Bias = RoseBetterStarts.Bias or {};
local Bias = RoseBetterStarts.Bias;

-- From the parts loaded before this one.
local BIAS_VERSION = Bias.BIAS_VERSION;
local ALWAYS_REQUIRED_MAX_TIER = Bias.ALWAYS_REQUIRED_MAX_TIER;
local STRONGEST_REQUIRED_MAX_TIER = Bias.STRONGEST_REQUIRED_MAX_TIER;
local PREFERENCE_BAND_PERCENT = Bias.PREFERENCE_BAND_PERCENT;
local TERRAIN_RANGE = Bias.TERRAIN_RANGE;
local YesNo = Bias.YesNo;
local CollectWithin = Bias.CollectWithin;
local TierLabel = Bias.TierLabel;
local LoadBiasProfiles = Bias.LoadBiasProfiles;
local EvaluatePlot = Bias.EvaluatePlot;
local TiersMet = Bias.TiersMet;
local TierListLabel = Bias.TierListLabel;
local InBand = Bias.InBand;
local EdgeRowsAllowed = Bias.EdgeRowsAllowed;
local NearNaturalWonder = Bias.NearNaturalWonder;
local CheckPlot = Bias.CheckPlot;
local FarFromPlaced = Bias.FarFromPlaced;

-- Plots within this distance of a start count toward its fertility (0: the
-- engine's single-plot value alone).
local FERTILITY_RING_RADIUS = 2;
-- Valid plots kept per region, in fertility order. The stock pick walks the
-- whole region until one plot clears every check, so a low cap would leave
-- the plan without a plot that keeps the stock distance from its neighbours
-- while the stock pick would still find one; 400 covers a Huge map's regions.
local MAX_CANDIDATES_PER_REGION = 400;
-- Centre preference (see the header of RBS_StartBias.lua): among a civilization's best plots
-- (its enforced tiers, the fertility band, the crowding look-ahead and its
-- preference score already decided), the one nearer its region's centre
-- wins before the more fertile one. Plots within CENTRE_SLACK tiles of the
-- centre count as at it. false ranks by fertility there, as before.
local CENTRE_PREFERENCE = true;
local CENTRE_SLACK = 2;

-- Regions are compared by how many satisfying plots they hold, capped here,
-- so a region with one lone satisfying plot loses to one with several while
-- fertility still decides between well-stocked regions.
local REGION_ROBUSTNESS_CAP = 4;
-- With wide picks (chosen by SettlePlan), when every plot in the fertility
-- band would leave another region without a plot, the plots down to this many
-- percent below the best fertility are looked at too (BestCandidateForCiv).
local WIDE_BAND_PERCENT = 40;

local EMPTY_PROFILE = { CivType = "NONE", Tiers = {}, RequiredTiers = {}, StrongestTier = nil };

-- The neighbourhood fertility of a plot: the engine's per-plot fertility of
-- the plot and of every plot within FERTILITY_RING_RADIUS, the plot and its
-- first ring at double weight. Water plots count with their own (small)
-- value. Read once per candidate at planning time; nothing the picks change
-- (a bonus resource removed under a start, food and production added next
-- to it) lies within reach of a candidate that keeps the stock distance.
local function RingFertility(self, plot)
  local centerIndex = plot:GetIndex();
  local total = 2 * self:__BaseFertility(centerIndex);
  if FERTILITY_RING_RADIUS <= 0 then
    return total;
  end
  local centerX = plot:GetX();
  local centerY = plot:GetY();
  local seen = {};
  seen[centerIndex] = true;
  for dy = -FERTILITY_RING_RADIUS, FERTILITY_RING_RADIUS do
    for dx = -FERTILITY_RING_RADIUS, FERTILITY_RING_RADIUS do
      local other = Map.GetPlotXY(centerX, centerY, dx, dy, FERTILITY_RING_RADIUS * 2);
      if other ~= nil then
        local otherIndex = other:GetIndex();
        if seen[otherIndex] ~= true then
          seen[otherIndex] = true;
          local distance = Map.GetPlotDistance(centerIndex, otherIndex);
          if distance >= 1 and distance <= FERTILITY_RING_RADIUS then
            local weight = 1;
            if distance == 1 then
              weight = 2;
            end
            total = total + weight * self:__BaseFertility(otherIndex);
          end
        end
      end
    end
  end
  return total;
end

-- The centre of a region: the region's passable land plot nearest the
-- average of their hex coordinates, the lower plot index on a tie; nil when
-- the region has no passable land. On a map that wraps east-west the columns
-- are read from just after the widest run of columns holding none of the
-- region's land (the lowest such run on a tie), so a region across the seam
-- averages as one piece and a wide region is never folded; on a map that
-- does not wrap they are read as they are. All in integers (distances to the
-- average are compared multiplied by the plot count), so every machine
-- agrees.
local function RegionCentre(plotIndices)
  if plotIndices == nil then
    return nil;
  end
  local width = Map.GetGridSize();
  local wraps = true;
  if Map.IsWrapX ~= nil then
    wraps = (Map.IsWrapX() == true);
  end
  local plots = {};
  local used = {};
  for n = 1, #plotIndices do
    local plot = Map.GetPlotByIndex(plotIndices[n]);
    if plot ~= nil and plot:IsWater() ~= true and plot:IsImpassable() ~= true then
      plots[#plots + 1] = { PlotIndex = plotIndices[n], X = plot:GetX(), Y = plot:GetY() };
      used[plot:GetX()] = true;
    end
  end
  -- The column the unwrapped reading starts from.
  local cut = 0;
  if wraps then
    local bestStart = nil;
    local bestLength = 0;
    for start = 0, width - 1 do
      local before = (start - 1 + width) % width;
      if used[start] ~= true and used[before] == true then
        local length = 0;
        while length < width and used[(start + length) % width] ~= true do
          length = length + 1;
        end
        if length > bestLength then
          bestLength = length;
          bestStart = start;
        end
      end
    end
    if bestStart ~= nil then
      cut = (bestStart + bestLength) % width;
    end
  end
  local land = {};
  local sumQ = 0;
  local sumR = 0;
  for n = 1, #plots do
    local entry = plots[n];
    local x = entry.X;
    if wraps then
      x = (x - cut + width) % width;
    end
    local q = x - math.floor(entry.Y / 2);
    land[#land + 1] = { PlotIndex = entry.PlotIndex, Q = q, R = entry.Y };
    sumQ = sumQ + q;
    sumR = sumR + entry.Y;
  end
  local count = #land;
  local best = nil;
  local bestDistance = nil;
  for n = 1, count do
    local entry = land[n];
    local dq = count * entry.Q - sumQ;
    local dr = count * entry.R - sumR;
    local distance = math.max(math.abs(dq), math.abs(dr), math.abs(dq + dr));
    if bestDistance == nil or distance < bestDistance
      or (distance == bestDistance and entry.PlotIndex < best) then
      best = entry.PlotIndex;
      bestDistance = distance;
    end
  end
  return best;
end

-- For the offline tests.
RoseBetterStarts.RegionCentre = RegionCentre;
-- The neighbours of a plot a coast bias counts (sea water of a large enough
-- body), through the same tile reading the bias rules use.
RoseBetterStarts.CoastNeighbourCount = function(plotIndex)
  local nearby = CollectWithin(Map.GetPlotByIndex(plotIndex), 1);
  local count = 0;
  for n = 1, #nearby do
    if nearby[n].Distance == 1 and nearby[n].SeaWater then
      count = count + 1;
    end
  end
  return count;
end;

-- The region centres PlanMajorRegions found, by region index (for the log).
local RegionCentres = {};

-- A plot's distance from a region's recorded centre; -1 without one.
local function CentreDistanceOf(regionIndex, plotIndex)
  local centre = nil;
  if regionIndex ~= nil then
    centre = RegionCentres[regionIndex];
  end
  if centre == nil or plotIndex == nil then
    return -1;
  end
  return Map.GetPlotDistance(plotIndex, centre);
end

-- Valid plots of one region by neighbourhood fertility, then plot index; at
-- most MAX_CANDIDATES_PER_REGION of them. The engine's single-plot value
-- and its region-weighted value are kept for the log; each candidate's
-- distance from the region's centre (CentreDistance, 0 without a centre)
-- serves the centre preference. Returns the candidates and the centre.
local function CollectRegionCandidates(self, regionIndex, plotIndices)
  local candidates = {};
  if plotIndices == nil then
    return candidates, nil;
  end
  local centre = RegionCentre(plotIndices);

  -- Validity first (cheap engine checks), the ring value only for the
  -- plots that pass.
  local valid = {};
  for n = 1, #plotIndices do
    local plotIndex = plotIndices[n];
    local plot = Map.GetPlotByIndex(plotIndex);
    if plot ~= nil then
      local status, desert, desertOnly, edgeOnly = CheckPlot(self, plot);
      if status ~= "fail" then
        valid[#valid + 1] = {
          Plot = plot,
          PlotIndex = plotIndex,
          Y = plot:GetY(),
          Terrain = plot:GetTerrainType(),
          Fertility = RingFertility(self, plot),
          PlotFertility = self:__BaseFertility(plotIndex),
          Weighted = self:__WeightedFertility(plotIndex, regionIndex, true),
          Nearby = nil,
          Blocked = false,
          DesertOnly = desertOnly,
          DesertCount = desert,
          EdgeOnly = edgeOnly,
          NearWonder = NearNaturalWonder(self, plot),
          CentreDistance = (centre ~= nil) and Map.GetPlotDistance(plotIndex, centre) or 0
        };
      end
    end
  end
  table.sort(valid, function(left, right)
    if left.Fertility == right.Fertility then
      return left.PlotIndex < right.PlotIndex;
    end
    return left.Fertility > right.Fertility;
  end);

  for n = 1, #valid do
    if #candidates >= MAX_CANDIDATES_PER_REGION then
      break;
    end
    candidates[#candidates + 1] = valid[n];
  end

  return candidates, centre;
end

local function RobustnessKey(best)
  local count = best.SatisfyingCount or 0;
  if count > REGION_ROBUSTNESS_CAP then
    count = REGION_ROBUSTNESS_CAP;
  end
  return count;
end

-- Whether a civilization may take a candidate: every civilization may take
-- a plot that passes the stock checks; a plot that fails the stock desert
-- cap is open to a civilization whose DesertLimit covers its count, and a
-- plot outside the stock rows to one whose EdgePercent covers its row (a
-- plot failing both needs both).
local function AllowedFor(profile, candidate)
  if candidate.DesertOnly == true then
    local limit = profile.DesertLimit;
    if limit == nil or (candidate.DesertCount or 0) > limit then
      return false;
    end
  end
  if candidate.EdgeOnly == true then
    local percent = profile.EdgePercent;
    if percent == nil or not EdgeRowsAllowed(candidate.Y, percent) then
      return false;
    end
  end
  return true;
end

-- A civilization's tile bonus at a candidate: its bonus value for the plot's
-- own terrain (double weight) and for each plot within the bonus distance
-- (double weight in the first ring), from the cached nearby tiles.
local function TileBonusFor(profile, candidate)
  local bonus = profile.TileBonus;
  if bonus == nil then
    return 0;
  end
  local total = 0;
  local own = bonus.ByIndex[candidate.Terrain];
  if own ~= nil then
    total = total + 2 * own;
  end
  local nearby = candidate.Nearby or {};
  for n = 1, #nearby do
    local entry = nearby[n];
    if entry.Distance <= bonus.MaxDistance and entry.Distance <= FERTILITY_RING_RADIUS then
      local value = bonus.ByIndex[entry.Terrain];
      if value ~= nil then
        local weight = 1;
        if entry.Distance == 1 then
          weight = 2;
        end
        total = total + weight * value;
      end
    end
  end
  return total;
end

-- A candidate's distance from its region's centre, less CENTRE_SLACK.
local function CentreKey(entry)
  local distance = entry.Candidate.CentreDistance or 0;
  if distance <= CENTRE_SLACK then
    return 0;
  end
  return distance - CENTRE_SLACK;
end

-- The best candidate for a profile with the given enforced tiers; with
-- placedPlots, only candidates that keep the stock distance from them.
-- Plots meeting the most enforced tiers come first (all of them when
-- possible); among them, the plots within the preference band of the best
-- fertility compete by preference score, then (CENTRE_PREFERENCE) nearness
-- to the region's centre, then fertility, then plot index.
-- The result carries BestFertility (the fertility the civilization could
-- have had without preferences), MetCount (the enforced tiers met) and
-- SatisfyingCount (plots at that level). With a crowding function (pick
-- time), the plots within the band are compared by the regions they would
-- box in before the preference score, and by the share of other regions'
-- satisfying plots they block after it. With wide, when every plot in the
-- band boxes a region in, the plots below it (WIDE_BAND_PERCENT) that box in fewer
-- replace the band: those within a band of the most fertile of them compete
-- as above, and the result carries Widened.
local function BestCandidateForCiv(profile, candidates, placedPlots, limit, enforcedTiers, crowding, wide)
  local evaluated = {};
  local bestMet = -1;

  for n = 1, #candidates do
    local candidate = candidates[n];
    if AllowedFor(profile, candidate) and (placedPlots == nil or FarFromPlaced(candidate.PlotIndex, placedPlots, limit)) then
      if candidate.Nearby == nil then
        candidate.Nearby = CollectWithin(candidate.Plot, TERRAIN_RANGE);
      end
      local flags, score, counts = EvaluatePlot(profile, candidate.Plot, candidate.Nearby);
      local satisfied, met = TiersMet(flags, enforcedTiers);
      if met > bestMet then
        bestMet = met;
      end
      local requiredCount = 0;
      if enforcedTiers[1] ~= nil then
        requiredCount = counts[enforcedTiers[1]] or 0;
      end
      local bonus = TileBonusFor(profile, candidate);
      evaluated[#evaluated + 1] = {
        Candidate = candidate,
        Satisfied = satisfied,
        MetCount = met,
        Score = score,
        Fertility = candidate.Fertility + bonus,
        Bonus = bonus,
        PlotIndex = candidate.PlotIndex,
        RequiredCount = requiredCount
      };
    end
  end
  if #evaluated == 0 then
    return nil;
  end

  local satisfyingCount = 0;
  for n = 1, #evaluated do
    local entry = evaluated[n];
    if entry.MetCount == bestMet then
      satisfyingCount = satisfyingCount + 1;
    end
  end

  -- On a Balanced start, plots near a natural wonder count only when no plot
  -- at the best level is clear of one (biases outrank the distance).
  local clearAtLevel = false;
  for n = 1, #evaluated do
    local entry = evaluated[n];
    if entry.MetCount == bestMet and entry.Candidate.NearWonder ~= true then
      clearAtLevel = true;
      break;
    end
  end
  local function AtLevel(entry)
    return entry.MetCount == bestMet and (not clearAtLevel or entry.Candidate.NearWonder ~= true);
  end

  local bestFertility = nil;
  for n = 1, #evaluated do
    local entry = evaluated[n];
    if AtLevel(entry) and (bestFertility == nil or entry.Fertility > bestFertility) then
      bestFertility = entry.Fertility;
    end
  end

  local contenders = {};
  for n = 1, #evaluated do
    local entry = evaluated[n];
    if AtLevel(entry) and InBand(entry.Fertility, bestFertility) then
      entry.Boxes = 0;
      entry.Damage = 0;
      if crowding ~= nil then
        entry.Boxes, entry.Damage = crowding(entry.Candidate);
      end
      contenders[#contenders + 1] = entry;
    end
  end

  local widened = false;
  if wide == true and crowding ~= nil and bestFertility > 0 then
    local fewest = nil;
    for n = 1, #contenders do
      if fewest == nil or contenders[n].Boxes < fewest then
        fewest = contenders[n].Boxes;
      end
    end
    if fewest > 0 then
      local wider = {};
      local widerBest = nil;
      for n = 1, #evaluated do
        local entry = evaluated[n];
        if AtLevel(entry) and not InBand(entry.Fertility, bestFertility)
          and entry.Fertility * 100 >= bestFertility * (100 - WIDE_BAND_PERCENT) then
          entry.Boxes, entry.Damage = crowding(entry.Candidate);
          if entry.Boxes < fewest then
            fewest = entry.Boxes;
            wider = {};
            widerBest = nil;
            widened = true;
          end
          if widened and entry.Boxes == fewest then
            wider[#wider + 1] = entry;
            if widerBest == nil or entry.Fertility > widerBest then
              widerBest = entry.Fertility;
            end
          end
        end
      end
      if widened then
        contenders = {};
        for n = 1, #wider do
          if InBand(wider[n].Fertility, widerBest) then
            contenders[#contenders + 1] = wider[n];
          end
        end
      end
    end
  end

  local best = nil;
  for n = 1, #contenders do
    local entry = contenders[n];
    local better = false;
    if best == nil then
      better = true;
    elseif entry.Boxes ~= best.Boxes then
      better = entry.Boxes < best.Boxes;
    elseif entry.Score ~= best.Score then
      better = entry.Score > best.Score;
    elseif entry.Damage ~= best.Damage then
      better = entry.Damage < best.Damage;
    elseif CENTRE_PREFERENCE and CentreKey(entry) ~= CentreKey(best) then
      better = CentreKey(entry) < CentreKey(best);
    elseif entry.Fertility ~= best.Fertility then
      better = entry.Fertility > best.Fertility;
    else
      better = entry.PlotIndex < best.PlotIndex;
    end
    if better then
      best = entry;
    end
  end
  best.BestFertility = bestFertility;
  best.SatisfyingCount = satisfyingCount;
  best.Widened = widened;
  return best;
end

-- The greedy region comparison: true when left ranks above right.
local function BetterRegion(left, right)
  if left.Satisfied ~= right.Satisfied then
    return left.Satisfied == true;
  elseif (left.Level or 0) ~= (right.Level or 0) then
    return (left.Level or 0) > (right.Level or 0);
  elseif left.MetCount ~= right.MetCount then
    return left.MetCount > right.MetCount;
  elseif RobustnessKey(left) ~= RobustnessKey(right) then
    return RobustnessKey(left) > RobustnessKey(right);
  elseif left.BestFertility ~= right.BestFertility then
    return left.BestFertility > right.BestFertility;
  elseif left.Score ~= right.Score then
    return left.Score > right.Score;
  elseif left.Fertility ~= right.Fertility then
    return left.Fertility > right.Fertility;
  end
  return false;
end

local function CompareCivs(left, right)
  local leftRequired = (#left.Enforced > 0);
  local rightRequired = (#right.Enforced > 0);
  if leftRequired ~= rightRequired then
    return leftRequired;
  end
  if leftRequired then
    -- A human with a bias to meet picks before an AI with one.
    if left.Human ~= right.Human then
      return left.Human;
    end
    if left.Options ~= right.Options then
      return left.Options < right.Options;
    end
    if left.Profile.StrongestTier ~= right.Profile.StrongestTier then
      return left.Profile.StrongestTier < right.Profile.StrongestTier;
    end
  end
  if left.Key ~= right.Key then
    return left.Key < right.Key;
  end
  return left.PlayerID < right.PlayerID;
end

local function GetSeed()
  if RoseBetterStarts.GetMapSeed ~= nil then
    return RoseBetterStarts.GetMapSeed();
  end
  return 0;
end

local function GetKey(seed, playerID, listIndex)
  if RoseBetterStarts.GetTieBreakKey ~= nil then
    return RoseBetterStarts.GetTieBreakKey(seed, playerID + 1, 7, listIndex);
  end
  return listIndex;
end

-- The rule a civilization is judged by in a region: a civilization with a
-- strict profile by that one when the region satisfies it, by the standard
-- profile otherwise. Returns the profile, the enforcement mode and the level.
local function RuleInRegion(civ, regionIndex)
  if civ.Strict ~= nil and civ.EnforceMode == "all" and regionIndex ~= nil then
    local best = civ.BestByRegion[regionIndex];
    if best ~= nil and best.Level == 2 then
      return civ.Strict, "strict", "strict";
    end
    return civ.Profile, civ.EnforceMode, "standard";
  end
  return civ.Profile, civ.EnforceMode, "-";
end

-- Gives an entry its region: the rule that applies there, the region's
-- candidates and the plots that satisfy its civilization's enforced tiers
-- (every valid plot for an unenforced one): what the look-ahead protects for
-- this region while earlier regions pick.
local function SetEntryRegion(entry, civ, regionIndex, candidates)
  entry.Civ = civ;
  entry.Enforced = civ.Enforced;
  entry.Profile, entry.EnforceMode, entry.Level = RuleInRegion(civ, regionIndex);
  entry.Region = regionIndex;
  entry.Candidates = candidates;

  local satisfying = {};
  local satisfyingBase = nil;
  if entry.Profile.Base ~= nil then
    satisfyingBase = {};
  end
  for c = 1, #candidates do
    local candidate = candidates[c];
    local keep = AllowedFor(entry.Profile, candidate);
    if keep and #entry.Enforced > 0 then
      if candidate.Nearby == nil then
        candidate.Nearby = CollectWithin(candidate.Plot, TERRAIN_RANGE);
      end
      local flags = EvaluatePlot(entry.Profile, candidate.Plot, candidate.Nearby);
      keep = TiersMet(flags, entry.Enforced);
      if satisfyingBase ~= nil and not keep then
        -- Plots that meet the standard rule but not the strict one: the
        -- look-ahead's second line of protection for this region.
        local baseFlags = EvaluatePlot(entry.Profile.Base, candidate.Plot, candidate.Nearby);
        if TiersMet(baseFlags, entry.Enforced) then
          satisfyingBase[#satisfyingBase + 1] = candidate;
        end
      end
    end
    if keep then
      satisfying[#satisfying + 1] = candidate;
    end
  end
  entry.Satisfying = satisfying;
  entry.SatisfyingBase = satisfyingBase;
  return entry;
end

-- Plans every major's region. Called once, from the first __SetStartMajor
-- call, when the stock script has built majorList and divided the regions
-- but placed nobody yet. The plot inside each region is chosen later, when
-- the stock loop reaches that region (RoseSetStartMajor), so the stock
-- distance check sees exactly the starts the stock pick would have seen.
local function PlanMajorRegions(self, firstRegionIndex, firstRegionPlots)
  local profiles = LoadBiasProfiles();
  local seed = GetSeed();
  local regionCount = self.iNumMajorCivs;
  local regions = {};
  local candidateTotal = 0;
  Bias.StockStartRows = { Min = self.uiStartMinY or 0, Max = self.uiStartMaxY or 0 };
  RegionCentres = {};
  Bias.SeaSizes = nil;
  Bias.NaturalWonderPlots = nil;
  Bias.BalancedStart = (self.uiStartConfig == 1);

  for r = 0, regionCount - 1 do
    local plotIndices = nil;
    if r == firstRegionIndex then
      plotIndices = firstRegionPlots;
    else
      plotIndices = StartPositioner.GetMajorCivStartPlots(r);
    end
    local candidates, centre = CollectRegionCandidates(self, r, plotIndices);
    RegionCentres[r] = centre;
    candidateTotal = candidateTotal + #candidates;
    regions[r] = { Index = r, Candidates = candidates, Plots = plotIndices };
    local weightedPositive = 0;
    local desertOnly = 0;
    local edgeOnly = 0;
    for n = 1, #candidates do
      if (candidates[n].Weighted or 0) > 0 then
        weightedPositive = weightedPositive + 1;
      end
      if candidates[n].DesertOnly then
        desertOnly = desertOnly + 1;
      end
      if candidates[n].EdgeOnly then
        edgeOnly = edgeOnly + 1;
      end
    end
    local plotCount = 0;
    if plotIndices ~= nil then
      plotCount = #plotIndices;
    end
    print(
      "RBS_BIAS_REGION region=" .. tostring(r)
      .. " plots=" .. tostring(plotCount)
      .. " candidates=" .. tostring(#candidates)
      .. " weighted_positive=" .. tostring(weightedPositive)
      .. " desert_only=" .. tostring(desertOnly)
      .. " edge_only=" .. tostring(edgeOnly)
      .. " centre=" .. tostring(centre or -1)
    );
  end

  print(
    "RBS_BIAS_BEGIN version=" .. tostring(BIAS_VERSION)
    .. " majors=" .. tostring(regionCount)
    .. " regions=" .. tostring(regionCount)
    .. " candidates=" .. tostring(candidateTotal)
    .. " always_required_max_tier=" .. tostring(ALWAYS_REQUIRED_MAX_TIER)
    .. " strongest_required_max_tier=" .. tostring(STRONGEST_REQUIRED_MAX_TIER)
    .. " band=" .. tostring(PREFERENCE_BAND_PERCENT)
  );

  -- Each civilization's best candidate per region, evaluated once (no
  -- distance check at planning time, so the greedy pass can reuse it).
  local civs = {};
  for listIndex = 1, regionCount do
    local playerID = self.majorList[listIndex];
    local civType = "UNKNOWN";
    if PlayerConfigurations ~= nil and PlayerConfigurations[playerID] ~= nil then
      civType = PlayerConfigurations[playerID]:GetCivilizationTypeName() or "UNKNOWN";
    end
    -- From the shared lobby configuration, the same on every machine.
    local human = false;
    if PlayerConfigurations ~= nil and PlayerConfigurations[playerID] ~= nil
      and PlayerConfigurations[playerID].IsHuman ~= nil then
      human = (PlayerConfigurations[playerID]:IsHuman() == true);
    end
    local profile = profiles[civType] or EMPTY_PROFILE;
    local required = profile.RequiredTiers;
    local strongest = {};
    if profile.StrongestTier ~= nil then
      strongest[1] = profile.StrongestTier;
    end

    -- Regions with a valid plot meeting every required tier, and regions
    -- meeting the strongest tier alone (the fallback requirement).
    local bestAll = {};
    local optionsAll = 0;
    local bestStrong = {};
    local optionsStrong = 0;
    for r = 0, regionCount - 1 do
      local best = BestCandidateForCiv(profile, regions[r].Candidates, nil, 0, required);
      bestAll[r] = best;
      if #required > 0 and best ~= nil and best.Satisfied then
        optionsAll = optionsAll + 1;
      end
      if #required > 1 then
        best = BestCandidateForCiv(profile, regions[r].Candidates, nil, 0, strongest);
      end
      bestStrong[r] = best;
      if #strongest > 0 and best ~= nil and best.Satisfied then
        optionsStrong = optionsStrong + 1;
      end
    end

    -- The strict profile (a raised minimum) ranks above the
    -- standard one: a region's record is its strict best when that is
    -- satisfied (Level 2), else its standard best (Level 1 when satisfied,
    -- 0 otherwise), so the plan prefers a strict region, then a standard
    -- one, and never trades the standard one for a region with nothing.
    local optionsStrict = 0;
    local strictProfile = profile.Strict;
    if strictProfile ~= nil and #required > 0 and optionsAll > 0 then
      local merged = {};
      for r = 0, regionCount - 1 do
        local strictBest = BestCandidateForCiv(strictProfile, regions[r].Candidates, nil, 0, required);
        local chosen = bestAll[r];
        local level = 0;
        if strictBest ~= nil and strictBest.Satisfied then
          chosen = strictBest;
          level = 2;
          optionsStrict = optionsStrict + 1;
        elseif chosen ~= nil and chosen.Satisfied then
          level = 1;
        end
        if chosen ~= nil then
          chosen.Level = level;
        end
        merged[r] = chosen;
      end
      bestAll = merged;
    end

    local enforced = {};
    local enforceMode = "no";
    local bestByRegion = bestAll;
    local options = 0;
    if #required > 0 and optionsAll > 0 then
      enforced = required;
      enforceMode = "all";
      options = optionsAll;
    elseif #strongest > 0 and optionsStrong > 0 then
      enforced = strongest;
      enforceMode = "strongest";
      bestByRegion = bestStrong;
      options = optionsStrong;
    elseif #required > 0 then
      -- Nothing enforceable on this map: evaluate with no requirement, so
      -- the pick is by fertility and preference like an unbiased civ's.
      bestByRegion = {};
      for r = 0, regionCount - 1 do
        bestByRegion[r] = BestCandidateForCiv(profile, regions[r].Candidates, nil, 0, enforced);
      end
    end

    civs[#civs + 1] = {
      ListIndex = listIndex,
      PlayerID = playerID,
      CivType = civType,
      Profile = profile,
      Enforced = enforced,
      EnforceMode = enforceMode,
      BestByRegion = bestByRegion,
      Options = options,
      OptionsAll = optionsAll,
      OptionsStrongest = optionsStrong,
      OptionsStrict = optionsStrict,
      Strict = strictProfile,
      Human = human,
      Key = GetKey(seed, playerID, listIndex)
    };
  end
  table.sort(civs, CompareCivs);

  -- The best free region for a civilization: the greedy choice. Every free
  -- region without a valid plot ranks last (the stock pick decides there).
  local function ChooseRegion(civ, regionUsed)
    local chosenRegion = nil;
    local chosenBest = nil;
    for r = 0, regionCount - 1 do
      if regionUsed[r] ~= true then
        local best = civ.BestByRegion[r];
        if best ~= nil and (chosenBest == nil or BetterRegion(best, chosenBest)) then
          chosenRegion = r;
          chosenBest = best;
        end
      end
    end
    if chosenRegion == nil then
      for r = 0, regionCount - 1 do
        if regionUsed[r] ~= true then
          chosenRegion = r;
          break;
        end
      end
    end
    return chosenRegion;
  end

  -- Greedy pass: each civilization, in order, takes the best free region.
  local greedyRegion = {};
  local regionUsed = {};
  for n = 1, #civs do
    local r = ChooseRegion(civs[n], regionUsed);
    greedyRegion[n] = r;
    if r ~= nil then
      regionUsed[r] = true;
    end
  end

  -- Matching pass: a civilization the greedy pass left without a satisfying
  -- region looks for one through augmenting paths (a civilization on the
  -- path moves only to another region that satisfies it), so the number of
  -- civilizations with a satisfying region is the largest possible. Seeded
  -- with the greedy result, so nothing moves unless a civilization gains.
  local function Satisfies(civ, r)
    local best = civ.BestByRegion[r];
    return #civ.Enforced > 0 and best ~= nil and best.Satisfied == true;
  end
  local orders = {};
  for n = 1, #civs do
    local civ = civs[n];
    local list = {};
    for r = 0, regionCount - 1 do
      if Satisfies(civ, r) then
        list[#list + 1] = r;
      end
    end
    table.sort(list, function(a, b)
      local left = civ.BestByRegion[a];
      local right = civ.BestByRegion[b];
      if BetterRegion(left, right) then
        return true;
      elseif BetterRegion(right, left) then
        return false;
      end
      return a < b;
    end);
    orders[n] = list;
  end
  local owner = {};
  local matched = {};
  for n = 1, #civs do
    local r = greedyRegion[n];
    if r ~= nil and Satisfies(civs[n], r) then
      owner[r] = n;
      matched[n] = r;
    end
  end
  local function Augment(n, seen)
    local list = orders[n];
    for k = 1, #list do
      local r = list[k];
      if seen[r] ~= true then
        seen[r] = true;
        if owner[r] == nil or Augment(owner[r], seen) then
          owner[r] = n;
          matched[n] = r;
          return true;
        end
      end
    end
    return false;
  end
  for n = 1, #civs do
    if matched[n] == nil and #orders[n] > 0 then
      Augment(n, {});
    end
  end

  -- Final regions: matched civilizations keep their matched region; the
  -- others choose among the rest, in order, as in the greedy pass.
  regionUsed = {};
  local finalRegion = {};
  for n = 1, #civs do
    if matched[n] ~= nil then
      finalRegion[n] = matched[n];
      regionUsed[matched[n]] = true;
    end
  end
  for n = 1, #civs do
    if finalRegion[n] == nil then
      local r = ChooseRegion(civs[n], regionUsed);
      finalRegion[n] = r;
      if r ~= nil then
        regionUsed[r] = true;
      end
    end
  end

  local plan = { ByRegion = {}, ByListIndex = {}, Order = {}, RegionCount = regionCount, Civs = civs, Regions = regions };

  for n = 1, #civs do
    local civ = civs[n];
    local chosenRegion = finalRegion[n];
    local planLabel = "greedy";
    if chosenRegion ~= greedyRegion[n] then
      planLabel = "matched";
    end
    local _, entryMode, entryLevel = RuleInRegion(civ, chosenRegion);

    print(
      "RBS_BIAS player=" .. tostring(civ.PlayerID)
      .. " civ=" .. tostring(civ.CivType)
      .. " order=" .. tostring(n)
      .. " tiers=" .. TierLabel(civ.Profile)
      .. " required=" .. TierListLabel(civ.Profile.RequiredTiers)
      .. " enforced=" .. tostring(entryMode)
      .. " options=" .. tostring(civ.Options)
      .. " options_all=" .. tostring(civ.OptionsAll)
      .. " options_strongest=" .. tostring(civ.OptionsStrongest)
      .. " options_strict=" .. tostring(civ.OptionsStrict)
      .. " region=" .. tostring(chosenRegion or -1)
      .. " plan=" .. planLabel
      .. " level=" .. entryLevel
      .. " human=" .. YesNo(civ.Human)
    );

    plan.Order[#plan.Order + 1] = civ.ListIndex;
    if chosenRegion ~= nil then
      local entry = {
        ListIndex = civ.ListIndex,
        PlayerID = civ.PlayerID,
        CivType = civ.CivType,
        Plot = nil,
        BasePlot = nil,
        Satisfied = false,
        Score = 0,
        Fertility = 0,
        BestFertility = 0,
        RequiredCount = 0,
        Mode = "BASE",
        Forced = false
      };
      SetEntryRegion(entry, civ, chosenRegion, regions[chosenRegion].Candidates);
      plan.ByRegion[chosenRegion] = entry;
      plan.ByListIndex[civ.ListIndex] = entry;
    end
  end

  return plan;
end

-- For the parts loaded after this one.
Bias.EMPTY_PROFILE = EMPTY_PROFILE;
Bias.RingFertility = RingFertility;
Bias.CentreDistanceOf = CentreDistanceOf;
Bias.AllowedFor = AllowedFor;
Bias.TileBonusFor = TileBonusFor;
Bias.BestCandidateForCiv = BestCandidateForCiv;
Bias.GetSeed = GetSeed;
Bias.SetEntryRegion = SetEntryRegion;
Bias.PlanMajorRegions = PlanMajorRegions;
