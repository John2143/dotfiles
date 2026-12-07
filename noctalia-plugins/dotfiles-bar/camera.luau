--!nonstrict
-- Camera button: toggles the snapshot panel (camera_panel.luau).
function update()
  barWidget.setGlyph("camera")
  barWidget.setTooltip("Front Porch camera")
end

function onClick()
  noctalia.togglePanel("john/dotfiles-bar:camera-panel")
end
