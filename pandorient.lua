local root = pandoc.path.directory(PANDOC_SCRIPT_FILE)
local function sibling(name)
  return dofile(pandoc.path.join{root, "pandorient", name .. ".lua"})
end

assert(PANDOC_VERSION >= pandoc.types.Version{3, 9}, "PandOrient requires Pandoc 3.9 or later")

local policy = sibling("policy")
local document = sibling("document")
local unicode = sibling("unicode")(sibling("unicode_data"))
local latex = sibling("latex")
local inline = sibling("inline")(unicode, policy, latex)

return {{Pandoc = function(doc)
  local options = policy.read(doc.meta, unicode)
  if not options.enabled then return doc end
  local writer = latex.new(latex.classify(FORMAT), PANDOC_WRITER_OPTIONS)
  return document.run(doc, options, policy, inline, latex, writer)
end}}
