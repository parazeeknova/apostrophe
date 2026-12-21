local set = vim.opt_local

set.tabstop = 4
set.shiftwidth = 4
set.softtabstop = 4
set.expandtab = true

-- Insert competitive programming / standalone Java boilerplate matching filename
vim.keymap.set("n", "<leader>cp", function()
	local class_name = vim.fn.expand("%:t:r")
	if class_name == "" or not class_name:match("^[A-Za-z_][A-Za-z0-9_]*$") then
		class_name = "Main"
	end
	local boilerplate = {
		"import java.io.*;",
		"import java.util.*;",
		"",
		"public class " .. class_name .. " {",
		"    public static void main(String[] args) throws Exception {",
		"        BufferedReader br = new BufferedReader(new InputStreamReader(System.in));",
		"        StringBuilder out = new StringBuilder();",
		"        ",
		"        System.out.print(out);",
		"    }",
		"}",
	}

	local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
	local is_empty = #lines == 1 and lines[1] == ""

	if is_empty then
		vim.api.nvim_buf_set_lines(0, 0, -1, false, boilerplate)
		vim.api.nvim_win_set_cursor(0, { 8, 8 })
	else
		local row = vim.api.nvim_win_get_cursor(0)[1]
		vim.api.nvim_buf_set_lines(0, row - 1, row, false, boilerplate)
		vim.api.nvim_win_set_cursor(0, { row + 7, 8 })
	end
	vim.cmd("startinsert")
end, { buffer = true, desc = "Insert Java boilerplate" })
