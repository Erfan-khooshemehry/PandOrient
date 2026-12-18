local M = {}

local opposite = {ltr = "rtl", rtl = "ltr"}
local prose_blocks = {Header = true, Para = true, Plain = true, LineBlock = true}

local function include(rule, selective)
  return not rule.opaque and (rule.traversal == "all" or (selective and rule.traversal == "selective"))
end

local function evidence_sum(total, source)
  total.first = total.first or source.first
  total.ltr = total.ltr + source.ltr
  total.rtl = total.rtl + source.rtl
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

local function resolve_direction(rule, evidence, parent, policy)
  if rule.explicit ~= nil then return policy.known_direction(rule.explicit) end
  local forced = policy.known_direction(rule.direction)
  if forced then return forced end
  if rule.direction == "auto" and rule.role == "prose" then
    return select_direction(evidence, rule, parent)
  end
  return parent
end

local function inline_base(items, base, represented)
  if not base or base == represented or #items == 0 then return items end
  if #items == 1 and items[1].tag == "Span" and items[1].attributes.dir == base then return items end
  return pandoc.Inlines{pandoc.Span(items, {dir = base})}
end

function M.run(doc, options, policy, inline)
  local walk_blocks

  local function context_after(rule, base, context, native_attr)
    local result = policy.context(rule, base)
    result.represented = context.represented
    if rule.explicit ~= nil or native_attr then result.represented = base end
    return result
  end

  local function visit_note(content, context)
    context.represented = context.direction
    return walk_blocks(content, context)
  end

  local function transform_inline_unit(items, rule, context)
    local project = inline.project(items, options, policy.context(rule))
    if project.hazard then return items end
    local base = resolve_direction(rule, project, context.direction, policy)
    return inline_base(inline.render(project, base, visit_note), base, context.represented)
  end

  local function block_projects(block, rule)
    local lines = block.tag == "LineBlock" and block.content or {block.content}
    local projects = {}
    local total = {ltr = 0, rtl = 0}
    for _, line in ipairs(lines) do
      local project = inline.project(line, options, policy.context(rule))
      if project.hazard then return {}, nil, true end
      projects[#projects + 1] = project
      evidence_sum(total, project)
    end
    return projects, total, false
  end

  local function transform_prose(block, rule, context)
    local projects, evidence
    if include(rule, false) then
      local hazard
      projects, evidence, hazard = block_projects(block, rule)
      if hazard then return block end
    end
    local base = resolve_direction(rule, evidence, context.direction, policy)
    local annotate = rule.explicit == nil and base and base ~= context.represented
    if projects then
      if block.tag == "LineBlock" then
        local lines = pandoc.List{}
        for _, project in ipairs(projects) do lines:insert(inline.render(project, base, visit_note)) end
        block.content = lines
      else
        block.content = inline.render(projects[1], base, visit_note)
      end
    end
    if annotate then
      if block.tag == "Header" then
        block.attributes.dir = base
      elseif block.tag == "Plain" then
        if projects then block.content = inline_base(block.content, base, context.represented) end
      else
        block = pandoc.Div({block}, {dir = base})
      end
    end
    return block
  end

  local function transform_div(block, rule, context)
    local evidence
    if include(rule, false) and rule.role == "prose" and rule.direction == "auto" and rule.explicit == nil then
      evidence = {ltr = 0, rtl = 0}
      for _, child in ipairs(block.content) do
        if prose_blocks[child.tag] then
          local child_rule = policy.resolve(child, options, policy.context(rule))
          if include(child_rule, false) and child_rule.role == "prose" then
            local _, counted = block_projects(child, child_rule)
            if counted then evidence_sum(evidence, counted) end
          end
        end
      end
    end
    local base = resolve_direction(rule, evidence, context.direction, policy)
    local assign = rule.explicit == nil and base and base ~= context.represented
      and (policy.known_direction(rule.direction) or (rule.direction == "auto" and evidence and evidence.first))
    if assign then block.attributes.dir = base end
    if include(rule, false) then
      block.content = walk_blocks(block.content, context_after(rule, base, context, assign))
    end
    return block
  end

  local function caption_with(caption, rule, context)
    if caption.short ~= nil then
      caption.short = transform_inline_unit(caption.short, {
        role = "prose", direction = "auto", strategy = rule.strategy, threshold = rule.threshold,
        local_strategy = rule.local_strategy, local_threshold = rule.local_threshold,
      }, context)
    end
    caption.long = walk_blocks(caption.long, context)
    return caption
  end

  -- Direction settings on structural slots are inherited by cell text.
  -- Native layout attributes come from the input tree.
  local function with_shape(item, kind, context, visit)
    local rule = policy.resolve(item, options, context, kind)
    if include(rule, true) then
      local base = resolve_direction(rule, nil, context.direction, policy)
      visit(item, context_after(rule, base, context), rule)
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

  local function transform_definitions(block, rule, context)
    local items = block.content
    for _, item in ipairs(items) do
      item[1] = transform_inline_unit(item[1], {
        role = "prose", direction = "auto", strategy = rule.strategy, threshold = rule.threshold,
        local_strategy = rule.local_strategy, local_threshold = rule.local_threshold,
      }, context)
      item[2] = item[2]:map(function(definition) return walk_blocks(definition, context) end)
    end
    block.content = items
  end

  local function visit(block, context)
    local tag = block.tag
    local rule = policy.resolve(block, options, context)
    if rule.opaque then return block end
    if prose_blocks[tag] then return transform_prose(block, rule, context) end
    if tag == "Div" then return transform_div(block, rule, context) end
    local base = resolve_direction(rule, nil, context.direction, policy)
    local child_context = context_after(rule, base, context)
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
      block.content = block.content:map(function(item) return walk_blocks(item, child_context) end)
    elseif tag == "DefinitionList" and include(rule, true) then
      transform_definitions(block, rule, child_context)
    end
    return block
  end

  function walk_blocks(blocks, context)
    return blocks:map(function(block) return visit(block, context) end)
  end

  local base = policy.known_direction(doc.meta.dir)
  doc.blocks = walk_blocks(doc.blocks, {direction = base, represented = base})
  return doc
end

return M
