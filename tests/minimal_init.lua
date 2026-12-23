local utils = require("tests.utils.utils")
local root = utils.paths.Root:push(".deps/"):get()

---@param argv string[]
local function run(argv)
    local output = vim.fn.system(argv)
    assert(vim.v.shell_error == 0, table.concat(argv, " ") .. "\n" .. output)
end

---Keep each revision and its compiled parsers together across test runs.
---@param repo string
---@param revision string
---@return string
local function load_plugin(repo, revision)
    local dir = root .. repo .. "/" .. revision
    if vim.fn.isdirectory(dir) == 0 then
        print("[SETUP] Installing " .. repo)
        local archive = dir .. ".tar.gz"
        local tmp = dir .. ".tmp"
        vim.fn.delete(tmp, "rf")
        vim.fn.mkdir(tmp, "p")
        local url = "https://github.com/" .. repo .. "/archive/" .. revision .. ".tar.gz"
        run({ "curl", "-fsSL", "--retry", "3", url, "-o", archive })
        run({ "tar", "-xzf", archive, "--strip-components=1", "-C", tmp })
        vim.fn.delete(archive)
        assert(vim.fn.rename(tmp, dir) == 0, "Failed to install " .. repo)
    end
    vim.opt.runtimepath:append(dir)
    return dir
end

---@type string[]
local parsers = {
    "html",
    "javascript",
    "typescript",
    "svelte",
    "vue",
    "tsx",
    "php",
    "glimmer",
    "rescript",
    "templ",
    "embedded_template",
}

local function setup()
    for _, name in ipairs({ "cache", "data", "config", "state" }) do
        local path = root .. "xdg/" .. name
        vim.env["XDG_" .. name:upper() .. "_HOME"] = path
        vim.fn.mkdir(path, "p")
    end
    -- The legacy installer falls back to a shared /tmp if this directory is missing.
    vim.fn.mkdir(vim.fn.stdpath("data"), "p")
    load_plugin("nvim-lua/plenary.nvim", "74b06c6c75e4eeb3108ec01852001636d85a932b")

    local repo = "nvim-treesitter/nvim-treesitter"
    if vim.fn.has("nvim-0.12") == 1 then
        local dir = load_plugin(repo, "194492ac65136f5ad94e1815624cc8c2c59851c1")
        -- Plenary uses --noplugin, so load the filetype-to-parser mappings explicitly.
        dofile(dir .. "/plugin/filetypes.lua")
        local ts = require("nvim-treesitter")
        -- Newer Templ grammars lose the enclosing element while typing `<div></</div>`.
        local templ_revision = "def9849184de71a797c4e2b2837df85abeccf92c"
        vim.api.nvim_create_autocmd("User", {
            pattern = "TSUpdate",
            callback = function()
                require("nvim-treesitter.parsers").templ.install_info.revision = templ_revision
            end,
        })
        -- Neovim caches existing runtime directories when setup adds the install path.
        local install_dir = dir .. "/site-" .. templ_revision
        vim.fn.mkdir(install_dir, "p")
        ts.setup({ install_dir = install_dir })
        assert(ts.install(parsers):wait(300000), "Failed to install Tree-sitter parsers")
    else
        -- The legacy installer uses the parser lockfile shipped with each release.
        local revision = vim.fn.has("nvim-0.10") == 1 and "42fc28ba918343ebfd5565147a42a26580579482" -- v0.10.0
            or "cfc6f2c117aaaa82f19bcce44deec2c194d900ab" -- v0.9.3
        load_plugin(repo, revision)
        require("nvim-treesitter.configs").setup({ sync_install = true, ensure_installed = parsers })
    end
    for _, lang in ipairs(parsers) do
        -- Older Neovim throws on failure; newer versions return nil and an error.
        local _, err = vim.treesitter.language.add(lang)
        assert(not err, err)
    end

    utils.rtp_register_ts_autotag()
    require("nvim-ts-autotag").setup({
        opts = {
            enable_rename = true,
            enable_close = true,
            enable_close_on_slash = true,
        },
    })
end

-- Plenary starts each spec with -u, where an init error would otherwise be non-fatal.
local ok, err = xpcall(setup, debug.traceback)
if not ok then
    io.stderr:write(err .. "\n")
    vim.cmd("cquit")
end
