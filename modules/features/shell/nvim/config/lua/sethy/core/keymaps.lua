local opts = { noremap = true, silent = true }

vim.g.mapleader = " "

vim.keymap.set("n", "<leader><leader>", function()
	vim.cmd("so")
end)

vim.keymap.set("v", "J", ":m '>+1<CR>gv=gv", { desc = "moves lines down in visual selection" })
vim.keymap.set("v", "K", ":m '<-2<CR>gv=gv", { desc = "moves lines up in visual selection" })

vim.keymap.set("n", "J", "mzJ`z")
vim.keymap.set("n", "<C-d>", "<C-d>zz", { desc = "move down in buffer with cursor centered" })
vim.keymap.set("n", "<C-u>", "<C-u>zz", { desc = "move up in buffer with cursor centered" })
vim.keymap.set("n", "n", "nzzzv")
vim.keymap.set("n", "N", "Nzzzv")

vim.keymap.set("v", "<", "<gv", opts)
vim.keymap.set("v", ">", ">gv", opts)

vim.keymap.set("x", "p", [["_dP]])

vim.keymap.set({ "n", "v" }, "<leader>d", [["_d]])

vim.keymap.set("i", "<C-c>", "<Esc>")
vim.keymap.set("n", "<C-c>", ":nohl<CR>", { desc = "Clear search hl", silent = true })

vim.keymap.set("n", "<leader>f", vim.lsp.buf.format)

vim.keymap.set("n", "x", '"_x', opts)

vim.keymap.set(
	"n",
	"<leader>s",
	[[:%s/\<<C-r><C-w>\>/<C-r><C-w>/gI<Left><Left><Left>]],
	{ desc = "Replace word cursor is on globally" }
)
vim.keymap.set("n", "<leader>X", "<cmd>!chmod +x %<CR>", { silent = true, desc = "makes file executable" })

vim.keymap.set("n", "<leader>to", "<cmd>tabnew<CR>")
vim.keymap.set("n", "<leader>tx", "<cmd>tabclose<CR>")
vim.keymap.set("n", "<leader>tn", "<cmd>tabn<CR>")
vim.keymap.set("n", "<leader>tp", "<cmd>tabp<CR>")
vim.keymap.set("n", "<leader>tf", "<cmd>tabnew %<CR>")

vim.keymap.set("n", "<leader>sv", "<C-w>v", { desc = "Split window vertically" })
vim.keymap.set("n", "<leader>sh", "<C-w>s", { desc = "Split window horizontally" })
vim.keymap.set("n", "<leader>se", "<C-w>=", { desc = "Make splits equal size" })
vim.keymap.set("n", "<leader>sx", "<cmd>close<CR>", { desc = "Close current split" })

vim.keymap.set("n", "<leader>fp", function()
	local filePath = vim.fn.expand("%:~")
	vim.fn.setreg("+", filePath)
	print("File path copied to clipboard: " .. filePath)
end, { desc = "Copy file path to clipboard" })

vim.keymap.set("n", "<leader>re", "<cmd>restart<cr>", {
	desc = "Restart Neovim (:restart)",
})

vim.keymap.set("n", "<leader>lr", function()
	vim.cmd("lsp restart")
	vim.notify("LSP restarted", vim.log.levels.INFO)
end, { desc = "Restart LSP" })

-- Open a bottom terminal split, run a shell command interactively, and auto-close when finished.
local function run_in_terminal(cmd, file_dir)
	vim.cmd("botright 14split | enew")
	local term_buf = vim.api.nvim_get_current_buf()
	local term_win = vim.api.nvim_get_current_win()
	vim.bo[term_buf].buflisted = false
	vim.bo[term_buf].bufhidden = "wipe"

	local wrapped = {
		"bash",
		"-c",
		cmd .. '; echo; printf "\\033[90m[Press Enter to close]\\033[0m "; IFS= read -r _ || true',
	}

	vim.fn.termopen(wrapped, {
		cwd = file_dir,
		on_exit = function()
			vim.schedule(function()
				if vim.api.nvim_win_is_valid(term_win) then
					vim.api.nvim_win_close(term_win, true)
				end
				if vim.api.nvim_buf_is_valid(term_buf) then
					vim.api.nvim_buf_delete(term_buf, { force = true })
				end
			end)
		end,
	})
	vim.cmd("startinsert")
end

local function detect_java_package(bufnr)
	for _, line in ipairs(vim.api.nvim_buf_get_lines(bufnr, 0, 50, false)) do
		local pkg = line:match("^%s*package%s+([%w_.]+)%s*;")
		if pkg then
			return pkg
		end
	end
	return nil
end

-- Run current file based on filetype (works anywhere, interactive stdin, Enter closes)
vim.keymap.set("n", "<leader>r", function()
	local filetype = vim.bo.filetype
	local file = vim.fn.expand("%:p")
	local dir = vim.fn.expand("%:p:h")
	local stem = vim.fn.expand("%:t:r")

	if file == "" then
		vim.notify("Save the file first before running", vim.log.levels.WARN)
		return
	end

	if filetype == "cpp" then
		pcall(function()
			require("conform").format({ async = false })
		end)
		vim.cmd("write")
		local qfile = vim.fn.shellescape(file)
		local cmd = table.concat({
			"tmp=$(mktemp -t apos-cpp-XXXXXX)",
			"trap 'rm -f \"$tmp\"' EXIT",
			"cc=$(command -v clang++ || command -v g++)",
			'printf "\\033[36mCompiling %s...\\033[0m\\n" ' .. vim.fn.shellescape(vim.fn.expand("%:t")),
			'if "$cc" -std=c++20 -Wall -Wextra -O2 ' .. qfile .. ' -o "$tmp"; then',
			'  printf "\\033[32mRunning (type input if needed):\\033[0m\\n"',
			'  "$tmp"',
			"  status=$?",
			'  printf "\\n\\033[90m[Exited with status %d]\\033[0m" "$status"',
			"fi",
		}, "\n")
		run_in_terminal(cmd, dir)
	elseif filetype == "c" then
		pcall(function()
			require("conform").format({ async = false })
		end)
		vim.cmd("write")
		local qfile = vim.fn.shellescape(file)
		local cmd = table.concat({
			"tmp=$(mktemp -t apos-c-XXXXXX)",
			"trap 'rm -f \"$tmp\"' EXIT",
			"cc=$(command -v clang || command -v gcc)",
			'printf "\\033[36mCompiling %s...\\033[0m\\n" ' .. vim.fn.shellescape(vim.fn.expand("%:t")),
			'if "$cc" -std=c17 -Wall -Wextra -O2 ' .. qfile .. ' -o "$tmp"; then',
			'  printf "\\033[32mRunning (type input if needed):\\033[0m\\n"',
			'  "$tmp"',
			"  status=$?",
			'  printf "\\n\\033[90m[Exited with status %d]\\033[0m" "$status"',
			"fi",
		}, "\n")
		run_in_terminal(cmd, dir)
	elseif filetype == "java" then
		pcall(function()
			require("conform").format({ async = false })
		end)
		vim.cmd("write")
		local pkg = detect_java_package(0)
		local fqcn = pkg and (pkg .. "." .. stem) or stem
		local qfile = vim.fn.shellescape(file)
		local qfqcn = vim.fn.shellescape(fqcn)
		local cmd = table.concat({
			"tmp=$(mktemp -d -t apos-java-XXXXXX)",
			"trap 'rm -rf \"$tmp\"' EXIT",
			'printf "\\033[36mCompiling %s...\\033[0m\\n" ' .. vim.fn.shellescape(vim.fn.expand("%:t")),
			'if javac -d "$tmp" ' .. qfile .. "; then",
			'  printf "\\033[32mRunning (type input if needed):\\033[0m\\n"',
			'  java -cp "$tmp" ' .. qfqcn,
			"  status=$?",
			'  printf "\\n\\033[90m[Exited with status %d]\\033[0m" "$status"',
			"fi",
		}, "\n")
		run_in_terminal(cmd, dir)
	elseif filetype == "rust" then
		vim.cmd("write")
		run_in_terminal("cargo run", dir)
	elseif filetype == "python" then
		vim.cmd("write")
		run_in_terminal("python3 " .. vim.fn.shellescape(file), dir)
	elseif filetype == "go" then
		vim.cmd("write")
		run_in_terminal("go run " .. vim.fn.shellescape(file), dir)
	elseif filetype == "sh" then
		vim.cmd("write")
		run_in_terminal("bash " .. vim.fn.shellescape(file), dir)
	else
		vim.notify("No runner configured for filetype: " .. filetype, vim.log.levels.WARN)
	end
end, { desc = "Run current file" })
