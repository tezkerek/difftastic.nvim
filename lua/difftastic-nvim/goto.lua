local M = {}

--- Resolve the aligned_lines mapping from a diff display row to the real file line.
--- Searches outward for the nearest non-filler row if the current row has no mapping.
--- @param file table File data with aligned_lines
--- @param row number Display row (1-indexed)
--- @return number|nil 1-indexed file line number
local function aligned_row_to_file_line(file, row)
    local aligned = file.aligned_lines and file.aligned_lines[row]
    if aligned and aligned[2] then
        return aligned[2] + 1
    end
    for offset = 1, #(file.aligned_lines or {}) do
        if row - offset >= 1 then
            local above = file.aligned_lines[row - offset]
            if above and above[2] then
                return above[2] + 1
            end
        end
        if row + offset <= #file.aligned_lines then
            local below = file.aligned_lines[row + offset]
            if below and below[2] then
                return below[2] + 1
            end
        end
    end
    return nil
end

--- Save cursor state from the right diff pane for later restoration.
--- @param state table Plugin state
--- @return string|nil filepath, number|nil file_line, number|nil col
function M.save_cursor_state(state)
    if not state.right_win or not vim.api.nvim_win_is_valid(state.right_win) then
        return
    end
    local file = state.files[state.current_file_idx]
    if not file or file.status == "deleted" then
        return
    end
    local cursor = vim.api.nvim_win_get_cursor(state.right_win)
    local file_line = aligned_row_to_file_line(file, cursor[1])
    if not file_line then
        return
    end
    return file.path, file_line, cursor[2]
end

--- Restore cursor state after the diff view has been re-opened.
--- @param state table Plugin state
--- @param filepath string Path of the file to navigate to
--- @param file_line number 1-indexed file line to position at
--- @param col number|nil Column to position at
function M.restore_cursor_state(state, filepath, file_line, col)
    for idx, file in ipairs(state.files) do
        if file.path == filepath then
            local difft = require("difftastic-nvim")
            difft.show_file(idx)
            if state.right_win and vim.api.nvim_win_is_valid(state.right_win) then
                local diff_row = M.find_diff_row_for_file(file, file_line)
                if diff_row then
                    vim.api.nvim_set_current_win(state.right_win)
                    vim.api.nvim_win_set_cursor(state.right_win, { diff_row, col or 0 })
                end
            end
            return
        end
    end
end

--- Get the target file path, line, and column for goto_file operations.
--- Only works from the right pane (new/working version of the file).
--- @param state table Plugin state
--- @return string|nil filepath, number|nil target_line, number|nil target_col
function M.get_goto_file_target(state)
    local current_win = vim.api.nvim_get_current_win()

    if current_win ~= state.right_win or current_win == state.tree_win then
        return
    end

    local file = state.files[state.current_file_idx]
    if not file then
        return
    end

    if file.status == "deleted" then
        return
    end

    local cursor = vim.api.nvim_win_get_cursor(current_win)
    local target_line = aligned_row_to_file_line(file, cursor[1]) or 1

    return file.path, target_line, cursor[2]
end

--- Find the diff display row closest to a given file line number.
--- @param file table File data with aligned_lines
--- @param file_line number 1-indexed file line
--- @return number|nil Display row (1-indexed) or nil
function M.find_diff_row_for_file(file, file_line)
    local best_row, best_dist = nil, math.huge
    for row, aligned in ipairs(file.aligned_lines or {}) do
        if aligned[2] then
            local dist = math.abs((aligned[2] + 1) - file_line)
            if dist < best_dist then
                best_dist, best_row = dist, row
            end
            if dist == 0 then
                return row
            end
        end
    end
    return best_row
end

return M
