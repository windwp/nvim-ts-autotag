local log = require("nvim-ts-autotag._log")
local TagConfigs = require("nvim-ts-autotag.config.init")
local Setup = require("nvim-ts-autotag.config.plugin")
local utils = require("nvim-ts-autotag.utils")

local M = {}

local function is_in_table(tbl, val)
    if tbl == nil then
        return false
    end
    for _, value in pairs(tbl) do
        if val == value then
            return true
        end
    end
    return false
end

M.is_supported = function(lang)
    return TagConfigs:get(lang) ~= nil
end

local buffer_tag = {}
local buffer_filetype = {}
local autocmd = {}

local setup_ts_tag = function()
    local bufnr = vim.api.nvim_get_current_buf()
    local tag_pats = TagConfigs:get_patterns(vim.bo.filetype)
    if tag_pats then
        buffer_tag[bufnr] = tag_pats
    else
        -- HACK: Crappy fallback
        buffer_tag[bufnr] = TagConfigs:get_patterns("html")
    end
end

local function is_in_template_tag()
    local cursor_node = utils.get_node_at_cursor(-1)
    if not cursor_node then
        return false
    end

    local has_element = false
    local has_template_string = false

    local current_node = cursor_node
    local visited_nodes = {}
    while not (has_element and has_template_string) and current_node do
        local node_id = current_node:id()
        if visited_nodes[node_id] then
            break
        end
        visited_nodes[node_id] = true
        if not has_element and current_node:type() == "element" then
            has_element = true
        end
        if not has_template_string and current_node:type() == "template_string" then
            has_template_string = true
        end
        current_node = current_node:parent()
    end

    return has_element and has_template_string
end

---@return nvim-ts-autotag.FiletypeConfig.patterns?
local function get_ts_tag()
    if is_in_template_tag() then
        return TagConfigs:get_patterns("html")
    else
        return buffer_tag[vim.api.nvim_get_current_buf()]
    end
end

local function find_child_match(opts)
    local target = opts.target
    local pattern = opts.pattern
    local skip_tag_pattern = opts.skip_tag_pattern
    if target == nil or pattern == nil then
        return nil
    end
    for _, ptn in pairs(pattern) do
        for node in target:iter_children() do
            local node_type = node:type()
            if node_type ~= nil and node_type == ptn and not is_in_table(skip_tag_pattern, node_type) then
                return node
            end
        end
    end
end

local function find_parent_match(opts)
    local target = opts.target
    local max_depth = opts.max_depth or 10
    local pattern = opts.pattern
    local skip_tag_pattern = opts.skip_tag_pattern
    if target == nil or pattern == nil then
        return nil
    end
    for _, ptn in pairs(pattern) do
        local cur_node = target
        local cur_depth = 0
        while cur_node ~= nil do
            local node_type = cur_node:type()
            if is_in_table(skip_tag_pattern, node_type) then
                return nil
            end
            if node_type ~= nil and node_type == ptn then
                return cur_node
            elseif cur_depth < max_depth then
                cur_depth = cur_depth + 1
                cur_node = cur_node:parent()
            else
                cur_node = nil
            end
        end
    end
    return nil
end

local function get_tag_name(node)
    local tag_name = nil
    if node ~= nil then
        tag_name = utils.get_node_text(node)[1]
        if tag_name and #tag_name > 3 then
            tag_name = tag_name:gsub("</", ""):gsub(">", ""):gsub("<", "")
        end
    end
    return tag_name
end

local function find_tag_node(opt)
    local target = opt.target or utils.get_node_at_cursor(-1)
    local tag_pattern = opt.tag_pattern
    local name_tag_pattern = opt.name_tag_pattern
    local skip_tag_pattern = opt.skip_tag_pattern
    local find_child = opt.find_child or false
    local node
    if find_child then
        node = find_child_match({
            target = target,
            pattern = tag_pattern,
            skip_tag_pattern = skip_tag_pattern,
        })
    else
        node = find_parent_match({
            target = target,
            pattern = tag_pattern,
            skip_tag_pattern = skip_tag_pattern,
        })
    end
    if node == nil then
        return nil
    end
    local name_node = find_child_match({
        target = node,
        pattern = name_tag_pattern,
    })
    if name_node then
        return name_node
    end

    -- check current node is have same name of tag_match
    if is_in_table(name_tag_pattern, node:type()) then
        return node
    end
    return name_node
end

local function find_child_tag_node(opt)
    opt.find_child = true
    return find_tag_node(opt)
end

local function find_start_tag(current)
    local ts_tag = get_ts_tag()
    if not ts_tag then
        return nil
    end
    local target = nil

    target = find_child_match({
        target = current:parent(),
        pattern = ts_tag.start_tag_pattern,
    })

    if target ~= nil then
        return target
    end

    target = find_child_match({
        target = current,
        pattern = ts_tag.start_tag_pattern,
    })

    return target
end

local function check_close_tag(close_slash_tag)
    local ts_tag = get_ts_tag()
    if not ts_tag then
        return false
    end

    local target = nil

    if close_slash_tag then
        -- Find start node from non closed tag
        local current = utils.get_node_at_cursor(-1)
        -- log.debug(current)
        target = find_start_tag(current)
        -- log.debug(target)
    end

    local tag_node = find_tag_node({
        target = target,
        tag_pattern = ts_tag.start_tag_pattern,
        name_tag_pattern = ts_tag.start_name_tag_pattern,
        skip_tag_pattern = ts_tag.skip_tag_pattern,
    })
    if tag_node ~= nil then
        local tag_name = get_tag_name(tag_node)
        if tag_name ~= nil and utils.list_contains(ts_tag.skip_tag_pattern, tag_name) then
            return false
        end
        if tag_node ~= nil then
            -- case 6,9 check close on exist node
            local element_node = find_parent_match({
                target = tag_node,
                pattern = ts_tag.element_tag,
                max_depth = 2,
            })
            local close_tag_node = find_child_tag_node({
                target = element_node,
                tag_pattern = ts_tag.end_tag_pattern,
                name_tag_pattern = ts_tag.end_name_tag_pattern,
            })
            if close_tag_node ~= nil then
                local start_row = tag_node:range()
                local close_start_row = close_tag_node:range()
                if start_row == close_start_row and tag_name == get_tag_name(close_tag_node) then
                    return false
                end
            end
        end
        return true, tag_name
    end
    return false
end

local function is_cursor_after(regex, offset)
    local col = vim.fn.col(".") + offset
    return col > 0 and vim.api.nvim_get_current_line():match("^" .. regex, col) ~= nil
end

local function keycode(str)
    return vim.api.nvim_replace_termcodes(str, true, true, true)
end

local function move_cursor_left(n)
    return string.rep(keycode("<C-G>U<Left>"), n)
end

local function feedkeys(keys)
    if not vim.o.lazyredraw then
        -- 'lz' is short for 'lazyredraw'
        keys = keycode("<Cmd>set lz<CR>") .. keys .. keycode("<Cmd>set nolz<CR>")
    end
    -- The last parameter, `escape_ks`, needs to be true, otherwise some Unicode
    -- characters won't be inserted correctly (those that when encoded in UTF-8,
    -- end with the byte 0x80).
    vim.api.nvim_feedkeys(keys, "ni", true)
end

local function in_replace_mode()
    return vim.api.nvim_get_mode().mode:sub(1, 1) == "R"
end

M.close_tag = function()
    if in_replace_mode() then
        return
    end
    local ok, buf_parser = pcall(vim.treesitter.get_parser)
    if not ok or not buf_parser then
        return
    end
    buf_parser:parse(true)
    local result, tag_name = check_close_tag()
    if result == true and tag_name ~= nil then
        local closing_tag = "</" .. tag_name .. ">"
        local columns = vim.fn.strchars(closing_tag, true)
        feedkeys(closing_tag .. move_cursor_left(columns))
    elseif is_cursor_after("<>", -2) and utils.is_react_file() then
        local node = utils.get_node_at_cursor(-1)
        if node and node:type() == "jsx_opening_element" then
            feedkeys("</>" .. move_cursor_left(3))
        end
    end
end

M.close_slash_tag = function()
    if not in_replace_mode() and is_cursor_after("</", -2) then
        local ok, buf_parser = pcall(vim.treesitter.get_parser)
        if not ok or not buf_parser then
            return
        end
        buf_parser:parse(true)
        local result, tag_name = check_close_tag(true)
        if result == true and tag_name ~= nil then
            feedkeys(tag_name .. ">")
        end
    end
end

local function replace_text_node(node, tag_name)
    if node == nil then
        return
    end
    local start_row, start_col, end_row, end_col = node:range()
    if start_row == end_row then
        vim.api.nvim_buf_set_text(0, start_row, start_col, end_row, end_col, { tag_name })
    end
end

local function validate_tag_regex(node, start_regex, end_regex)
    if node == nil then
        return false
    end
    local texts = utils.get_node_text(node)
    if string.match(texts[1], start_regex) and string.match(texts[#texts], end_regex) then
        return true
    end
    return false
end

local function validate_start_tag(node)
    return validate_tag_regex(node, "^%<%w", "%>$")
end

local function validate_close_tag(node)
    return validate_tag_regex(node, "^%<%/%w", "%>$")
end

local function rename_start_tag()
    local ts_tag = get_ts_tag()
    if not ts_tag then
        return
    end
    local tag_node = find_tag_node({
        tag_pattern = ts_tag.start_tag_pattern,
        name_tag_pattern = ts_tag.start_name_tag_pattern,
        skip_tag_pattern = ts_tag.skip_tag_pattern,
    })

    if tag_node == nil then
        return
    end
    if not validate_start_tag(tag_node:parent()) then
        return
    end

    local tag_name = get_tag_name(tag_node)
    local parent_node = tag_node

    tag_node = find_parent_match({
        target = parent_node,
        pattern = ts_tag.element_tag,
        max_depth = 2,
    })

    if tag_node == nil then
        return
    end

    local close_tag_node = find_child_tag_node({
        target = tag_node,
        tag_pattern = ts_tag.close_tag_pattern,
        name_tag_pattern = ts_tag.close_name_tag_pattern,
    })

    if close_tag_node == nil then
        close_tag_node = find_child_tag_node({
            target = tag_node:parent(),
            tag_pattern = ts_tag.close_tag_pattern,
            name_tag_pattern = ts_tag.close_name_tag_pattern,
        })
    end

    if close_tag_node ~= nil then
        log.debug(close_tag_node:type())
        local close_tag_name = get_tag_name(close_tag_node)
        -- verify parent node is same of close_tag_node (test case: 22)
        if close_tag_node ~= nil and tag_node ~= nil then
            local tag_parent = get_tag_name(tag_node:parent())
            -- log.debug(utils.dump_node(tag_node:parent()))
            if tag_parent == close_tag_name and not utils.verify_node(tag_node:parent(), close_tag_name) then
                log.debug("skip it have same")
                return
            end
        end
        if tag_name ~= close_tag_name then
            -- log.debug("do replace")
            -- log.debug(tag_name)
            -- log.debug(close_tag_name)
            if close_tag_name == ">" then
                tag_name = tag_name .. ">"
            end
            replace_text_node(close_tag_node, tag_name)
        end
    end
end

local function rename_end_tag()
    local ts_tag = get_ts_tag()
    if not ts_tag then
        return
    end
    local tag_node = find_tag_node({
        tag_pattern = ts_tag.close_tag_pattern,
        name_tag_pattern = ts_tag.close_name_tag_pattern,
    })
    if tag_node == nil then
        return
    end

    -- we check if that node text match </>
    if not (validate_close_tag(tag_node:parent()) or validate_close_tag(tag_node)) then
        return
    end

    local tag_name = get_tag_name(tag_node)
    tag_node = find_parent_match({
        target = tag_node,
        pattern = ts_tag.element_tag,
        max_depth = 2,
    })
    if tag_node == nil then
        return
    end
    local start_tag_node = find_child_tag_node({
        target = tag_node,
        tag_pattern = ts_tag.start_tag_pattern,
        name_tag_pattern = ts_tag.start_name_tag_pattern,
    })
    if start_tag_node and not validate_start_tag(start_tag_node:parent()) then
        return
    end
    if start_tag_node ~= nil then
        local start_tag_name = get_tag_name(start_tag_node)
        if tag_name ~= start_tag_name then
            log.debug("replace end tag")
            replace_text_node(start_tag_node, tag_name)
        end
    end
end

M.rename_tag = function()
    -- only rename if the last typed character was a word char
    if is_cursor_after("%w", 0) then
        local ok, parser = pcall(vim.treesitter.get_parser)
        if not ok or not parser then
            return
        end
        parser:parse(true)
        rename_start_tag()
        rename_end_tag()
    end
end

local keymap_desc = "nvim-ts-autotag"

local function plug(name)
    return "<Plug>nvim-ts-autotag." .. name
end

M.attach = function(bufnr)
    bufnr = bufnr or vim.api.nvim_get_current_buf()
    if buffer_tag[bufnr] then
        if buffer_filetype[bufnr] == vim.bo[bufnr].filetype then
            return
        end
        M.detach(bufnr)
    end
    ---@diagnostic disable-next-line: invisible
    if not Setup.did_setup() then
        local _, ts_configs = pcall(require, "nvim-treesitter.configs")
        if not ts_configs then
            M.setup({ opts = {} })
        end

        local config = ts_configs.get_module("autotag")
        Setup.setup(config)
    end

    if TagConfigs:get(vim.bo.filetype) ~= nil then
        setup_ts_tag()
        buffer_filetype[bufnr] = vim.bo.filetype
        local group = vim.api.nvim_create_augroup("nvim-ts-autotag-" .. bufnr, { clear = true })

        local keymap_opts = { buffer = bufnr, silent = true, desc = keymap_desc }
        if Setup.get_opts(vim.bo.filetype).enable_close then
            vim.keymap.set("i", plug("close_tag"), M.close_tag, keymap_opts)
            vim.keymap.set("i", ">", ">" .. plug("close_tag"), keymap_opts)
        end
        if Setup.get_opts(vim.bo.filetype).enable_close_on_slash then
            vim.keymap.set("i", plug("close_slash_tag"), M.close_slash_tag, keymap_opts)
            vim.keymap.set("i", "/", "/" .. plug("close_slash_tag"), keymap_opts)
        end

        if Setup.get_opts(vim.bo.filetype).enable_rename then
            autocmd[bufnr] = vim.api.nvim_create_autocmd("InsertLeave", {
                group = group,
                buffer = bufnr,
                callback = M.rename_tag,
            })
        end
    end
end

M.detach = function(bufnr)
    bufnr = tonumber(bufnr) or vim.api.nvim_get_current_buf()
    buffer_tag[bufnr] = nil
    buffer_filetype[bufnr] = nil

    local set_of_our_mappings = {
        [">"] = true,
        ["/"] = true,
        [plug("close_tag")] = true,
        [plug("close_slash_tag")] = true,
    }
    for _, mapping in ipairs(vim.api.nvim_buf_get_keymap(bufnr, "i")) do
        if set_of_our_mappings[mapping.lhs] and mapping.desc == keymap_desc then
            vim.keymap.del("i", mapping.lhs, { buffer = bufnr })
        end
    end

    if autocmd[bufnr] then
        pcall(vim.api.nvim_del_autocmd, autocmd[bufnr])
        autocmd[bufnr] = nil
    end
end

-- _G.AUTO = M
return M
