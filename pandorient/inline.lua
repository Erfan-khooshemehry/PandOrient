local formatting = {
  Emph = true, Strong = true, Underline = true, Strikeout = true,
  SmallCaps = true, Superscript = true, Subscript = true,
}
local scope_tag = {Link = true, Quoted = true, Cite = true}
local label_slot = {Link = true, Quoted = true, Cite = true, Span = true}
local strong = {[1] = "ltr", [2] = "rtl"}
local signs = {[0x2B] = true, [0x2D] = true, [0x2212] = true}
local operators = {
  [0x2B] = true, [0x2D] = true, [0x2212] = true, [0x2A] = true,
  [0xD7] = true, [0x2F] = true, [0xF7] = true,
}
local separators = {[0x2E] = true, [0x2C] = true, [0x66B] = true, [0x66C] = true}
local percentages = {[0x25] = true, [0x66A] = true}
local quotes = {
  [0x2018] = 0x2019, [0x2019] = -0x2018, [0x201C] = 0x201D, [0x201D] = -0x201C,
  [0xAB] = 0xBB, [0xBB] = -0xAB, [0x2039] = 0x203A, [0x203A] = -0x2039,
}
local word_joiners = {[0x27] = true, [0x2019] = true, [0x2D] = true, [0x2010] = true}
local trailing_punctuation = {
  [0x2C] = true, [0x2E] = true, [0x3A] = true, [0x3B] = true,
  [0x21] = true, [0x3F] = true, [0x60C] = true, [0x61B] = true, [0x61F] = true,
}

local function is_autolink(node)
  local kind
  for _, class in ipairs(node.classes) do
    if class == "uri" or class == "email" then kind = class end
  end
  return kind ~= nil and #node.content == 1 and node.content[1].tag == "Str"
    and node.content[1].text == node.target:gsub("^mailto:", "")
end

local function direction(resolved, base, policy)
  if resolved.explicit ~= nil then return policy.known_direction(resolved.explicit) end
  return policy.known_direction(resolved.direction) or base
end

local function includes_children(resolved, selective_slot)
  return resolved.traversal == "all" or (resolved.traversal == "selective" and selective_slot)
end

local function add_atom(project, atom)
  project.atoms[#project.atoms + 1] = atom
  return atom
end

local function add_evidence(project, found)
  project.first = project.first or found.first
  project.ltr = project.ltr + found.ltr
  project.rtl = project.rtl + found.rtl
end

local function add_text(project, part, text, owner, unicode)
  if not utf8.len(text) then
    project.hazard = true
    return
  end
  part.kind, part.atoms = "text", {}
  local previous
  for position, cp in utf8.codes(text) do
    if unicode.bidi_control(cp) then project.hazard = true end
    local class = unicode.character(cp)
    local atom = add_atom(project, {cp = cp, class = class, start = position, owner = owner})
    part.atoms[#part.atoms + 1] = atom
    if previous then previous.stop = position - 1 end
    previous = atom
    local found = strong[class]
    if found then
      project.first = project.first or found
      project[found] = project[found] + 1
    end
  end
  if previous then previous.stop = #text end
end

local function numeric_units(units)
  local function cp(at)
    return units[at] and units[at].cp
  end
  local function digit(at)
    return units[at] and units[at].decimal
  end
  local function skip_space(at)
    while units[at] and units[at].space do at = at + 1 end
    return at
  end
  local function operand(at, signed)
    if signed and signs[cp(at)] then at = at + 1 end
    if not digit(at) then return end
    repeat
      at = at + 1
      if separators[cp(at)] and digit(at + 1) then at = at + 1 end
    until not digit(at)
    return percentages[cp(at)] and (at + 1) or at
  end
  local i = 1
  while i <= #units do
    local previous = units[i - 1]
    local finish = operand(i, not previous or (not previous.strong and not previous.decimal))
    if finish then
      local operator = skip_space(finish)
      while operators[cp(operator)] do
        local next_operand = skip_space(operator + 1)
        local next_finish = operand(next_operand, true)
        if not next_finish or (units[next_finish] and units[next_finish].strong) then break end
        finish = next_finish
        operator = skip_space(finish)
      end
      for j = i, finish - 1 do
        units[j].anchor, units[j].fixed = "ltr", true
      end
    end
    i = finish or (i + 1)
  end
end

local function same_anchor(left, right)
  if left and right and left.anchor == right.anchor then return left.anchor end
end

local function resolve_neutrals(units, base, bracket)
  local stack, left_count, right_count, fixed_count = {}, {[0] = 0}, {[0] = 0}, {[0] = 0}
  local previous
  for i, unit in ipairs(units) do
    if unit.strong then unit.anchor = unit.strong end
    unit.left = previous
    if unit.anchor then previous = unit end
    left_count[i] = left_count[i - 1] + (unit.anchor == "ltr" and 1 or 0)
    right_count[i] = right_count[i - 1] + (unit.anchor == "rtl" and 1 or 0)
    fixed_count[i] = fixed_count[i - 1] + (unit.fixed and unit.anchor and 1 or 0)
  end

  local following
  for i = #units, 1, -1 do
    local unit = units[i]
    unit.right = following
    if unit.anchor then following = unit end
  end

  for i, unit in ipairs(units) do
    local cp = unit.cp
    local left, right = units[i - 1], units[i + 1]
    if word_joiners[cp] and left and right and left.strong and left.strong == right.strong then
      unit.direction = left.strong
    else
      local pair = quotes[cp] or bracket[cp]
      if pair and pair > 0 then
        stack[#stack + 1] = {index = i, close = pair}
      elseif pair then
        local pending = stack[#stack]
        if pending and pending.close == cp then
          stack[#stack] = nil
          local ltr = left_count[i - 1] - left_count[pending.index]
          local rtl = right_count[i - 1] - right_count[pending.index]
          local fixed = fixed_count[i - 1] - fixed_count[pending.index]
          local opening = units[pending.index]
          local found
          if ltr > 0 and rtl == 0 then found = "ltr"
          elseif rtl > 0 and ltr == 0 then found = "rtl" end
          opening.direction, unit.direction = found or base, found or base
          opening.fixed, unit.fixed = fixed > 0 and fixed == ltr + rtl, fixed > 0 and fixed == ltr + rtl
          opening.matched, unit.matched = true, true
        end
      elseif trailing_punctuation[cp] and left and left.anchor then
        unit.direction, unit.fixed = left.anchor, left.fixed
      end
    end
  end
  for _, unit in ipairs(units) do
    local surrounding = not unit.matched and same_anchor(unit.left, unit.right)
    unit.direction = unit.anchor or unit.direction or surrounding or base
    if surrounding and unit.left.fixed and unit.right.fixed then unit.fixed = true end
  end
end

local function resolve_atoms(atoms, base, unicode)
  local units, state, current = {}, unicode.cluster_state(), nil
  local function finish_region()
    numeric_units(units)
    resolve_neutrals(units, base, unicode.brackets)
    units, state, current = {}, unicode.cluster_state(), nil
  end
  for _, atom in ipairs(atoms) do
    if atom.cp then
      if unicode.cluster_break(state, atom.cp) then
        current = {cp = atom.cp, owner = atom.owner, size = 0}
        units[#units + 1] = current
      end
      atom.unit = current
      current.size = current.size + 1
      current.strong = current.strong or strong[atom.class]
      if current.size == 1 then
        local cp = atom.cp
        current.decimal = atom.class == 3
        current.space = cp == 0x20 or cp == 0xA0 or cp == 0x202F or cp == 0x09
      else
        current.cp, current.decimal, current.space = nil, false, false
        current.crosses_format = current.crosses_format or current.owner ~= atom.owner
      end
    elseif atom.anchor then
      units[#units + 1] = atom
      state, current = unicode.cluster_state(), nil
    else
      finish_region()
    end
  end
  finish_region()
end

local function desired(atom, base)
  local unit = atom.unit
  if unit.crosses_format then return false end
  if unit.direction ~= base and (base or unit.fixed) then return unit.direction or false end
  return false
end

local function format_summary(parts, base)
  local uniform
  for _, part in ipairs(parts) do
    local here
    if part.kind == "format" then
      local nested = format_summary(part.children, base)
      here = not part.boundary and nested or false
      part.uniform = here
    elseif part.kind == "text" then
      for _, atom in ipairs(part.atoms) do
        local value = desired(atom, base)
        if here == nil then here = value
        elseif here ~= value then here = false end
      end
    else
      here = false
    end
    if here ~= nil then
      if uniform == nil then uniform = here
      elseif uniform ~= here then uniform = false end
    end
  end
  return uniform
end

return function(unicode, policy)
  local M = {}

  local function collect(parts, input, project, options, context, owner)
    for _, item in ipairs(input) do
      local part = {node = item}
      parts[#parts + 1] = part
      local tag = item.tag
      if tag == "Str" then
        add_text(project, part, item.text, owner, unicode)
      elseif tag == "Space" or tag == "SoftBreak" then
        add_text(project, part, " ", owner, unicode)
      elseif tag == "RawInline" then
        project.hazard = true
        add_atom(project, {})
      else
        local rule = policy.resolve(item, options, context)
        part.rule = rule
        if rule.opaque then
          add_atom(project, {})
        elseif tag == "Code" or tag == "Math" or (tag == "Link" and is_autolink(item)) then
          part.kind = "fixed"
          local fixed = direction(rule, nil, policy)
          if tag == "Link" and rule.explicit == nil and rule.direction == "auto" then fixed = "ltr" end
          part.fixed = fixed
          add_atom(project, {anchor = fixed, fixed = true})
        elseif tag == "Note" and includes_children(rule, true) then
          part.kind = "note"
          add_atom(project, {})
        elseif includes_children(rule, false) and (formatting[tag]
            or (tag == "Span" and rule.explicit == nil and rule.direction == "inherit" and rule.role == "prose")) then
          part.kind, part.children = "format", {}
          part.boundary = tag == "Span"
          collect(part.children, item.content, project, options, context, part)
        elseif label_slot[tag] and includes_children(rule, scope_tag[tag]) then
          part.kind = "scope"
          part.project = M.project(item.content, options, policy.context(rule))
          if rule.role == "prose" and tag ~= "Cite" then add_evidence(project, part.project) end
          project.hazard = project.hazard or part.project.hazard
          add_atom(project, {})
        elseif tag == "Span" or tag == "Link" then
          part.kind, part.fixed = "fixed", policy.known_direction(rule.direction)
          add_atom(project, {})
        else
          add_atom(project, {})
        end
      end
    end
  end

  function M.project(input, options, context)
    local project = {parts = {}, atoms = {}, ltr = 0, rtl = 0, input = input}
    collect(project.parts, input, project, options, context)
    return project
  end

  local function directed(node, base, wanted, explicit)
    if explicit ~= nil or not wanted or wanted == base then return node end
    if node.tag == "Code" or node.tag == "Span" or node.tag == "Link" then
      node.attributes.dir = wanted
      return node
    end
    return pandoc.Span({node}, {dir = wanted})
  end

  local function render_parts(parts, base, visit_note)
    local out, pending, pending_direction = pandoc.Inlines{}, pandoc.Inlines{}, nil
    local function flush()
      if #pending > 0 then
        local meaningful = false
        for _, item in ipairs(pending) do
          if item.tag ~= "Space" and item.tag ~= "SoftBreak" then meaningful = true break end
        end
        if meaningful then
          out:insert(pandoc.Span(pending, {dir = pending_direction}))
        else
          out:extend(pending)
        end
        pending = pandoc.Inlines{}
      end
    end
    local function append(node, wanted)
      if wanted ~= pending_direction then flush() end
      pending_direction = wanted
      if wanted and wanted ~= base then pending:insert(node) else out:insert(node) end
    end
    for _, part in ipairs(parts) do
      local item, rule = part.node, part.rule
      if part.kind == "text" and item.tag == "Str" then
        local atoms, i = part.atoms, 1
        if #atoms == 0 then append(item) end
        while i <= #atoms do
          local start, wanted = i, desired(atoms[i], base)
          while i < #atoms and desired(atoms[i + 1], base) == wanted do i = i + 1 end
          local text = item.text:sub(atoms[start].start, atoms[i].stop)
          append(pandoc.Str(text), wanted)
          i = i + 1
        end
      elseif part.kind == "text" then
        append(item, desired(part.atoms[1], base))
      elseif part.kind == "format" then
        item.content = render_parts(part.children, part.uniform or base, visit_note)
        append(item, part.uniform)
      elseif part.kind == "fixed" then
        append(directed(item, base, part.fixed, rule.explicit))
      elseif part.kind == "scope" then
        local inner = direction(rule, base, policy)
        if rule.explicit == nil and rule.direction == "auto" and rule.role == "prose" then
          inner = part.project.first or base
        end
        item.content = M.render(part.project, inner, visit_note)
        append(directed(item, base, inner, rule.explicit))
      elseif part.kind == "note" and visit_note then
        item.content = visit_note(item.content, policy.context(rule, direction(rule, base, policy)))
        append(item)
      else
        append(item)
      end
    end
    flush()
    return out
  end

  function M.render(project, base, visit_note)
    if project.hazard then return project.input end
    resolve_atoms(project.atoms, base, unicode)
    format_summary(project.parts, base)
    return render_parts(project.parts, base, visit_note)
  end

  return M
end
