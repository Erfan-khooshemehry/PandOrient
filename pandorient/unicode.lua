local function range_value(ranges, cp)
  local low, high = 0, #ranges // 3 - 1
  while low <= high do
    local index = (low + high) // 2
    local offset = index * 3 + 1
    if cp < ranges[offset] then
      high = index - 1
    elseif cp > ranges[offset + 1] then
      low = index + 1
    else
      return ranges[offset + 2]
    end
  end
  return 0
end

-- Values correspond to the generated Grapheme_Cluster_Break table.
local CR, LF, CONTROL, EXTEND, ZWJ, RI, PREPEND, SPACING, L, V, T, LV, LVT =
  1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13
local function hard(class)
  return class == CR or class == LF or class == CONTROL
end

return function(data)
  local M = {brackets = data.brackets, script_names = {}}
  for _, name in ipairs(data.script_names) do M.script_names[name] = true end

  function M.script(cp)
    return data.script_names[range_value(data.scripts, cp)]
  end

  function M.terminal(cp)
    return range_value(data.terminals, cp) ~= 0
  end

  function M.character(cp)
    return range_value(data.characters, cp)
  end

  function M.bidi_control(cp)
    return range_value(data.controls, cp) ~= 0
  end

  function M.cluster_state()
    return {regional = 0, conjunct = 0}
  end

  function M.cluster_break(state, cp)
    local current, previous = range_value(data.graphemes, cp), state.previous
    local conjunct = range_value(data.conjuncts, cp)
    local pictograph = range_value(data.pictographs, cp) ~= 0
    local breaks = true
    if previous == CR and current == LF then
      breaks = false
    elseif previous == nil or hard(previous) or hard(current) then
      breaks = true
    elseif previous == L and (current == L or current == V or current == LV or current == LVT) then
      breaks = false
    elseif (previous == LV or previous == V) and (current == V or current == T) then
      breaks = false
    elseif (previous == LVT or previous == T) and current == T then
      breaks = false
    elseif current == EXTEND or current == ZWJ or current == SPACING or previous == PREPEND then
      breaks = false
    elseif conjunct == 1 and state.conjunct == 2 then
      breaks = false
    elseif pictograph and state.emoji_zwj then
      breaks = false
    elseif current == RI and state.regional % 2 == 1 then
      breaks = false
    end

    state.regional = current == RI and (state.regional + 1) or 0
    if conjunct == 1 then
      state.conjunct = 1
    elseif conjunct == 3 and state.conjunct ~= 0 then
      state.conjunct = 2
    elseif conjunct ~= 2 then
      state.conjunct = 0
    end
    state.emoji_zwj = current == ZWJ and state.emoji
    state.emoji = pictograph or (current == EXTEND and state.emoji)
    state.previous = current
    return breaks
  end

  return M
end
