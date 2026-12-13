clean:
	nvim --headless --clean -n -c "lua vim.fn.delete('./tests/.deps', 'rf')" +q
test:
	nvim --clean -l tests/test.lua "$(FILE)"
lint:
	stylua --check lua/ tests/
format:
	stylua lua/ tests/
