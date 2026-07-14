local M = {}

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
    local row, col = cursor[1], cursor[2]
    local aligned = file.aligned_lines and file.aligned_lines[row]

    local target_line
    if aligned and aligned[2] then
        target_line = aligned[2] + 1
    else
        for offset = 1, #file.aligned_lines do
            if row - offset >= 1 then
                local above = file.aligned_lines[row - offset]
                if above and above[2] then
                    target_line = above[2] + 1
                    break
                end
            end
            if row + offset <= #file.aligned_lines then
                local below = file.aligned_lines[row + offset]
                if below and below[2] then
                    target_line = below[2] + 1
                    break
                end
            end
        end
    end

    target_line = target_line or 1

    return file.path, target_line, col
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
