local M = {}

local opposite = {ltr = "rtl", rtl = "ltr"}
local prose_blocks = {Header = true, Para = true, Plain = true, LineBlock = true}

local function include(rule, selective)
  return not rule.opaque and (rule.traversal == "all" or (selective and rule.traversal == "selective"))
end

local function select_direction(evidence, rule, fallback)
  local first = evidence and evidence.first
  if not first then return fallback end
  local other = opposite[first]
  if rule.strategy == "dominant" and evidence[other] > evidence[first] then return other end
  if rule.strategy == "hybrid" and evidence[other] / (evidence.ltr + evidence.rtl) > rule.threshold then
    return other
  end
  return first
end

local function resolve_direction(rule, evidence, parent, policy, allow_auto)
  if rule.explicit ~= nil then return policy.known_direction(rule.explicit) end
  local forced = policy.known_direction(rule.direction)
  if forced then return forced end
  if rule.direction == "auto" and allow_auto then return select_direction(evidence, rule, parent) end
  return parent
end

local function inline_base(items, dir, lang, policy)
  if not (dir or lang) or #items == 0 then return items end
  if #items == 1 and items[1].tag == "Span" then
    local attrs = items[1].attributes
    if (not dir or dir == attrs.dir) and (not lang or policy.same_language(lang, attrs.lang)) then return items end
  end
  return pandoc.Inlines{pandoc.Span(items, {dir = dir, lang = lang})}
end

local function prose_rule(rule)
  return {
    role = "prose", direction = "auto", strategy = rule.strategy, threshold = rule.threshold,
    local_strategy = rule.local_strategy, local_threshold = rule.local_threshold,
  }
end

function M.run(doc, options, policy, inline, latex, writer)
  local walk_blocks
  local marker = options.direction.enabled and latex.list_prefix_enabled(writer.target)

  local function context_after(rule, parent, scope, base, language, dir_mark, lang_mark)
    return policy.context(rule, parent, scope, {
      direction = base or false, language = language,
      mark_direction = dir_mark or rule.explicit ~= nil, mark_language = lang_mark,
    })
  end

  local function visit_note(content, context)
    return walk_blocks(content, context)
  end

  local function projection(items, rule, context, scope)
    return inline.project(items, options, policy.context(rule, context, scope), writer.target)
  end

  local function language_for(evidence, rule, context)
    local explicit = policy.native_language(rule.language)
    if explicit or context.language_locked or not options.language.enabled or not evidence then
      return explicit or context.language
    end
    local top
    for _, key in ipairs(evidence.language_order) do
      local candidate = evidence.languages[key]
      if not top or candidate.count > top.count then top = candidate end
    end
    return top and top.tag or context.language
  end

  local function text_base(rule, evidence, context, scope)
    local base = resolve_direction(rule, evidence, context.direction, policy, rule.role == "prose")
    local lang = language_for(evidence, rule, context)
    local dir_mark = options.direction.enabled and rule.explicit == nil and base ~= context.represented and base or nil
    local lang_mark = options.language.enabled and rule.language == nil
      and not policy.same_language(lang, context.represented_language) and lang or nil
    return context_after(rule, context, scope, base, lang, dir_mark, lang_mark), dir_mark, lang_mark
  end

  local function render(project, context)
    return inline.render(project, context, visit_note, writer, options)
  end

  local function transform_inline_unit(items, rule, context, scope)
    local project = projection(items, rule, context, scope)
    if project.hazard then return items end
    local inner, dir, lang = text_base(rule, project, context, scope)
    return inline_base(render(project, inner), dir, lang, policy)
  end

  local function empty_evidence()
    return {ltr = 0, rtl = 0, languages = {}, language_order = {}}
  end

  local function block_projects(block, rule, context)
    local lines = block.tag == "LineBlock" and block.content or {block.content}
    local projects, total = {}, empty_evidence()
    for _, line in ipairs(lines) do
      local project = projection(line, rule, context, block.tag)
      if project.hazard then return {}, nil, true end
      projects[#projects + 1] = project
      inline.add_evidence(total, project, true)
    end
    return projects, total, false
  end

  local function transform_prose(block, rule, context, keep_inline)
    local projects, evidence
    if include(rule, false) then
      local hazard
      projects, evidence, hazard = block_projects(block, rule, context)
      if hazard then return block end
    end
    local inner, dir, lang = text_base(rule, evidence, context, block.tag)
    if projects then
      if block.tag == "LineBlock" then
        local lines = pandoc.List{}
        for _, project in ipairs(projects) do lines:insert(render(project, inner)) end
        block.content = lines
      else
        block.content = render(projects[1], inner)
      end
    end
    if dir or lang then
      if block.tag == "Header" then
        if dir then block.attributes.dir = dir end
        if projects then block.content = inline_base(block.content, nil, lang, policy) end
      elseif block.tag == "Plain" or keep_inline then
        if projects then block.content = inline_base(block.content, dir, lang, policy) end
      else
        block = pandoc.Div({block}, {dir = dir, lang = lang})
      end
    end
    return block
  end

  local function transform_code_block(block, rule, context)
    if not options.direction.enabled or rule.direction == "preserve" then return block end
    local evidence
    if rule.direction == "auto" and rule.explicit == nil then evidence = inline.text_evidence(block.text) end
    local base = resolve_direction(rule, evidence, context.direction, policy, true)
    if base and base ~= context.represented then return pandoc.Div({block}, {dir = base}) end
    return block
  end

  local function transform_div(block, rule, context)
    local evidence
    if include(rule, false) and rule.role == "prose" and rule.explicit == nil
        and (rule.direction == "auto" or options.language.enabled) then
      evidence = empty_evidence()
      local parent = policy.context(rule, context, "Div")
      for _, child in ipairs(block.content) do
        if prose_blocks[child.tag] then
          local child_rule = policy.resolve(child, options, parent)
          if include(child_rule, false) and child_rule.role == "prose" then
            local _, counted = block_projects(child, child_rule, parent)
            if counted then inline.add_evidence(evidence, counted, child_rule.language == nil) end
          end
        end
      end
    end
    local base = resolve_direction(rule, evidence, context.direction, policy, rule.role == "prose")
    local lang = language_for(evidence, rule, context)
    local assign = options.direction.enabled and rule.explicit == nil and base and base ~= context.represented
      and (policy.known_direction(rule.direction) or (rule.direction == "auto" and evidence and evidence.first))
    local mark_lang = options.language.enabled and rule.language == nil
      and not policy.same_language(lang, context.represented_language) and evidence and lang
    if assign then block.attributes.dir = base end
    if mark_lang then block.attributes.lang = lang end
    if include(rule, false) then
      block.content = walk_blocks(block.content, context_after(rule, context, "Div", base, lang, assign, mark_lang))
    end
    return block
  end

  local function caption_with(caption, rule, context)
    local inner = policy.context(rule, context, "Caption")
    if caption.short ~= nil then
      caption.short = transform_inline_unit(caption.short, prose_rule(rule), inner, "ShortCaption")
    end
    caption.long = walk_blocks(caption.long, inner)
    return caption
  end

  local function with_shape(item, kind, context, visit)
    local rule = policy.resolve(item, options, context, kind)
    if include(rule, true) then
      local base = resolve_direction(rule, nil, context.direction, policy, false)
      visit(item, context_after(rule, context, kind, base))
    end
    return item
  end

  local function cell_contents(cell, context)
    cell.contents = walk_blocks(cell.contents, context)
  end

  local function row_cells(row, context)
    row.cells = row.cells:map(function(cell) return with_shape(cell, "Cell", context, cell_contents) end)
  end

  local function rows_with(rows, context)
    return rows:map(function(row) return with_shape(row, "Row", context, row_cells) end)
  end

  local function section_rows(section, context)
    section.rows = rows_with(section.rows, context)
  end

  local function body_rows(section, context)
    section.head = rows_with(section.head, context)
    section.body = rows_with(section.body, context)
  end

  local function transform_table(block, rule, context)
    block.caption = caption_with(block.caption, rule, context)
    block.head = with_shape(block.head, "TableHead", context, section_rows)
    block.bodies = block.bodies:map(function(body) return with_shape(body, "TableBody", context, body_rows) end)
    block.foot = with_shape(block.foot, "TableFoot", context, section_rows)
  end

  local function transform_item(blocks, context, tasks, insert_marker)
    local first = blocks[1]
    local inner = policy.context({}, context, "ListItem")
    if first and (first.tag == "Plain" or first.tag == "Para") then
      local prefix, body = latex.item_head(first.content, tasks, insert_marker)
      if #prefix > 0 then
        first.content = body
        first = transform_prose(first, policy.resolve(first, options, inner), inner, true)
        prefix:extend(first.content)
        first.content = prefix
        local output = pandoc.Blocks{first}
        if #blocks > 1 then output:extend(walk_blocks(blocks, inner, 2)) end
        return output
      end
    end
    local output = walk_blocks(blocks, inner)
    if insert_marker then output:insert(1, latex.marker()) end
    return output
  end

  local function transform_definitions(block, rule, context)
    local items = block.content
    for _, item in ipairs(items) do
      item[1] = transform_inline_unit(item[1], prose_rule(rule), context, "DefinitionTerm")
      local definitions = item[2]
      for i, definition in ipairs(definitions) do
        definitions[i] = transform_item(definition, context, false, marker and i == 1)
      end
      if #definitions == 0 and marker then definitions:insert(pandoc.Blocks{latex.marker()}) end
      item[2] = definitions
    end
    block.content = items
  end

  local function visit(block, context)
    local tag = block.tag
    local rule = policy.resolve(block, options, context)
    if rule.opaque then return block end
    if prose_blocks[tag] then return transform_prose(block, rule, context) end
    if tag == "Div" then return transform_div(block, rule, context) end
    if tag == "CodeBlock" then return transform_code_block(block, rule, context) end
    local base = resolve_direction(rule, nil, context.direction, policy, false)
    local child_context = context_after(rule, context, tag, base)
    if tag == "Table" and include(rule, true) then
      transform_table(block, rule, child_context)
    elseif tag == "Figure" and include(rule, true) then
      block.caption = caption_with(block.caption, rule, child_context)
      if rule.traversal == "all" and rule.role ~= "layout" then
        block.content = walk_blocks(block.content, child_context)
      end
    elseif tag == "BlockQuote" and include(rule, false) then
      block.content = walk_blocks(block.content, child_context)
    elseif (tag == "BulletList" or tag == "OrderedList") and include(rule, true) then
      block.content = block.content:map(function(item)
        return transform_item(item, child_context, tag == "BulletList", marker)
      end)
    elseif tag == "DefinitionList" and include(rule, true) then
      transform_definitions(block, rule, child_context)
    end
    return block
  end

  function walk_blocks(blocks, context, first)
    local result = pandoc.Blocks{}
    for i = first or 1, #blocks do result:insert(visit(blocks[i], context)) end
    return result
  end

  local base = policy.known_direction(doc.meta.dir)
  local lang = policy.native_language(doc.meta.lang)
  doc.blocks = walk_blocks(doc.blocks, {
    scope = "Document", direction = base, represented = base, language = lang, represented_language = lang,
  })
  return doc
end

return M
