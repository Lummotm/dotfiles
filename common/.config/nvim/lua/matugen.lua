 local M = {}

function M.setup()
  require('base16-colorscheme').setup({
    base00 = '#f9faf4',
    base01 = '#edeee8',
    base02 = '#e7e9e3',
    base03 = '#72796f',
    base04 = '#424940',
    base05 = '#1a1c19',
    base06 = '#1a1c19',
    base07 = '#1a1c19',
    base08 = '#ba1a1a',
    base09 = '#003e54',
    base0A = '#50634f',
    base0B = '#13411c',
    base0C = '#93ceef',
    base0D = '#a1d3a0',
    base0E = '#b7ccb4',
    base0F = '#d3e8cf',
  })

  local hi = function(group, opts)
    vim.api.nvim_set_hl(0, group, opts)
  end

  -- telescope.nvim
  hi('TelescopeNormal',         { fg = '#1a1c19',          bg = '#f9faf4' })
  hi('TelescopeBorder',         { fg = '#72796f',             bg = '#f9faf4' })
  hi('TelescopePromptNormal',   { fg = '#1a1c19',          bg = '#f9faf4' })
  hi('TelescopePromptBorder',   { fg = '#72796f',             bg = '#f9faf4' })
  hi('TelescopePromptPrefix',   { fg = '#13411c',             bg = '#f9faf4' })
  hi('TelescopePromptCounter',  { fg = '#424940',  bg = '#f9faf4' })
  hi('TelescopePromptTitle',    { fg = '#f9faf4',             bg = '#13411c' })
  hi('TelescopePreviewTitle',   { fg = '#f9faf4',             bg = '#50634f' })
  hi('TelescopeResultsTitle',   { fg = '#f9faf4',             bg = '#003e54' })
  hi('TelescopeSelection',      { fg = '#1a1c19',          bg = '#e7e9e3' })
  hi('TelescopeSelectionCaret', { fg = '#13411c',             bg = '#e7e9e3' })
  hi('TelescopeMatching',       { fg = '#13411c',             bold = true })

  -- mini.pick
  hi('MiniPickNormal',         { fg = '#1a1c19',          bg = '#f9faf4' })
  hi('MiniPickBorder',         { fg = '#72796f',             bg = '#f9faf4' })
  hi('MiniPickPrompt',   { fg = '#1a1c19',          bg = '#f9faf4' })
  hi('MiniPickPromptPrefix',   { fg = '#13411c',             bg = '#f9faf4' })
  hi('MiniPickBorderText',    { fg = '#f9faf4',             bg = '#13411c' })
  hi('MiniPickMatchCurrent',      { fg = '#1a1c19',          bg = '#e7e9e3' })
  hi('MiniPickPromptCaret', { fg = '#13411c',             bg = '#e7e9e3' })
  hi('MiniPickMatchRanges',       { fg = '#13411c',             bold = true })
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
