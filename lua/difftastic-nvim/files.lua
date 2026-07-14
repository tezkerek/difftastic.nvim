local M = {}

--- Check if a buffer's file path matches a relative file path.
--- @param rel_path string Relative file path
--- @param buf number Buffer handle
--- @return boolean
function M.filepath_matches_buf(rel_path, buf)
    local abs_path = vim.api.nvim_buf_get_name(buf)
    if abs_path == "" then
        return false
    end
    if abs_path == rel_path then
        return true
    end
    return abs_path:sub(-#rel_path - 1) == "/" .. rel_path
end

--- Find a tabpage (other than the diff tab) that has a buffer for the given file.
--- @param diff_tabpage number The diff view tabpage to skip
--- @param filepath string Relative file path
--- @return number|nil Tabpage handle or nil
function M.find_tab_with_file(diff_tabpage, filepath)
    for _, tab in ipairs(vim.api.nvim_list_tabpages()) do
        if tab ~= diff_tabpage then
            for _, win in ipairs(vim.api.nvim_tabpage_list_wins(tab)) do
                if M.filepath_matches_buf(filepath, vim.api.nvim_win_get_buf(win)) then
                    return tab
                end
            end
        end
    end
    return nil
end

return M
