local root = pandoc.path.directory(PANDOC_SCRIPT_FILE)
local function sibling(name)
  return dofile(pandoc.path.join{root, "pandorient", name .. ".lua"})
end

if PANDOC_VERSION < pandoc.types.Version{3, 14} then
  error("PandOrient requires Pandoc 3.14 or later", 0)
end

local policy = sibling("policy")
local document = sibling("document")
local unicode = sibling("unicode")(sibling("unicode_data"))
local inline = sibling("inline")(unicode, policy)

return {{Pandoc = function(doc)
  local options = policy.read(doc.meta)
  if not options.enabled then return doc end
  return document.run(doc, options, policy, inline)
end}}
