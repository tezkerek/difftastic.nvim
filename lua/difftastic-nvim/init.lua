--- Difftastic side-by-side diff viewer for Neovim.
local M = {}

local binary = require("difftastic-nvim.binary")
local diff = require("difftastic-nvim.diff")
local tree = require("difftastic-nvim.tree")
local highlight = require("difftastic-nvim.highlight")
local keymaps = require("difftastic-nvim.keymaps")
local files = require("difftastic-nvim.files")
local goto = require("difftastic-nvim.goto")

--- Default configuration
M.config = {
    download = false,
    vcs = "jj",
    --- Highlight mode: "treesitter" (full syntax) or "difftastic" (no syntax, colored changes only)
    highlight_mode = "treesitter",
    --- When true, next_hunk at last hunk wraps to next file (and prev_hunk to prev file)
    hunk_wrap_file = true,
    --- When true, scroll to first hunk after opening a file
    scroll_to_first_hunk = true,
    keymaps = {
        next_file = "]f",
        prev_file = "[f",
        next_hunk = "]c",
        prev_hunk = "[c",
        close = "q",
        focus_tree = "<Tab>",
        focus_diff = "<Tab>",
        select = "<CR>",
        goto_file = "gf",
        toggle_diff_file = "<C-7>",
        refresh_diff = "R",
    },
    tree = {
        width = 40,
        icons = {
            enable = true,
            dir_open = "",
            dir_closed = "",
        },
    },
    snacks_picker = {
        enabled = false,
        limit = 200,
        jj_log_revset = nil,
    },
}

--- Current diff state
M.state = {
    current_file_idx = 1,
    files = {},
    range_label = nil,
    range_kind = nil,
    tree_win = nil,
    tree_buf = nil,
    left_win = nil,
    left_buf = nil,
    right_win = nil,
    right_buf = nil,
    original_tabpage = nil,
    diff_tabpage = nil,
    revset = nil,
}

local function git_range_label(revset)
    if revset == nil then
        return "index → worktree"
    end
    if revset == "--staged" then
        return "HEAD → index"
    end

    if revset:find("...", 1, true) then
        local base, head = revset:match("^(.-)%.%.%.(.*)$")
        return (base or "") .. " … " .. (head or "")
    end

    if revset:find("..", 1, true) then
        local base, head = revset:match("^(.-)%.%.(.*)$")
        return (base or "") .. " → " .. (head or "")
    end

    return revset .. "^ → " .. revset
end

local function range_context(revset, vcs)
    if vcs == "git" then
        return "Base/Head", git_range_label(revset)
    end

    if revset == nil or revset == "--staged" then
        return "Revset", "@"
    end
    return "Revset", revset
end

--- Initialize the plugin with user options.
--- @param opts table|nil User configuration
function M.setup(opts)
    opts = opts or {}

    -- Merge config
    if opts.download ~= nil then
        M.config.download = opts.download
    end
    if opts.vcs then
        M.config.vcs = opts.vcs
    end
    if opts.highlight_mode then
        M.config.highlight_mode = opts.highlight_mode
    end
    if opts.hunk_wrap_file ~= nil then
        M.config.hunk_wrap_file = opts.hunk_wrap_file
    end
    if opts.scroll_to_first_hunk ~= nil then
        M.config.scroll_to_first_hunk = opts.scroll_to_first_hunk
    end
    if opts.keymaps then
        -- Manual merge to preserve explicit false values (tbl_extend ignores them)
        -- Note: nil values are skipped by pairs(), so they keep the default
        for k, v in pairs(opts.keymaps) do
            M.config.keymaps[k] = v
        end
    end
    if opts.tree then
        if opts.tree.icons then
            M.config.tree.icons = vim.tbl_extend("force", M.config.tree.icons, opts.tree.icons)
        end
        if opts.tree.width then
            M.config.tree.width = opts.tree.width
        end
    end
    if opts.snacks_picker then
        M.config.snacks_picker = vim.tbl_extend("force", M.config.snacks_picker, opts.snacks_picker)
    end

    highlight.setup(opts.highlights)
    binary.ensure_exists(M.config.download)

    local toggle_key = M.config.keymaps.toggle_diff_file
    if toggle_key then
        vim.keymap.set("n", toggle_key, M.toggle_diff_file, { desc = "Toggle between diff view and file tab" })
    end
end

--- Open diff view for a revision/commit range.
--- @param revset string|nil jj revset or git commit range (nil = unstaged, "--staged" = staged)
function M.open(revset)
    if M.state.tree_win or M.state.left_win or M.state.right_win then
        M.close()
    end

    local result
    if revset == nil then
        result = binary.get().run_diff_unstaged(M.config.vcs)
    elseif revset == "--staged" then
        result = binary.get().run_diff_staged(M.config.vcs)
    else
        result = binary.get().run_diff(revset, M.config.vcs)
    end
    if not result.files or #result.files == 0 then
        vim.notify("No changes found", vim.log.levels.INFO)
        return
    end

    M.state.files = result.files
    M.state.current_file_idx = 1
    M.state.range_kind, M.state.range_label = range_context(revset, M.config.vcs)
    M.state.revset = revset

    -- Store original tabpage and create new one for diff view
    M.state.original_tabpage = vim.api.nvim_get_current_tabpage()
    vim.cmd("tabnew")
    M.state.diff_tabpage = vim.api.nvim_get_current_tabpage()

    tree.open(M.state)
    diff.open(M.state)
    keymaps.setup(M.state)

    local first_idx = tree.first_file_in_display_order()
    if first_idx then
        M.show_file(first_idx)
    end
end

--- Close the diff view.
function M.close()
    local diff_tabpage = M.state.diff_tabpage
    local original_tabpage = M.state.original_tabpage

    -- Reset state first
    M.state = {
        current_file_idx = 1,
        files = {},
        range_label = nil,
        range_kind = nil,
        tree_win = nil,
        tree_buf = nil,
        left_win = nil,
        left_buf = nil,
        right_win = nil,
        right_buf = nil,
        original_tabpage = nil,
        diff_tabpage = nil,
        revset = nil,
    }

    -- Switch to original tabpage if valid
    if original_tabpage and vim.api.nvim_tabpage_is_valid(original_tabpage) then
        vim.api.nvim_set_current_tabpage(original_tabpage)
    end

    -- Close the diff tabpage
    if diff_tabpage and vim.api.nvim_tabpage_is_valid(diff_tabpage) then
        local tabnr = vim.api.nvim_tabpage_get_number(diff_tabpage)
        vim.cmd("tabclose " .. tabnr)
    end
end

--- Show a specific file by index.
--- @param idx number File index (1-based)
function M.show_file(idx)
    if idx < 1 or idx > #M.state.files then
        return
    end
    M.state.current_file_idx = idx
    diff.render(M.state, M.state.files[idx])
    if M.config.scroll_to_first_hunk then
        diff.first_hunk(M.state)
    end
    tree.highlight_current(M.state)
end

--- Show a file and jump to a specific hunk after rendering completes.
--- @param idx number File index to show
--- @param hunk_fn function Hunk function to call (e.g., diff.first_hunk or diff.last_hunk)
local function show_file_and_jump_to_hunk(idx, hunk_fn)
    M.show_file(idx)
    vim.schedule(function()
        hunk_fn(M.state)
    end)
end

--- Navigate to the next file.
function M.next_file()
    local next_idx = tree.next_file_in_display_order(M.state.current_file_idx)
    if next_idx then
        M.show_file(next_idx)
        return
    end

    local first_idx = tree.first_file_in_display_order()
    if first_idx and first_idx ~= M.state.current_file_idx then
        M.show_file(first_idx)
    end
end

--- Navigate to the previous file.
function M.prev_file()
    local prev_idx = tree.prev_file_in_display_order(M.state.current_file_idx)
    if prev_idx then
        M.show_file(prev_idx)
        return
    end

    local last_idx = tree.last_file_in_display_order()
    if last_idx and last_idx ~= M.state.current_file_idx then
        M.show_file(last_idx)
    end
end

--- Navigate to the next hunk.
--- If hunk_wrap_file is enabled and at the last hunk, wraps to the first hunk of the next file.
--- Otherwise, wraps to the first hunk of the current file.
function M.next_hunk()
    local jumped = diff.next_hunk(M.state)
    if not jumped then
        if M.config.hunk_wrap_file then
            local next_idx = tree.next_file_in_display_order(M.state.current_file_idx)
            if next_idx then
                show_file_and_jump_to_hunk(next_idx, diff.first_hunk)
            else
                -- At last file, wrap to first file
                local first_idx = tree.first_file_in_display_order()
                if first_idx and first_idx ~= M.state.current_file_idx then
                    show_file_and_jump_to_hunk(first_idx, diff.first_hunk)
                end
            end
        else
            -- Wrap within current file
            diff.first_hunk(M.state)
        end
    end
    vim.cmd("normal! zz")
end

--- Navigate to the previous hunk.
--- If hunk_wrap_file is enabled and at the first hunk, wraps to the last hunk of the previous file.
--- Otherwise, wraps to the last hunk of the current file.
function M.prev_hunk()
    local jumped = diff.prev_hunk(M.state)
    if not jumped then
        if M.config.hunk_wrap_file then
            local prev_idx = tree.prev_file_in_display_order(M.state.current_file_idx)
            if prev_idx then
                show_file_and_jump_to_hunk(prev_idx, diff.last_hunk)
            else
                -- At first file, wrap to last file
                local last_idx = tree.last_file_in_display_order()
                if last_idx and last_idx ~= M.state.current_file_idx then
                    show_file_and_jump_to_hunk(last_idx, diff.last_hunk)
                end
            end
        else
            -- Wrap within current file
            diff.last_hunk(M.state)
        end
    end
    vim.cmd("normal! zz")
end

--- Go to the file at the current cursor position in an editable buffer.
--- Opens in a previous tabpage if one exists, otherwise creates a new tab.
--- Only works from the right pane (new/working version of the file).
function M.goto_file()
    local filepath, target_line, col = goto.get_goto_file_target(M.state)
    if not filepath or not target_line or not col then
        return
    end

    M.close()

    vim.cmd("edit " .. vim.fn.fnameescape(filepath))
    local line_content = vim.api.nvim_buf_get_lines(0, target_line - 1, target_line, false)[1] or ""
    local target_col = math.min(col, math.max(0, #line_content - 1))
    vim.api.nvim_win_set_cursor(0, { target_line, target_col })
end

--- Toggle between the diff view tab and the on-disk file tab.
function M.toggle_diff_file()
    local state = M.state
    if not state.diff_tabpage or not vim.api.nvim_tabpage_is_valid(state.diff_tabpage) then
        return
    end
    if not state.right_win or not vim.api.nvim_win_is_valid(state.right_win) then
        return
    end

    local cur_tab = vim.api.nvim_get_current_tabpage()

    if cur_tab == state.diff_tabpage then
        -- Switch to file tab
        local file = state.files[state.current_file_idx]
        if not file or file.status == "deleted" then
            return
        end

        local target_line, col = 1, 0
        if vim.api.nvim_get_current_win() == state.right_win then
            local _, t, c = goto.get_goto_file_target(state)
            if t then
                target_line, col = t, c or 0
            end
        end

        local tab = files.find_tab_with_file(state.diff_tabpage, file.path)
        if tab then
            vim.api.nvim_set_current_tabpage(tab)
        else
            vim.cmd("tabedit " .. vim.fn.fnameescape(file.path))
        end

        local content = vim.api.nvim_buf_get_lines(0, target_line - 1, target_line, false)[1] or ""
        vim.api.nvim_win_set_cursor(0, { target_line, math.min(col, math.max(0, #content - 1)) })
    else
        -- Switch to diff tab: check if current buffer's file is in the diff
        local cur_buf = vim.api.nvim_get_current_buf()
        for idx, file in ipairs(state.files) do
            if file.status ~= "deleted" and files.filepath_matches_buf(file.path, cur_buf) then
                local cursor = vim.api.nvim_win_get_cursor(vim.api.nvim_get_current_win())

                vim.api.nvim_set_current_tabpage(state.diff_tabpage)

                -- Show the correct file if not already shown
                if idx ~= state.current_file_idx then
                    state.current_file_idx = idx
                    diff.render(state, state.files[idx])
                    tree.highlight_current(state)
                end

                -- Position cursor in the right pane at the corresponding display row
                if vim.api.nvim_win_is_valid(state.right_win) then
                    local diff_row = goto.find_diff_row_for_file(file, cursor[1])
                    if diff_row then
                        vim.api.nvim_set_current_win(state.right_win)
                        vim.api.nvim_win_set_cursor(state.right_win, { diff_row, cursor[2] })
                    end
                end
                return
            end
        end
    end
end

--- Refresh the diff view, re-running the VCS diff and restoring cursor position.
function M.refresh_diff()
    local state = M.state
    if not state.diff_tabpage or not vim.api.nvim_tabpage_is_valid(state.diff_tabpage) then
        return
    end
    if #state.files == 0 then
        return
    end
    if not state.right_win or not vim.api.nvim_win_is_valid(state.right_win) then
        return
    end
    if state.revset == nil then
        -- revset wasn't stored (shouldn't happen, but guard anyway)
        return
    end

    local filepath, file_line, col = goto.save_cursor_state(state)
    local revset = state.revset

    M.close()
    M.open(revset)

    if filepath and file_line then
        goto.restore_cursor_state(M.state, filepath, file_line, col)
    end
end

--- Update binary to latest release.
function M.update()
    binary.update()
end

--- Pick a revision/commit with snacks.nvim and open diff view.
function M.pick_revision()
    if not M.config.snacks_picker.enabled then
        vim.notify("snacks picker integration is disabled; set snacks_picker.enabled = true", vim.log.levels.WARN)
        return
    end

    require("difftastic-nvim.picker").pick(M.config.vcs, M.config.snacks_picker, function(rev)
        M.open(rev)
    end)
end

--- Pick a start/end revision range with snacks.nvim and open diff view.
function M.pick_range()
    if not M.config.snacks_picker.enabled then
        vim.notify("snacks picker integration is disabled; set snacks_picker.enabled = true", vim.log.levels.WARN)
        return
    end

    require("difftastic-nvim.picker").pick_range(M.config.vcs, M.config.snacks_picker, function(start_rev, end_rev)
        M.open(string.format("%s..%s", start_rev, end_rev))
    end)
end

return M
