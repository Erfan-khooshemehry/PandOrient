local M = {}

local opposite = {ltr = "rtl", rtl = "ltr"}

local function select_direction(evidence, resolved, fallback)
  local first = evidence.first
  if not first then return fallback end
  local other = opposite[first]
  if resolved.strategy == "dominant" and evidence[other] > evidence[first] then return other end
  if resolved.strategy == "hybrid" and evidence[other] / (evidence.ltr + evidence.rtl) > resolved.threshold then
    return other
  end
  return first
end

local function resolve_direction(rule, projection, context, policy)
  if rule.explicit ~= nil then return policy.known_direction(rule.explicit) end
  local forced = policy.known_direction(rule.direction)
  if forced then return forced end
  if rule.direction == "auto" and rule.role == "prose" then
    return select_direction(projection, rule, context.direction)
  end
  return context.direction
end

local function blocks(input, options, context, policy, inline)
  local output = pandoc.Blocks{}
  for _, block in ipairs(input) do
    local resolved = policy.resolve(block, options, context)
    if not resolved.opaque and resolved.traversal == "all" then
      if block.tag == "Div" then
        local parent = resolve_direction(resolved, {}, context, policy)
        block.content = blocks(block.content, options, policy.context(resolved, parent), policy, inline)
      elseif block.tag == "Header" or block.tag == "Para" then
        local projection = inline.project(block.content, options, policy.context(resolved))
        if not projection.hazard then
          local base = resolve_direction(resolved, projection, context, policy)
          block.content = inline.render(projection, base)
          if resolved.explicit == nil and base and base ~= context.direction then
            if block.tag == "Header" then block.attributes.dir = base
            else block = pandoc.Div({block}, {dir = base}) end
          end
        end
      end
    end
    output:insert(block)
  end
  return output
end

function M.run(doc, options, policy, inline)
  doc.blocks = blocks(doc.blocks, options, {direction = policy.known_direction(doc.meta.dir)}, policy, inline)
  return doc
end

return M
