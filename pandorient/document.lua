local M = {}

local opposite = {ltr = "rtl", rtl = "ltr"}

local function collect(inlines, options, context, policy, unicode, evidence)
  for _, item in ipairs(inlines) do
    if item.tag == "Str" then
      for _, cp in utf8.codes(item.text) do
        local direction = ({[1] = "ltr", [2] = "rtl"})[unicode.character(cp)]
        if direction then
          evidence.first = evidence.first or direction
          evidence[direction] = evidence[direction] + 1
        end
      end
    elseif item.tag == "Span" then
      local resolved = policy.resolve(item, options, context)
      if not resolved.opaque and resolved.traversal == "all" then
        collect(item.content, options, context, policy, unicode, evidence)
      end
    end
  end
end

function M.select_direction(evidence, resolved, fallback)
  local first = evidence.first
  if not first then return fallback end
  local other = opposite[first]
  if resolved.strategy == "dominant" and evidence[other] > evidence[first] then return other end
  if resolved.strategy == "hybrid" and evidence[other] / (evidence.ltr + evidence.rtl) > resolved.threshold then
    return other
  end
  return first
end

local function blocks(input, options, context, policy, unicode)
  local output = pandoc.Blocks{}
  for _, block in ipairs(input) do
    local resolved = policy.resolve(block, options, context)
    if not resolved.opaque and resolved.traversal == "all" then
      if block.tag == "Div" then
        local parent = context.direction
        if resolved.explicit ~= nil then parent = policy.known_direction(resolved.explicit) end
        block.content = blocks(block.content, options, policy.context(resolved, parent), policy, unicode)
      elseif block.tag == "Header" or block.tag == "Para" then
        local evidence = {ltr = 0, rtl = 0}
        local base
        collect(block.content, options, context, policy, unicode, evidence)
        if resolved.explicit ~= nil then
          base = policy.known_direction(resolved.explicit)
        elseif resolved.direction == "ltr" or resolved.direction == "rtl" then
          base = resolved.direction
        elseif resolved.direction == "auto" then
          base = M.select_direction(evidence, resolved, context.direction)
        end
        if resolved.explicit == nil and base and base ~= context.direction then
          if block.tag == "Header" then block.attributes.dir = base
          else block = pandoc.Div({block}, {dir = base}) end
        end
      end
    end
    output:insert(block)
  end
  return output
end

function M.run(doc, options, policy, unicode)
  doc.blocks = blocks(doc.blocks, options, {direction = policy.known_direction(doc.meta.dir)}, policy, unicode)
  return doc
end

return M
