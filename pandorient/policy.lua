local M = {}

local presets = {
  auto = {direction = "auto", traversal = "all", reset_role = true},
  opaque = {direction = "preserve", traversal = "none", role = "literal", opaque = true},
  transparent = {direction = "inherit", traversal = "all", reset_role = true},
  literal = {direction = "preserve", traversal = "none", role = "literal"},
  ltr = {direction = "ltr"},
  rtl = {direction = "rtl"},
}

local names = {
  ["mode"] = {"mode", presets},
  ["direction"] = {"direction", {auto = true, ltr = true, rtl = true, inherit = true, preserve = true}},
  ["traversal"] = {"traversal", {all = true, none = true, selective = true}},
  ["content-role"] = {"role", {prose = true, container = true, literal = true, layout = true, mixed = true}},
  ["strategy"] = {"strategy", {["first-strong"] = true, dominant = true, hybrid = true}},
  ["hybrid-threshold"] = {"threshold"},
}
local setting_order = {"mode", "direction", "traversal", "content-role", "strategy", "hybrid-threshold"}

local function invalid(path, expected)
  error(path .. ": expected " .. expected, 0)
end

local function scalar(value, path)
  if type(value) == "string" then return value end
  if pandoc.utils.type(value) == "Inlines" and #value == 1 and value[1].tag == "Str" then
    return value[1].text
  end
  invalid(path, "a plain scalar")
end

local function mapping(value, path)
  if pandoc.utils.type(value) ~= "table" then invalid(path, "a map") end
  return value
end

local function setting(value, name, path)
  local choices = names[name][2]
  local text = scalar(value, path)
  if choices then
    if choices[text] then return text end
    invalid(path, "a recognized " .. name)
  end
  local number = text:match("^%d+%.?%d*$") and tonumber(text)
  if number and 0.5 <= number and number <= 1 then return number end
  invalid(path, "a decimal from 0.50 to 1.00")
end

local function settings(get, path, default_role)
  local result = {}
  for _, name in ipairs(setting_order) do
    local value = get(name)
    if value ~= nil then
      local parsed = setting(value, name, path .. name)
      if name == "mode" then
        for key, field in pairs(presets[parsed]) do result[key] = field end
        if result.reset_role then result.role = default_role end
      else
        result[names[name][1]] = parsed
        if name == "content-role" then result.explicit_role = true end
      end
    end
  end
  return result
end

function M.read(meta)
  local input = meta.pandorient
  local result = {enabled = true, strategy = "hybrid", threshold = 0.60, classes = {}, unknown = "opaque"}
  if input == nil then return result end
  mapping(input, "pandorient")
  if input.enabled ~= nil then
    local enabled = input.enabled
    if type(enabled) ~= "boolean" then
      enabled = scalar(enabled, "pandorient.enabled")
      if enabled ~= "true" and enabled ~= "false" then invalid("pandorient.enabled", "true or false") end
    end
    if enabled == false or enabled == "false" then return {enabled = false} end
  end
  if input.detection ~= nil then
    local detection = mapping(input.detection, "pandorient.detection")
    for _, name in ipairs({"strategy", "hybrid-threshold"}) do
      if detection[name] ~= nil then
        result[names[name][1]] = setting(detection[name], name, "pandorient.detection." .. name)
      end
    end
  end
  if input["unknown-class"] ~= nil then
    result.unknown = scalar(input["unknown-class"], "pandorient.unknown-class")
    if result.unknown ~= "opaque" and result.unknown ~= "transparent" then
      invalid("pandorient.unknown-class", "opaque or transparent")
    end
  end
  if input.classes ~= nil then
    for class, fields in pairs(mapping(input.classes, "pandorient.classes")) do
      local path = "pandorient.classes." .. class
      mapping(fields, path)
      result.classes[class] = settings(function(name) return fields[name] end, path .. ".")
    end
  end
  return result
end

local defaults = {}
local function catalog(roles, role, direction, traversal)
  for tag in roles:gmatch("%S+") do
    defaults[tag] = {role = role, direction = direction, traversal = traversal}
  end
end
catalog("Para Plain Header LineBlock", "prose", "auto", "all")
catalog("Div BlockQuote BulletList OrderedList DefinitionList Note", "container", "inherit", "all")
catalog("Emph Strong Underline Strikeout Superscript Subscript SmallCaps Span", "prose", "inherit", "all")
catalog("Link Quoted Cite", "prose", "auto", "all")
catalog("Table TableHead TableBody TableFoot Row Cell", "layout", "inherit", "all")
catalog("Figure", "mixed", "inherit", "all")
catalog("Code Math", "literal", "ltr", "none")

local transparent_classes = {
  references = true, ["csl-bib-body"] = true, ["hanging-indent"] = true, ["csl-entry"] = true,
}
local precedence = {none = 3, selective = 2, all = 1}

local function merge_classes(node, kind, options, baseline, reopen)
  local result, conflicts = {}, {}
  local custom = kind == "Div" or kind == "Span"
  for _, name in ipairs(node.classes or {}) do
    local rule = options.classes[name]
    if not rule then
      if custom and options.unknown == "opaque" and not (kind == "Div" and transparent_classes[name]) then
        result.opaque = true
      end
    elseif rule.opaque and not reopen then
      result.opaque = true
    else
      for _, key in ipairs({"traversal", "direction", "role", "strategy", "threshold"}) do
        local value = rule[key]
        if rule.opaque then value = key == "role" and rule.explicit_role and rule.role or nil end
        if key == "role" and rule.reset_role and not value then value = baseline.role end
        if value ~= nil then
          local previous = result[key]
          if not previous then
            result[key] = value
          elseif previous ~= value then
            if key == "traversal" then
              if precedence[value] > precedence[previous] then result[key] = value end
            else
              conflicts[key] = true
            end
          end
        end
      end
    end
  end
  return result, conflicts
end

function M.known_direction(value)
  if pandoc.utils.type(value) == "Inlines" and #value == 1 and value[1].tag == "Str" then
    value = value[1].text
  end
  if value == "ltr" or value == "rtl" then return value end
end

function M.resolve(node, options, context, kind)
  kind = kind or node.tag
  local baseline = defaults[kind]
  if not baseline then return {opaque = true} end
  local attributes = node.attributes or {}
  local local_rule = settings(function(name) return attributes["bidi-" .. name] end, "bidi-", baseline.role)
  local local_open = local_rule.traversal == "all" or local_rule.traversal == "selective"
  local registered, conflicts = merge_classes(node, kind, options, baseline, local_open and not local_rule.opaque)
  local opaque = local_rule.opaque or (registered.opaque and not local_open)
    or (conflicts.role and not local_rule.role)
  local role = local_rule.role or registered.role or baseline.role
  local traversal = local_rule.traversal or registered.traversal or baseline.traversal
  if role == "literal" then traversal = "none" end
  local direction = local_rule.direction or (conflicts.direction and "preserve")
    or registered.direction or baseline.direction
  local inherited_strategy = local_rule.strategy or context.local_strategy
  local inherited_threshold = local_rule.threshold or context.local_threshold
  return {
    opaque = opaque,
    role = role,
    traversal = traversal,
    direction = direction,
    explicit = attributes.dir,
    strategy = inherited_strategy or (not conflicts.strategy and registered.strategy) or options.strategy,
    threshold = inherited_threshold or (not conflicts.threshold and registered.threshold) or options.threshold,
    local_strategy = inherited_strategy,
    local_threshold = inherited_threshold,
  }
end

function M.context(resolved, direction)
  return {direction = direction, local_strategy = resolved.local_strategy, local_threshold = resolved.local_threshold}
end

return M
