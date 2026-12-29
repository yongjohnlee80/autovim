-- The whole program of the headless Neovim that installs a plugin update at
-- startup (config.startup_update starts it with `nvim --clean --headless -l
-- <this file> <config folder> <plugin folder> <scratch folder> <names…>`).
--
-- It is no init.lua and loads none: `--clean` keeps the user's folders off
-- the runtimepath, so the module is found from this file's own place.
local here = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h")
local lua_dir = vim.fn.fnamemodify(here, ":h")
package.path = lua_dir .. "/?.lua;" .. lua_dir .. "/?/init.lua;" .. package.path
os.exit(require("config.startup_update").child_main(arg))
