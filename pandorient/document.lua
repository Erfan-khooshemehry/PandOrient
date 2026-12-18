local M = {}

local function validate_blocks(blocks, options, context, policy)
  for _, block in ipairs(blocks) do
    local resolved = policy.resolve(block, options, context)
    if not resolved.opaque and resolved.traversal == "all" and block.tag == "Div" then
      validate_blocks(block.content, options, policy.context(resolved, context.direction), policy)
    end
  end
end

function M.run(doc, options, policy)
  validate_blocks(doc.blocks, options, {direction = policy.known_direction(doc.meta.dir)}, policy)
  return doc
end

return M
