local M = {}

local ZWNJ = utf8.char(0x200C)
local rendered = "data-pandorient-rendered-code"

function M.classify(format)
  if type(format) ~= "string" then return "unknown" end
  format = format:match("^%s*(.-)%s*$"):lower()
  if format == "" or format == "pdf" or format:match("%.lua$") or format:find("[/\\]") then
    return "unknown"
  end
  if format == "latex" or format == "beamer" then return "latex" end
  return "other"
end

function M.list_prefix_enabled(target)
  return target ~= "other"
end

-- The task tokens are part of the list label. Keep them outside prose markup.
function M.item_head(inlines, task_list, insert_marker)
  local prefix, body = pandoc.Inlines{}, pandoc.Inlines{}
  local first = 1
  if task_list and #inlines >= 2 and inlines[1].tag == "Str" and inlines[2].tag == "Space"
      and (inlines[1].text == "☐" or inlines[1].text == "☒") then
    prefix:extend({inlines[1], inlines[2]})
    first = 3
  end
  if insert_marker then
    local found = false
    while inlines[first] and inlines[first].tag == "Str" do
      local text = inlines[first].text
      local offset = 1
      while text:sub(offset, offset + #ZWNJ - 1) == ZWNJ do offset = offset + #ZWNJ end
      if offset == 1 then break end
      found = true
      prefix:insert(pandoc.Str(text:sub(1, offset - 1)))
      first = first + 1
      if offset <= #text then
        body:insert(pandoc.Str(text:sub(offset)))
        break
      end
    end
    if not found then prefix:insert(pandoc.Str(ZWNJ)) end
  end
  for i = first, #inlines do body:insert(inlines[i]) end
  return prefix, body
end

function M.marker()
  return pandoc.Plain{pandoc.Str(ZWNJ)}
end

function M.is_rendered(span)
  if span.tag ~= "Span" or span.attributes[rendered] ~= "inline" or span.attributes.dir ~= "ltr" then
    return false
  end
  local rtl = false
  for _, item in ipairs(span.content) do
    if item.tag == "Span" and item.attributes.dir == "rtl" and #item.content == 1
        and item.content[1].tag == "Code" then
      rtl = true
    elseif item.tag ~= "Code" then
      return false
    end
  end
  return rtl
end

function M.new(target, writer_options)
  return {target = target, writer_options = writer_options or {}, warnings = {}}
end

local function unsupported(item, state)
  local options = state.writer_options
  if options.highlight_method == "idiomatic" or options.listings then return "listings" end
  for _, class in ipairs(item.classes) do
    if class == "literate" then return "literate source" end
  end
  if item.text:find("[\r\n]") then return "noncanonical line breaks" end
end

function M.render_inline(item, runs, state)
  local reason = unsupported(item, state)
  if reason then
    if not state.warnings[reason] then
      state.warnings[reason] = true
      io.stderr:write("PandOrient: using native inline code rendering for ", reason, "\n")
    end
    return
  end
  local rendered_code = pandoc.Inlines{}
  for _, run in ipairs(runs) do
    local code = pandoc.Code(item.text:sub(run.first, run.last))
    if run.rtl then code = pandoc.Span({code}, {dir = "rtl"}) end
    rendered_code:insert(code)
  end
  local wrapper = pandoc.Span(rendered_code, item.attr)
  wrapper.attributes.dir = "ltr"
  wrapper.attributes[rendered] = "inline"
  return wrapper
end

return M
