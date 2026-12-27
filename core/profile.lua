-- core/profile.lua — Style profile loader and validator (Sierra / LucasArts / Revolution)

local M = {}

local VALID_VERB_BAR = { always = true, none = true }
local VALID_CURSOR = { verb = true, smart2 = true, smart1 = true, sentence = true, fp_nav = true }
local VALID_INV_STYLE = { grid = true, bar = true, panel = true }
local VALID_DIALOGUE = { topic_popup = true, tree = true, closeup_tree = true }
local VALID_SCHEDULE = { off = true, scripted = true, autonomous = true }
local VALID_SCENE_KIND = { narration = true, cutscene = true, closeup = true, choice = true, ending = true }

function M.validate(profile)
  local errs = {}
  if type(profile) ~= "table" then
    return false, { "profile must be a table" }
  end
  if type(profile.id) ~= "string" or profile.id == "" then
    errs[#errs + 1] = "missing or invalid profile.id"
  end
  if type(profile.label) ~= "string" or profile.label == "" then
    errs[#errs + 1] = "missing or invalid profile.label"
  end
  if type(profile.resolution) ~= "table"
    or type(profile.resolution.w) ~= "number" or profile.resolution.w <= 0
    or type(profile.resolution.h) ~= "number" or profile.resolution.h <= 0 then
    errs[#errs + 1] = "invalid profile.resolution (expected {w>0, h>0})"
  end
  if type(profile.verbs) ~= "table" then
    errs[#errs + 1] = "missing profile.verbs table"
  else
    for i, v in ipairs(profile.verbs) do
      if type(v) ~= "table" or type(v.id) ~= "string" or v.id == "" then
        errs[#errs + 1] = "invalid verb entry at index " .. tostring(i)
      end
    end
  end
  if not VALID_VERB_BAR[profile.verb_bar] then
    errs[#errs + 1] = "invalid profile.verb_bar: " .. tostring(profile.verb_bar)
  end
  if not VALID_CURSOR[profile.cursor] then
    errs[#errs + 1] = "invalid profile.cursor: " .. tostring(profile.cursor)
  end
  if type(profile.inventory) ~= "table" then
    errs[#errs + 1] = "missing profile.inventory table"
  else
    if type(profile.inventory.slots) ~= "number" or profile.inventory.slots < 0 then
      errs[#errs + 1] = "invalid profile.inventory.slots"
    end
    if not VALID_INV_STYLE[profile.inventory.style] then
      errs[#errs + 1] = "invalid profile.inventory.style: " .. tostring(profile.inventory.style)
    end
  end
  if not VALID_DIALOGUE[profile.dialogue] then
    errs[#errs + 1] = "invalid profile.dialogue: " .. tostring(profile.dialogue)
  end
  if not VALID_SCHEDULE[profile.schedule] then
    errs[#errs + 1] = "invalid profile.schedule: " .. tostring(profile.schedule)
  end
  if type(profile.death) ~= "table" or type(profile.death.enabled) ~= "boolean" then
    errs[#errs + 1] = "invalid profile.death (expected {enabled=boolean})"
  end
  if profile.movement ~= nil and profile.movement ~= "room" and profile.movement ~= "grid" then
    errs[#errs + 1] = "invalid profile.movement: " .. tostring(profile.movement)
  end
  if profile.combat ~= nil and profile.combat ~= "none" and profile.combat ~= "turn_based" then
    errs[#errs + 1] = "invalid profile.combat: " .. tostring(profile.combat)
  end
  if profile.default_scene_kind ~= nil and not VALID_SCENE_KIND[profile.default_scene_kind] then
    errs[#errs + 1] = "invalid profile.default_scene_kind: " .. tostring(profile.default_scene_kind)
  end
  if profile.verb_bar == "none" and profile.cursor == "verb" then
    errs[#errs + 1] = "cursor='verb' requires verb_bar='always'"
  end
  return #errs == 0, errs
end

function M.load(name_or_table)
  local prof
  if type(name_or_table) == "table" then
    prof = name_or_table
  elseif type(name_or_table) == "string" and name_or_table ~= "" then
    local mod_name = "core.profiles." .. name_or_table
    local ok, res = pcall(require, mod_name)
    if not ok then
      return nil, "failed to load profile '" .. name_or_table .. "': " .. tostring(res)
    end
    prof = res
  else
    return nil, "profile name or table required"
  end

  local ok, errs = M.validate(prof)
  if not ok then
    return nil, "invalid profile: " .. table.concat(errs, "; ")
  end
  return prof, nil
end

return M
