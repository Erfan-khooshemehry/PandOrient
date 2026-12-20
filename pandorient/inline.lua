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

local function add_language(project, tag, count)
  local key = tag:lower()
  if not project.languages[key] then
    project.languages[key] = {tag = tag, count = 0}
    project.language_order[#project.language_order + 1] = key
  end
  project.languages[key].count = project.languages[key].count + count
end

local function add_evidence(project, found, include_language)
  project.first = project.first or found.first
  project.ltr = project.ltr + found.ltr
  project.rtl = project.rtl + found.rtl
  if include_language then
    for _, key in ipairs(found.language_order) do
      local evidence = found.languages[key]
      add_language(project, evidence.tag, evidence.count)
    end
  end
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
    if project.scripts then
      local script = unicode.script(cp)
      atom.letter = found ~= nil or script ~= nil
      atom.language = project.scripts[script]
      if atom.language then add_language(project, atom.language, 1) end
    end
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

local function resolve_neutrals(units, base, unicode)
  local bracket = unicode.brackets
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
      unit.direction, unit.attachment = left.strong, left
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
          opening.closing = i
        end
      elseif trailing_punctuation[cp] and left and left.anchor then
        unit.direction, unit.fixed, unit.attachment = left.anchor, left.fixed, left
      end
    end
  end
  local i = 1
  while i <= #units do
    local left, unit = units[i - 1], units[i]
    local can_attach = left and left.anchor and unit.cp and unicode.terminal(unit.cp)
      and not quotes[unit.cp] and not bracket[unit.cp] and not unit.anchor
    if can_attach then
      local stop = i
      while units[stop + 1] do
        local next_unit = units[stop + 1]
        if not next_unit.cp or next_unit.anchor or quotes[next_unit.cp] or bracket[next_unit.cp]
            or not unicode.terminal(next_unit.cp) then break end
        stop = stop + 1
      end
      local following = units[stop + 1]
      if not following or following.space or following.matched or not following.anchor
          or following.anchor == left.anchor then
        for j = i, stop do
          local tail = units[j]
          tail.direction, tail.fixed, tail.attachment = left.anchor, left.fixed, left
        end
      end
      i = stop
    end
    i = i + 1
  end

  for _, unit in ipairs(units) do
    local surrounding = not unit.matched and same_anchor(unit.left, unit.right)
    unit.direction = unit.anchor or unit.direction or surrounding or base
    if surrounding and unit.left.fixed and unit.right.fixed then unit.fixed = true end
  end
end

local function resolve_languages(units, policy)
  local previous, group = nil, 0
  for i, unit in ipairs(units) do
    unit.left_language = previous
    if unit.letter then
      if not previous or not policy.same_language(previous.language, unit.language) then group = group + 1 end
      previous, unit.language_group, unit.index = unit, group, i
    end
  end
  local following
  for i = #units, 1, -1 do
    local unit = units[i]
    unit.right_language = following
    if unit.letter then following = unit end
  end
  for _, unit in ipairs(units) do
    if unit.closing then
      local left, right = unit.right_language, units[unit.closing].left_language
      if left and right and left.index <= right.index and left.language_group == right.language_group then
        unit.language, units[unit.closing].language = left.language, left.language
      end
    elseif not unit.letter and not unit.matched then
      local left, right = unit.left_language, unit.right_language
      if unit.attachment then
        unit.language = unit.attachment.language
      elseif left and right and policy.same_language(left.language, right.language) then
        unit.language = left.language
      end
    end
  end
end

local function resolve_code_units(units)
  local previous
  for _, unit in ipairs(units) do
    unit.left = previous
    if not unit.space then previous = unit end
  end
  local following
  for i = #units, 1, -1 do
    local unit = units[i]
    if unit.strong == "rtl" or (unit.space and unit.left and following
        and unit.left.strong == "rtl" and following.strong == "rtl") then
      unit.direction = "rtl"
    else
      unit.direction = "ltr"
    end
    if not unit.space then following = unit end
  end
end

local function resolve_atoms(atoms, base, unicode, policy, use_language, code)
  local units, state, current = {}, unicode.cluster_state(), nil
  local function finish_region()
    if code then
      resolve_code_units(units)
    else
      numeric_units(units)
      resolve_neutrals(units, base, unicode)
      if use_language then resolve_languages(units, policy) end
    end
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
      current.letter = current.letter or atom.letter
      current.language = current.language or atom.language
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

local function desired(atom, context, options, policy)
  local unit = atom.unit
  if unit.crosses_format then return false end
  local dir, lang
  if options.direction.enabled and unit.direction ~= context.direction and (context.direction or unit.fixed) then
    dir = unit.direction
  end
  if options.language.enabled and not context.language_locked
      and not policy.same_language(unit.language, context.language) then
    lang = unit.language
  end
  return (dir or lang) and {dir = dir, lang = lang} or false
end

local function same_style(a, b, policy)
  return a == b or (a and b and a.dir == b.dir and policy.same_language(a.lang, b.lang)) or false
end

local function summarize(parts, context, options, policy)
  local uniform
  for _, part in ipairs(parts) do
    local here
    if part.kind == "format" then
      local nested = summarize(part.children, context, options, policy)
      here = not part.boundary and nested or false
      part.uniform = here
    elseif part.kind == "text" then
      for _, atom in ipairs(part.atoms) do
        atom.style = desired(atom, context, options, policy)
        if here == nil then here = atom.style
        elseif not same_style(here, atom.style, policy) then here = false end
      end
    else
      here = false
    end
    if here ~= nil then
      if uniform == nil then uniform = here
      elseif not same_style(uniform, here, policy) then uniform = false end
    end
  end
  return uniform
end

return function(unicode, policy, latex)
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
      elseif project.target == "latex" and latex.is_rendered(item) then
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
          part.isolated = project.isolated
          add_atom(project, {anchor = fixed, fixed = true})
        elseif tag == "Note" and includes_children(rule, true) then
          part.kind = "note"
          add_atom(project, {})
        elseif includes_children(rule, false) and (formatting[tag]
            or (tag == "Span" and rule.explicit == nil and rule.language == nil
                and rule.direction == "inherit" and rule.role == "prose")) then
          part.kind, part.children = "format", {}
          part.boundary = tag == "Span"
          collect(part.children, item.content, project, options, policy.context(rule, context, tag), part)
        elseif label_slot[tag] and includes_children(rule, scope_tag[tag]) then
          part.kind = "scope"
          local inner_context = policy.context(rule, context, tag)
          local owned_code = tag == "Span" and #item.content == 1 and item.content[1].tag == "Code"
            and policy.known_direction(rule.explicit)
          part.project = M.project(item.content, options, inner_context, project.target, owned_code)
          if rule.role == "prose" and tag ~= "Cite" then
            add_evidence(project, part.project, not inner_context.language_locked)
          end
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

  function M.project(input, options, context, target, isolated)
    local project = {
      parts = {}, atoms = {}, ltr = 0, rtl = 0, input = input, target = target, isolated = isolated,
      languages = {}, language_order = {},
      scripts = options.language.enabled and not context.language_locked and options.language.scripts or nil,
    }
    collect(project.parts, input, project, options, context)
    return project
  end

  M.add_evidence = add_evidence

  function M.text_evidence(text)
    local evidence = {ltr = 0, rtl = 0}
    if not utf8.len(text) then return evidence end
    for _, cp in utf8.codes(text) do
      local dir = strong[unicode.character(cp)]
      if dir then
        evidence.first = evidence.first or dir
        evidence[dir] = evidence[dir] + 1
      end
    end
    return evidence
  end

  function M.code_runs(text)
    local part, project = {}, {atoms = {}, ltr = 0, rtl = 0}
    add_text(project, part, text, nil, unicode)
    if project.hazard or project.rtl == 0 then return end
    resolve_atoms(project.atoms, "ltr", unicode, policy, false, true)
    local runs, previous = {}, nil
    for _, atom in ipairs(project.atoms) do
      local rtl = atom.unit.direction == "rtl"
      if not previous or rtl ~= previous.rtl then
        previous = {first = atom.start, rtl = rtl}
        runs[#runs + 1] = previous
      end
      previous.last = atom.stop
    end
    return runs
  end

  local function directed(node, base, wanted, explicit)
    if explicit ~= nil or not wanted or wanted == base then return node end
    if node.tag == "Span" or node.tag == "Link" then
      node.attributes.dir = wanted
      return node
    end
    return pandoc.Span({node}, {dir = wanted})
  end

  local function render_code(part, writer)
    local item, rule = part.node, part.rule
    local wanted = part.fixed
    if not wanted then return item end
    if writer.target == "latex" and wanted == "ltr" and rule.explicit == nil then
      local runs = M.code_runs(item.text)
      if runs then
        local rendered = latex.render_inline(item, runs, writer)
        if rendered then return rendered end
      end
    end
    if wanted == part.isolated then return item end
    return pandoc.Span({item}, {dir = wanted})
  end

  local function render_parts(parts, context, visit_note, writer, options, suppressed)
    local out, pending, pending_style = pandoc.Inlines{}, pandoc.Inlines{}, false
    local function flush()
      if #pending == 0 then return end
      local meaningful = false
      for _, item in ipairs(pending) do
        if item.tag ~= "Space" and item.tag ~= "SoftBreak" then meaningful = true break end
      end
      if meaningful then
        local attr = {}
        if pending_style.dir then attr.dir = pending_style.dir end
        if pending_style.lang then attr.lang = pending_style.lang end
        out:insert(pandoc.Span(pending, attr))
      else
        out:extend(pending)
      end
      pending = pandoc.Inlines{}
    end
    local function append(node, style)
      style = not suppressed and style or false
      if not same_style(style, pending_style, policy) then flush() end
      pending_style = style
      if style then pending:insert(node) else out:insert(node) end
    end
    for _, part in ipairs(parts) do
      local item, rule = part.node, part.rule
      if part.kind == "text" and item.tag == "Str" then
        local atoms, i = part.atoms, 1
        if #atoms == 0 then append(item) end
        while i <= #atoms do
          local start, style = i, atoms[i].style
          while i < #atoms and (suppressed or same_style(atoms[i + 1].style, style, policy)) do i = i + 1 end
          append(pandoc.Str(item.text:sub(atoms[start].start, atoms[i].stop)), style)
          i = i + 1
        end
      elseif part.kind == "text" then
        append(item, part.atoms[1].style)
      elseif part.kind == "format" then
        local inner = policy.context(rule, context, item.tag)
        item.content = render_parts(part.children, inner, visit_note, writer, options, suppressed or part.uniform)
        append(item, part.uniform)
      elseif part.kind == "fixed" and options.direction.enabled then
        if item.tag == "Code" then append(render_code(part, writer))
        else append(directed(item, context.direction, part.fixed, rule.explicit)) end
      elseif part.kind == "scope" then
        local inner = direction(rule, context.direction, policy)
        if options.direction.enabled and rule.explicit == nil and rule.direction == "auto" and rule.role == "prose" then
          inner = part.project.first or context.direction
        end
        local marked = rule.explicit ~= nil or (options.direction.enabled and inner ~= context.direction)
        local scope = policy.context(rule, context, item.tag, {direction = inner or false, mark_direction = marked})
        item.content = M.render(part.project, scope, visit_note, writer, options)
        if options.direction.enabled then item = directed(item, context.direction, inner, rule.explicit) end
        append(item)
      elseif part.kind == "note" and visit_note then
        local base = direction(rule, context.direction, policy)
        item.content = visit_note(item.content, policy.context(rule, context, "Note", {direction = base or false}))
        append(item)
      else
        append(item)
      end
    end
    flush()
    return out
  end

  function M.render(project, context, visit_note, writer, options)
    if project.hazard then return project.input end
    resolve_atoms(project.atoms, context.direction, unicode, policy, project.scripts ~= nil)
    summarize(project.parts, context, options, policy)
    return render_parts(project.parts, context, visit_note, writer, options)
  end

  return M
end
