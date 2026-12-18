 local M = {}

function M.setup()
  require('base16-colorscheme').setup({
    base00 = '#dfece0',
    base01 = '#d3e4d4',
    base02 = '#cce0ce',
    base03 = '#649069',
    base04 = '#515a51',
    base05 = '#181b18',
    base06 = '#181b18',
    base07 = '#181b18',
    base08 = '#fd4663',
    base09 = '#5e862d',
    base0A = '#29a370',
    base0B = '#21ba2c',
    base0C = '#527e1b',
    base0D = '#17821f',
    base0E = '#1b7e55',
    base0F = '#1fad72',
  })

  local hi = function(group, opts)
    vim.api.nvim_set_hl(0, group, opts)
  end

  -- telescope.nvim
  hi('TelescopeNormal',         { fg = '#181b18',          bg = '#dfece0' })
  hi('TelescopeBorder',         { fg = '#649069',             bg = '#dfece0' })
  hi('TelescopePromptNormal',   { fg = '#181b18',          bg = '#dfece0' })
  hi('TelescopePromptBorder',   { fg = '#649069',             bg = '#dfece0' })
  hi('TelescopePromptPrefix',   { fg = '#21ba2c',             bg = '#dfece0' })
  hi('TelescopePromptCounter',  { fg = '#515a51',  bg = '#dfece0' })
  hi('TelescopePromptTitle',    { fg = '#dfece0',             bg = '#21ba2c' })
  hi('TelescopePreviewTitle',   { fg = '#dfece0',             bg = '#29a370' })
  hi('TelescopeResultsTitle',   { fg = '#dfece0',             bg = '#5e862d' })
  hi('TelescopeSelection',      { fg = '#181b18',          bg = '#cce0ce' })
  hi('TelescopeSelectionCaret', { fg = '#21ba2c',             bg = '#cce0ce' })
  hi('TelescopeMatching',       { fg = '#21ba2c',             bold = true })

  -- mini.pick
  hi('MiniPickNormal',         { fg = '#181b18',          bg = '#dfece0' })
  hi('MiniPickBorder',         { fg = '#649069',             bg = '#dfece0' })
  hi('MiniPickPrompt',   { fg = '#181b18',          bg = '#dfece0' })
  hi('MiniPickPromptPrefix',   { fg = '#21ba2c',             bg = '#dfece0' })
  hi('MiniPickBorderText',    { fg = '#dfece0',             bg = '#21ba2c' })
  hi('MiniPickMatchCurrent',      { fg = '#181b18',          bg = '#cce0ce' })
  hi('MiniPickPromptCaret', { fg = '#21ba2c',             bg = '#cce0ce' })
  hi('MiniPickMatchRanges',       { fg = '#21ba2c',             bold = true })
end

-- Register a signal handler for SIGUSR1 (matugen updates).
-- The handler re-requires this module, which re-runs the code below, so the
-- previous handle is stopped first; otherwise handlers double on every signal.
if _G.__matugen_signal then
  _G.__matugen_signal:stop()
  _G.__matugen_signal:close()
end

local signal = vim.uv.new_signal()
_G.__matugen_signal = signal
signal:start(
  'sigusr1',
  vim.schedule_wrap(function()
    package.loaded['matugen'] = nil
    require('matugen').setup()
  end)
)

return M
