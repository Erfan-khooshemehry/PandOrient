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

local function boolean(value, path, default)
  if value == nil then return default end
  if type(value) == "boolean" then return value end
  local text = scalar(value, path)
  if text == "true" or text == "false" then return text == "true" end
  invalid(path, "true or false")
end

local grandfathered = {}
for tag in ("en-gb-oed i-ami i-bnn i-default i-enochian i-hak i-klingon i-lux i-mingo i-navajo "
    .. "i-pwn i-tao i-tay i-tsu sgn-be-fr sgn-be-nl sgn-ch-de art-lojban cel-gaulish "
    .. "no-bok no-nyn zh-guoyu zh-hakka zh-min zh-min-nan zh-xiang"):gmatch("%S+") do
  grandfathered[tag] = true
end

local function well_formed_tag(tag)
  tag = tag:lower()
  if grandfathered[tag] then return true end
  if not tag:match("^[a-z][a-z0-9%-]*$") or tag:find("--", 1, true) or tag:sub(-1) == "-" then
    return false
  end
  local parts = {}
  for part in tag:gmatch("[^-]+") do
    if #part > 8 then return false end
    parts[#parts + 1] = part
  end
  local first = parts[1]
  if first == "x" then return #parts > 1 end
  if #first < 2 or not first:match("^[a-z]+$") then return false end
  local i = 2
  if #first <= 3 then
    while i <= 4 and parts[i] and parts[i]:match("^[a-z][a-z][a-z]$") do i = i + 1 end
  end
  if parts[i] and parts[i]:match("^[a-z][a-z][a-z][a-z]$") then i = i + 1 end
  if parts[i] and (parts[i]:match("^[a-z][a-z]$") or parts[i]:match("^%d%d%d$")) then i = i + 1 end
  local variants = {}
  while parts[i] and (#parts[i] >= 5 or (#parts[i] == 4 and parts[i]:match("^%d"))) do
    if variants[parts[i]] then return false end
    variants[parts[i]] = true
    i = i + 1
  end
  local extensions = {}
  while parts[i] and #parts[i] == 1 and parts[i] ~= "x" do
    local extension = parts[i]
    if extensions[extension] or not parts[i + 1] or #parts[i + 1] < 2 then return false end
    extensions[extension] = true
    repeat i = i + 1 until not parts[i + 1] or #parts[i + 1] == 1
    i = i + 1
  end
  return not parts[i] or (parts[i] == "x" and parts[i + 1] ~= nil)
end

function M.read(meta, unicode)
  local input = meta.pandorient
  local result = {
    enabled = true, strategy = "hybrid", threshold = 0.60, classes = {}, unknown = "opaque",
    direction = {enabled = true}, language = {enabled = false, scripts = {}},
  }
  if input == nil then return result end
  mapping(input, "pandorient")
  if not boolean(input.enabled, "pandorient.enabled", true) then return {enabled = false} end
  if input.direction ~= nil then
    local direction = mapping(input.direction, "pandorient.direction")
    result.direction.enabled = boolean(direction.enabled, "pandorient.direction.enabled", true)
  end
  if input.language ~= nil then
    local language = mapping(input.language, "pandorient.language")
    result.language.enabled = boolean(language.enabled, "pandorient.language.enabled", false)
    if result.language.enabled and language.scripts ~= nil then
      for script, value in pairs(mapping(language.scripts, "pandorient.language.scripts")) do
        local path = "pandorient.language.scripts." .. script
        if not unicode.script_names[script] then invalid(path, "a canonical Unicode script name") end
        local tag = scalar(value, path)
        if not well_formed_tag(tag) then invalid(path, "a well-formed BCP 47 tag") end
        result.language.scripts[script] = tag
      end
    end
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
catalog("CodeBlock", "literal", "auto", "none")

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
    language = attributes.lang,
    strategy = inherited_strategy or (not conflicts.strategy and registered.strategy) or options.strategy,
    threshold = inherited_threshold or (not conflicts.threshold and registered.threshold) or options.threshold,
    local_strategy = inherited_strategy,
    local_threshold = inherited_threshold,
  }
end

function M.native_language(value)
  if pandoc.utils.type(value) == "Inlines" and #value == 1 and value[1].tag == "Str" then
    value = value[1].text
  end
  if type(value) == "string" and value ~= "" then return value end
end

function M.same_language(a, b)
  return a == b or (a and b and a:lower() == b:lower()) or false
end

function M.context(rule, parent, scope, values)
  parent, values = parent or {}, values or {}
  local explicit_language = M.native_language(rule.language)
  local direction, represented = parent.direction, parent.represented
  if values.direction ~= nil then direction = values.direction or nil end
  if values.mark_direction then represented = direction end
  return {
    parent = parent, scope = scope,
    explicit_direction = rule.explicit, explicit_language = explicit_language,
    inherited_direction = parent.direction, inherited_language = parent.language,
    direction = direction,
    language = explicit_language or values.language or parent.language,
    represented = represented,
    represented_language = explicit_language or (values.mark_language and values.language) or parent.represented_language,
    language_locked = explicit_language ~= nil or parent.language_locked,
    local_strategy = rule.local_strategy or parent.local_strategy,
    local_threshold = rule.local_threshold or parent.local_threshold,
  }
end

return M
