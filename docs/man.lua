-- Sets the lists, tables and examples of a man page. The texts of a list stand in one column beside the terms, a term
-- wider than WIDEST on a line of its own. A command stands below the line that announces it, four columns in. A table gets
-- column widths that fit a page of 80 columns, so tbl wraps its cells and cuts none. In a page of any format a word such
-- as SLOT@REV or https://HOST/PATH is text and no link.
local function text_of(link)
  local text = pandoc.utils.stringify(link)
  return (link.target == text or link.target == "mailto:" .. text) and link.content or nil
end

if FORMAT ~= "man" then
  return { { Link = text_of } }
end

local WIDEST = 28 -- the widest term that shares a line with its text
local DEEPER = 4 -- the indent of an example, and of a text below its term
local TEXT = { columns = PANDOC_WRITER_OPTIONS.columns, wrap_text = PANDOC_WRITER_OPTIONS.wrap_text }
local TAG = { columns = PANDOC_WRITER_OPTIONS.columns, wrap_text = "wrap-none" }
local set -- the function that sets a list of blocks, below

local function raw(text)
  return pandoc.RawBlock("man", text)
end

-- BLOCKS as the man writer writes them with OPTIONS, without the newlines at the end
local function man(blocks, options)
  return (pandoc.write(pandoc.Pandoc(blocks), "man", options):gsub("\n+$", ""))
end

-- INLINES on one line; the writer begins a new one after each word that ends as a sentence does, such as ID...
local function line(inlines)
  return (man({ pandoc.Plain(inlines) }, TAG):gsub("\n", " "))
end

local function plain(block)
  return block.t == "Para" and pandoc.Plain(block.content) or block
end

-- the lines of LIST, its texts INDENT columns in, or beside its widest term of at most WIDEST
local function definition_list(list, indent)
  local widest = 0
  for _, item in ipairs(list.content) do
    local wide = utf8.len(pandoc.utils.stringify(item[1]))
    widest = wide <= WIDEST and math.max(widest, wide) or widest
  end
  indent = indent or (widest > 0 and widest + 2 or DEEPER)
  local out = { ".PD 0" }
  for _, item in ipairs(list.content) do
    local term = item[1]:walk({ Code = function(code) return pandoc.Strong(code) end })
    table.insert(out, ".TP " .. indent .. "n")
    table.insert(out, line(term))
    for _, blocks in ipairs(item[2]) do
      local first, rest = blocks[1], { table.unpack(blocks, 2) }
      if first then
        table.insert(out, man(set({ plain(first) }), TEXT))
      end
      if #rest > 0 then
        table.insert(out, ".RS " .. indent .. "n")
        table.insert(out, man(set(rest), TEXT))
        table.insert(out, ".RE")
      end
    end
  end
  table.insert(out, ".PD")
  return raw(table.concat(out, "\n"))
end

-- a kind of a list: its usage lines, and below them, deeper, its sentence, its fields and what they hold
local function kind(div)
  local out = {}
  for _, block in ipairs(div.content) do
    if block.t == "LineBlock" then
      table.insert(out, ".PP")
      for n, text in ipairs(block.content) do
        table.insert(out, (n > 1 and ".br\n" or "") .. line(text))
      end
    elseif block.t == "BlockQuote" then
      table.insert(out, ".RS " .. DEEPER .. "n")
      local rest = {}
      for n, part in ipairs(block.content) do
        if n <= 2 then
          table.insert(out, (n > 1 and ".br\n" or "") .. man({ plain(part) }, TEXT))
        else
          table.insert(rest, part)
        end
      end
      if #rest > 0 then
        table.insert(out, man(set(rest), TEXT))
      end
      table.insert(out, ".RE")
    else
      table.insert(out, man(set({ block }), TEXT))
    end
  end
  return raw(table.concat(out, "\n"))
end

-- a command or a file, DEEPER columns in; right below the line that ANNOUNCED it
local function example(block, announced)
  local text = man({ block }, TEXT):gsub("^%.IP\n", ""):gsub("\n%.PP$", "")
  return raw((announced and "" or ".sp\n") .. ".RS " .. DEEPER .. "n\n" .. text .. "\n.RE")
end

-- whether an item of LIST holds more than one line of text, which the man writer sets better than .PD 0
local function short(list)
  for _, item in ipairs(list.content) do
    if #item ~= 1 or item[1].t ~= "Plain" then
      return false
    end
  end
  return true
end

function set(blocks)
  local out, last = pandoc.Blocks({}), nil
  for _, block in ipairs(blocks) do
    local announced = last ~= nil and last.t == "Para" and pandoc.utils.stringify(last):sub(-1) == ":"
    local bullets = block.t == "BulletList" and short(block)
    if last ~= nil and (last.t == "Para" or last.t == "Plain") and not announced and (bullets or block.t == "DefinitionList") then
      out:insert(raw(".sp"))
    end
    if block.t == "DefinitionList" then
      out:insert(definition_list(block))
    elseif block.t == "Div" and block.classes:includes("commands") then
      for _, list in ipairs(block.content) do
        out:insert(definition_list(list, WIDEST + 2))
      end
    elseif block.t == "Div" and block.classes:includes("kind") then
      out:insert(kind(block))
    elseif block.t == "CodeBlock" then
      out:insert(example(block, announced))
    elseif bullets then
      out:insert(raw(".PD 0"))
      out:insert(block)
      out:insert(raw(".PD"))
    else
      out:insert(block)
    end
    last = block
  end
  return out
end

local PAGE, MARGIN, STEP, GAP = 78, 5, 7, 3 -- columns of a line, a section's indent, a list's indent, between cells
local LINE = 70 -- the columns the man writer takes a table of width 1 for

-- the lines WORDS fill at WIDTH columns, as groff breaks them
local function lines_at(words, width)
  local lines, at = 1, 0
  for _, word in ipairs(words) do
    if at > 0 and at + 1 + word > width then
      lines, at = lines + 1, word
    else
      at = at + word + (at > 0 and 1 or 0)
    end
  end
  return lines
end

-- TABLE with widths: each column at most as wide as its longest cell and at least as its longest word, and of all such
-- widths those that give the fewest lines. A table of more than MOST columns gives each an equal part of the page.
local MOST = 4
local function fit(table_, indent)
  local simple = pandoc.utils.to_simple_table(table_)
  local count = #simple.aligns
  local rows = { simple.headers, table.unpack(simple.rows) }
  local natural, least, cells = {}, {}, {}
  for column = 1, count do
    natural[column], least[column], cells[column] = 1, 1, {}
    for n, row in ipairs(rows) do
      local words, whole = {}, -1
      for word in pandoc.utils.stringify(row[column] or {}):gmatch("%S+") do
        table.insert(words, utf8.len(word))
        whole = whole + 1 + utf8.len(word)
        least[column] = math.max(least[column], utf8.len(word))
      end
      cells[column][n] = words
      natural[column] = math.max(natural[column], whole)
    end
  end
  local room = PAGE - MARGIN - indent - GAP * (count - 1)
  local best, widths = math.huge, {}
  -- tries the widths of COLUMN and those after it, LEFT being what they share and HEIGHTS the lines of each row so far
  local function try(column, left, heights, chosen)
    local after = 0
    for later = column + 1, count do
      after = after + least[later]
    end
    local most = math.min(natural[column], math.max(left - after, least[column]))
    for width = column == count and most or least[column], most do
      local taller, total = {}, 0
      for n, words in ipairs(cells[column]) do
        taller[n] = math.max(heights[n], lines_at(words, width))
        total = total + taller[n]
      end
      if total < best then
        chosen[column] = width
        if column == count then
          best, widths = total, { table.unpack(chosen) }
        else
          try(column + 1, left - width, taller, chosen)
        end
      end
    end
  end
  if count > MOST then
    for column = 1, count do
      widths[column] = math.floor(room / count)
    end
  else
    local none = {}
    for n = 1, #rows do
      none[n] = 0
    end
    try(1, room, none, {})
  end
  for column = 1, count do
    simple.widths[column] = widths[column] / LINE
  end
  return pandoc.utils.from_simple_table(simple)
end

local function fit_all(blocks, indent)
  for i, block in ipairs(blocks) do
    if block.t == "Table" then
      blocks[i] = fit(block, indent)
    elseif block.t == "DefinitionList" then
      for _, item in ipairs(block.content) do
        for _, definition in ipairs(item[2]) do
          fit_all(definition, indent + STEP)
        end
      end
    elseif block.t == "BulletList" or block.t == "OrderedList" then
      for _, item in ipairs(block.content) do
        fit_all(item, indent + 4)
      end
    elseif block.t == "BlockQuote" or block.t == "Div" then
      fit_all(block.content, indent + DEEPER)
    end
  end
  return blocks
end

function Pandoc(doc)
  doc = doc:walk({ Link = text_of })
  fit_all(doc.blocks, 0)
  -- man runs tbl on a page that says so, and the writer misses a table inside a list that this has written
  doc:walk({ Table = function() doc.meta["has-tables"] = true end })
  doc.blocks = set(doc.blocks)
  return doc
end
